#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Provision and build the optional external polyphonic detector."""

import argparse
import gzip
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile


SOUNDSHED_URL = "https://github.com/webprofusion/soundshed-guitar.git"
SOUNDSHED_REVISION = "7b39014decb59c57dcfa0a0cfa724b87c6fddebb"
HERE = Path(__file__).resolve().parent
BUILD = HERE.parents[1] / "build" / "polyphonic-witness"
QUERY = HERE / "models"
MODEL = QUERY / "group_query_v1.ggsq"
MODEL_SHA256 = "e94724eaa6e54d0e38cfb783631b4aef778935b637bc990925f34d7a58acf5a7"
VOICE_MODEL = QUERY / "voice_attack_v1.ggva"
VOICE_MODEL_SHA256 = "60129d5e971789cd806cc71b1b650160142fc598043f2bb12417eba8d5ff37ca"
JOINT_MODEL = QUERY / "joint_set_v1.ggps"
JOINT_MODEL_SHA256 = "cad206431c4f5f690d933f1be9e537b323ba70f096ab854e0dd0c690b6de1fa1"
PORTABLE = HERE.parents[1] / "native" / "portable"


def publish_runtime(files, output):
    # The desktop game may run without the Windows build user's elevated token.
    # Use the same destination-inheriting publication as the recording codec.
    sys.path.insert(0, str(HERE.parent))
    try:
        from stage_recording_runtime import publish_file
    finally:
        sys.path.pop(0)
    for staged in files:
        publish_file(staged, output / staged.name)


def run(*args, cwd=None):
    subprocess.run(args, cwd=cwd, check=True)


def provision() -> Path:
    source = BUILD / "soundshed"
    if source.exists():
        return source

    with tempfile.TemporaryDirectory(dir=BUILD) as temporary:
        checkout = Path(temporary) / "soundshed"
        run("git", "clone", "--no-checkout", "--filter=blob:none", "--depth=1", SOUNDSHED_URL, checkout)
        run("git", "fetch", "--depth=1", "origin", SOUNDSHED_REVISION, cwd=checkout)
        run(
            "git", "sparse-checkout", "set", "--no-cone", "/LICENSE",
            "/THIRD_PARTY_NOTICES.md", "/core/src/dsp/", cwd=checkout,
        )
        run("git", "checkout", "--detach", SOUNDSHED_REVISION, cwd=checkout)
        checkout.rename(source)
    return source


def check_source(source: Path) -> None:
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=source, text=True).strip()
    if revision != SOUNDSHED_REVISION:
        raise SystemExit(f"Expected SoundShed {SOUNDSHED_REVISION}, found {revision} in {source}")
    run("git", "diff", "--quiet", "HEAD", "--", "LICENSE", "THIRD_PARTY_NOTICES.md", "core/src/dsp", cwd=source)


def mingw_fft_overlay(dsp: Path, temporary: Path) -> Path:
    # SimdFFT chooses the allocator by compiler. MinGW has the Windows CRT too.
    # Patch only its allocation/free pair in the temporary include tree.
    include = temporary / "include"
    dest = include / "dsp"
    dest.mkdir(parents=True)
    shutil.copyfile(dsp / "RealFFT.h", dest / "RealFFT.h")
    text = (dsp / "SimdFFT.h").read_text(encoding="utf-8")
    if text.count("#ifdef _MSC_VER") != 2:
        raise ValueError("Pinned SoundShed allocation guards changed")
    text = text.replace("#include <algorithm>", "#include <malloc.h>\n#include <algorithm>")
    (dest / "SimdFFT.h").write_text(text.replace("#ifdef _MSC_VER", "#ifdef _WIN32"), encoding="utf-8")
    return include


