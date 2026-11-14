"""Locate the local C compiler used by offline backing tools."""
import os
from pathlib import Path
import shutil


def compiler_command(root):
    for name in ("clang", "cc", "gcc", "cl"):
        executable = shutil.which(name)
        if executable:
            return [executable]
    if os.name == "nt":
        remembered = Path(root) / "build/backing-tools/zig-path.txt"
        candidates = [os.environ.get("GUGU_GROOVE_ZIG", ""), shutil.which("zig")]
        if remembered.is_file():
            candidates.append(remembered.read_text(encoding="utf-8").strip())
        for executable in candidates:
            if executable and Path(executable).is_file():
                return [str(Path(executable).resolve()), "cc"]
        raise RuntimeError("Backing tools need a C compiler. Run scripts/build_native_windows.ps1 "
                           "-ZigPath <path to zig.exe> once, or set GUGU_GROOVE_ZIG to zig.exe.")
    raise RuntimeError("A C compiler (clang, gcc or cl) is required to prepare backing audio.")
