"""Build the integrated Windows capture engine. Python is a build tool only."""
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
WEIGHTS = "4d7101b8cf178fdf880994edc12afd931841e0d04c58e1c6db65e36f16045f4b"


def pack(tmp):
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
    (tmp / "data.S").write_text('.section .rdata,"dr"\n.balign 64\n.globl gg_integrated_data\ngg_integrated_data:\n'
                                '.incbin "native/integrated/frozen.gg52"\n', "ascii")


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
    for legacy in ("causal_pitch_model.c","causal_pitch_tracker.c"):
        sources.remove("native/portable/"+legacy)
    if "native/windows/input_server.c" not in sources or any("causal_pitch" in f for f in sources):
        raise ValueError("Unrecognized audio engine sources")
    output = tmp / "guitar-audio-integrated.exe"
    run("cc","-target","x86_64-windows-gnu","-std=c11","-O2","-Wall","-Wextra",
        "-DGUGU_PORTABLE_DSP","-DGUGU_INTEGRATED",f"-ffile-prefix-map={ROOT}=.",*sources,*obj,
        "build/native-windows/denoiser/specbleach.lib","-lc++","-lws2_32","-lole32","-luuid",
        "-lavrt","-lwinmm","-o",output)
    if output.read_bytes().count((SRC/"frozen.gg52").read_bytes()) != 1:
        raise RuntimeError("Missing or duplicate model block")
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
    cli.add_argument("--zig",required=True)
    options = cli.parse_args()
    parent = ROOT / "build/native-windows"
    parent.mkdir(exist_ok=True,parents=True)
    for key, name in (("ZIG_GLOBAL_CACHE_DIR","zig-global-cache"),("ZIG_LOCAL_CACHE_DIR","zig-local-cache")):
        os.environ[key] = str(parent / name)
    with tempfile.TemporaryDirectory(dir=parent) as root:
        build(options.zig, Path(root))