def build(source: Path, compiler: str, cross_windows_x64=False) -> Path:
    windows = os.name == "nt" or cross_windows_x64
    darwin = not windows and platform.system() == "Darwin"
    msvc = Path(compiler).stem.lower() in {"cl", "clang-cl"}
    includes = source / "core" / "src"
    dsp = includes / "dsp"
    sources = [
        HERE / "main.cpp", dsp / "PolyNoteDetector.cpp", dsp / "PolyNoteModel.cpp", dsp / "PolySpectrum.cpp",
    ]
    name = "gg-polyphonic-witness.exe" if windows else "gg-polyphonic-witness"

    output = BUILD / "windows-x64" if cross_windows_x64 else BUILD
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as temporary:
        scratch = Path(temporary)
        weights = gzip.decompress((HERE / "guard03.inc.gz").read_bytes())
        if hashlib.sha256(weights).hexdigest() != "8c0fd2205e99507bdde84f4c78b94813c9da3848bc0825d95d501c7936bcd38b":
            raise ValueError("Unexpected 1.1.24 expert weights")
        (scratch / "weights.inc").write_bytes(weights)
        fusion = gzip.decompress((HERE / "fusion63.inc.gz").read_bytes())
        if hashlib.sha256(fusion).hexdigest() != "cf7205eadc6a41bcbf74632d70cf274698bea5e889e368d47eeb8ed9a6d5acb3":
            raise ValueError("Unexpected 0.63 fusion weights")
        (scratch / "current.inc").write_bytes(fusion)
        repeat = gzip.decompress((HERE / "repeat64.inc.gz").read_bytes())
        if hashlib.sha256(repeat).hexdigest() != "12674f6de7d3a3817de3eb867f3a742ee044019e75de1824e3c9232e20589aac":
            raise ValueError("Unexpected 0.64 blind weights")
        (scratch / "repeat.inc").write_bytes(repeat)
        early = gzip.decompress((HERE / "anticipation.inc.gz").read_bytes())
        if hashlib.sha256(early).hexdigest() != "0f6bd268ef67ce4e1bd40b0520670f473e26113da4082b26b5862798485fbca6":
            raise ValueError("Unexpected anticipation weights")
        (scratch / "anticipation.inc").write_bytes(early)
        executable = scratch / name
        models = []
        for path, checksum in ((MODEL, MODEL_SHA256), (VOICE_MODEL, VOICE_MODEL_SHA256),
                               (JOINT_MODEL, JOINT_MODEL_SHA256)):
            staged = scratch / path.name
            shutil.copyfile(path, staged)
            if hashlib.sha256(staged.read_bytes()).hexdigest() != checksum:
                raise SystemExit(f"Companion model checksum mismatch: {path}")
            models.append(staged)
        zig = Path(compiler).stem.lower() == "zig"
        # Match build_native_windows.ps1. Zig defaults to the host ISA, which
        # can require AVX-512 even in an AVX2-dispatched FFT helper.
        target = ["-target", "x86_64-windows-gnu"] if windows and zig else []
        objects = []
        for name_c in ("voice_innovation", "voice_attack_model"):
            path = PORTABLE / (name_c + ".c")
            obj = scratch / (name_c + (".obj" if msvc else ".o"))
            if msvc:
                run(compiler, "/nologo", "/std:c11", "/O2", "/TC", "/DGUGU_PORTABLE_DSP",
                    "/c", path, "/Fo" + str(obj), cwd=temporary)
            else:
                cc = [compiler, "cc"] if zig else [compiler, "-x", "c"]
                defines = [] if darwin else ["-DGUGU_PORTABLE_DSP"]
                run(*cc, *target, "-std=c11", "-O3", *defines, "-c", path, "-o", obj, cwd=temporary)
            objects.append(obj)
        if msvc:
            run(
                compiler, "/nologo", "/std:c++20", "/O2", "/EHsc", "/DNDEBUG", "/I" + str(scratch), "/I" + str(includes),
                "/I" + str(QUERY), "/I" + str(PORTABLE),
                *sources, *objects, "/Fe:" + str(executable), "ws2_32.lib", cwd=temporary,
            )
        else:
            x86 = cross_windows_x64 or platform.machine().lower() in {"x86_64", "amd64", "x86"}
            architecture = ["-msse3"] if x86 else []
            overlay = ["-I", mingw_fft_overlay(dsp, Path(temporary))] if windows else []
            libraries = ["-lws2_32"] if windows else ["-framework", "Accelerate"] if darwin else ["-lm"]
            driver = [compiler, "c++"] if zig else [compiler]
            run(
                *driver, *target, "-std=c++20", "-O3", "-DNDEBUG", *architecture, *overlay,
                "-I", scratch, "-I", includes, "-I", QUERY, "-I", PORTABLE,
                *sources, *objects, "-o", executable, *libraries, cwd=temporary,
            )
        publish_runtime([*models, executable], output)
        return output / name


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Reuse a clean checkout of the pinned SoundShed revision")
    parser.add_argument("--compiler", default="cl" if os.name == "nt" else "c++")
    parser.add_argument("--cross-windows-x64", action="store_true", help="Cross-check Windows x64 with Zig into build/polyphonic-witness/windows-x64")
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if compiler is None:
        raise SystemExit(f"C++20 compiler not found: {args.compiler}")
    compiler = str(Path(compiler).resolve())
    if args.cross_windows_x64 and Path(compiler).stem.lower() != "zig":
        parser.error("--cross-windows-x64 requires --compiler /path/to/zig")
    BUILD.mkdir(parents=True, exist_ok=True)
    source = args.source.resolve() if args.source else provision()
    check_source(source)
    executable = build(source, compiler, args.cross_windows_x64)
    print(f"Built {executable} with {MODEL.name}, {VOICE_MODEL.name} and {JOINT_MODEL.name}")
    print(f"SoundShed source and notices: {source}")


if __name__ == "__main__":
    main()
