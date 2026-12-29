#!/usr/bin/env python3
"""Build the optional streaming WAV player against this machine's Godot ABI."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

if __package__:
    from .stage_recording_runtime import publish_file
else:
    from stage_recording_runtime import publish_file

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "native/pcm_stream"
OUTPUT = ROOT / "build/pcm_stream"


def build(godot, compiler):
    system = platform.system()
    tag, ext = {"Darwin": ("macos", "dylib"), "Windows": ("windows", "dll"),
                "Linux": ("linux", "so")}[system]
    if compiler is None:
        compiler = os.getenv("CXX") or next((p for c in ("clang++", "g++", "zig")
                                             if (p := shutil.which(c))), None)
    if not compiler:
        raise SystemExit("No C++17 compiler found for the optional PCM player")
    version = subprocess.check_output([godot, "--version"], text=True).strip()
    key = hashlib.sha256((version + tag + platform.machine() + compiler).encode())
    for path in [Path(__file__), *sorted(SOURCE.glob("*.*"))]:
        key.update(path.read_bytes())
    stem = "pcm_" + key.hexdigest()[:16] + "." + ext
    OUTPUT.mkdir(parents=True, exist_ok=True)
    config = OUTPUT / "pcm.gdextension"
    binary = OUTPUT / stem
    if binary.exists() and config.exists() and stem in config.read_text():
        # The editor uses this timestamp to skip unchanged builds on startup.
        config.touch()
        return
    with tempfile.TemporaryDirectory(dir=OUTPUT) as temp:
        subprocess.run([godot, "--headless", "--log-file", "generate.log",
                        "--dump-gdextension-interface"], cwd=temp, check=True)
        command = [compiler]
        zig = Path(compiler).stem.lower() == "zig"
        if zig:
            command.append("c++")
        command.extend(["-std=c++17", "-O3", "-fvisibility=hidden", "-I", temp])
        if system == "Windows":
            command.append("-shared")
            # Zig treats a trailing -static as an archive request, even with a .dll suffix.
            if not zig:
                command.append("-static")
        else:
            command += ["-fPIC", "-dynamiclib" if system == "Darwin" else "-shared"]
        subprocess.run([*command, str(SOURCE / "pcm_stream.cpp"), "-o", stem], cwd=temp, check=True)
        if system == "Windows":
            with (Path(temp) / stem).open("rb") as artifact:
                if artifact.read(2) != b"MZ":
                    raise SystemExit("PCM build did not produce a Windows DLL")
        # A Windows build can run elevated. Publish into the player's directory
        # so neither the library nor its descriptor retains the temp ACL.
        if not binary.exists():
            publish_file(Path(temp) / stem, binary)
        descriptor = Path(temp) / config.name
        descriptor.write_text(
            '[configuration]\nentry_symbol = "gugu_pcm_init"\ncompatibility_minimum = "4.7"\n'
            f'[libraries]\n{tag} = "./{stem}"\n', encoding="utf-8")
        publish_file(descriptor, config)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--cxx", help="Path to clang++, g++ or zig")
    options = parser.parse_args()
    build(options.godot, options.cxx)
