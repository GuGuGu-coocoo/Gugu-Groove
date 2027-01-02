"""Pack the shared recognition model and build the Windows capture engine."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "native/integrated"
WEIGHTS = "91f859b49c90d2115f6b439ee9593dd7b8e354a2f835d4f0ff30e7caa38b847e"


def pack(tmp, *, mac=False):
    meta = json.loads((SRC / "layout.json").read_bytes())
    blob = SRC / "frozen.gg52"
    if (meta["version"] != 1 or meta["size"] != blob.stat().st_size or
            hashlib.sha256(blob.read_bytes()).hexdigest() != WEIGHTS or meta["sha256"] != WEIGHTS):
        raise ValueError("Integrated model signature mismatch")
    lines = ["#pragma once", 'extern "C" const unsigned char gg_integrated_data[];', "namespace weights {"]
    for name, (offset, size, shape) in meta["arrays"].items():
        if not name.isidentifier() or offset % 64 or size <= 0 or offset+size > meta["size"]:
            raise ValueError(name)
        kind = "unsigned char" if name in ("n24", "fusion") else "float"
        n = size if kind != "float" else size//4
        lines.append(f"inline const auto& {name}=*reinterpret_cast<const {kind} (*)[{n}]>(gg_integrated_data+{offset});")
    (tmp / "packed.hpp").write_text("\n".join([*lines, "}",""]), "ascii")
    symbol = "_gg_integrated_data" if mac else "gg_integrated_data"
    section = "__TEXT,__const" if mac else '.rdata,"dr"'
    (tmp / "data.S").write_text(f'.section {section}\n.balign 64\n.globl {symbol}\n{symbol}:\n'
                                '.incbin "native/integrated/frozen.gg52"\n', "ascii")


def verify_binary(path, slices=1):
    data = path.read_bytes()
    blob = (SRC / "frozen.gg52").read_bytes()
    if hashlib.sha256(blob).hexdigest() != WEIGHTS or data.count(blob) != slices:
        raise ValueError("Unexpected integrated model count or digest")
def build(zig, tmp):
    pack(tmp)
    flags = ["-target", "x86_64-windows-gnu", "-O3", "-mavx2", "-mfma", "-DNDEBUG",
             "-Wall", "-Wextra", "-I", tmp, "-I", SRC / "n24", "-Inative/portable",
             "-DGUGU_PORTABLE_DSP", "-DGUGU_INTEGRATED", f"-ffile-prefix-map={ROOT}=."]
    def run(*args):
        subprocess.run([zig,*args], check=True, cwd=ROOT)
    run("cc","-target","x86_64-windows-gnu","-c", tmp / "data.S","-o",tmp / "data.o")
    obj = [tmp / "data.o"]
    for path in ("tracker.cpp", "companion/backend.cpp", "companion/expert.cpp"):
        obj.append(tmp / (Path(path).stem+".o"))
        run("c++", "-std=c++20", *flags, "-ffp-contract="+("off" if path.endswith("expert.cpp") else "fast"),
            "-c",SRC / path,"-o",obj[-1])
    obj.append(tmp / "context.o")
    run("cc", "-std=c11", *flags, "-ffp-contract=off", "-c", SRC / "context.c", "-o", obj[-1])
    base = (ROOT / "scripts/build_native_windows.ps1").read_text("utf-8-sig")
    sources = re.findall(r"'(native/[^']+\.c)'",base.split("function Write-SourceStamp")[0])
    if "native/windows/input_server.c" not in sources or any("causal_pitch" in f for f in sources):
        raise ValueError("Unrecognized audio engine sources")
    output = tmp / "guitar-audio-integrated.exe"
    run("cc","-target","x86_64-windows-gnu","-std=c11","-O2","-Wall","-Wextra",
        "-DGUGU_PORTABLE_DSP","-DGUGU_INTEGRATED",f"-ffile-prefix-map={ROOT}=.",*sources,*obj,
        "-lc++","-lws2_32","-lole32","-luuid",
        "-lavrt","-lwinmm","-o",output)
    verify_binary(output)
    dest = ROOT / "bin" / output.name
    fd,stage = tempfile.mkstemp(dir=dest.parent, suffix=".exe")
    os.close(fd)
    try:
        shutil.copyfile(output,stage)
        os.replace(stage,dest)
    finally:
        Path(stage).unlink(missing_ok=True)
    print(dest,hashlib.sha256(dest.read_bytes()).hexdigest())


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    mode = cli.add_mutually_exclusive_group(required=True)
    mode.add_argument("--zig")
    mode.add_argument("--mac-headers", type=Path)
    options = cli.parse_args()
    if options.mac_headers:
        pack(options.mac_headers, mac=True)
        raise SystemExit(0)
    parent = ROOT / "build/native-windows"
    parent.mkdir(exist_ok=True,parents=True)
    for key, name in (("ZIG_GLOBAL_CACHE_DIR","zig-global-cache"),("ZIG_LOCAL_CACHE_DIR","zig-local-cache")):
        os.environ[key] = str(parent / name)
    with tempfile.TemporaryDirectory(dir=parent) as root:
        build(options.zig, Path(root))
