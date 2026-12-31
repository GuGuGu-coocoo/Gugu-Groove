"""Shared offline-render dependency inventory and source fingerprints."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

from backing_compiler import compiler_command


DEFINITIONS = Path("tools/backing_dependencies.json")
ROOT = Path(__file__).resolve().parents[1]
INPUTS = json.loads((ROOT / DEFINITIONS).read_text(encoding="utf-8"))
VERSION = INPUTS["cache_version"]
# Both sources are covered by this exact concatenated SHA-256. The reviewed
# alignment change computes the same result with fewer repeated dot products.
_EQUIVALENT_ALIGNMENT_HASHES = {
    "cca4f71da1b69f18b22cf1cc44a487a49c004fa188dbbf07f3391d698bcf110f":
        "a4016e936ee1ff7c50f7a8332d6053ac91a16671bfff81ef709585b23141cb06",
    "ee5c6216ba1dc92112fb9b69e195df7cbbb928776000a4b7fa6607d1344953d4":
        "a4016e936ee1ff7c50f7a8332d6053ac91a16671bfff81ef709585b23141cb06",
    "07cde1485c356ac02958277c80cec00e8b3064d135e0c0f1b5e589adf4a77e98":
        "a4016e936ee1ff7c50f7a8332d6053ac91a16671bfff81ef709585b23141cb06",
}


def tool_inputs(root, group):
    tool = INPUTS[group]
    return [root / tool["source"], *(root / path for path in tool["dependencies"])]


def bundle_paths(root):
    files = [root / DEFINITIONS]
    files.extend(root / name for name in INPUTS["workflow"])
    for group in ("renderer", "alignment"):
        files.extend(tool_inputs(root, group))
    files.append(root / INPUTS["soundfont"])
    return files


def digest(paths):
    value = hashlib.sha256()
    for path in paths:
        with Path(path).open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                value.update(chunk)
    return value.hexdigest()


def bundle_fingerprint(root):
    return "".join(digest([path]) if path.is_file() else "-" for path in bundle_paths(root))


def alignment_output_fingerprint(root):
    current = digest(tool_inputs(root, "alignment"))
    return _EQUIVALENT_ALIGNMENT_HASHES.get(current, current)


def has_current_tool(executable, stamp, signature):
    try:
        return (executable.is_file() and (os.name == "nt" or os.access(executable, os.X_OK))
                and stamp.read_text(encoding="utf-8").strip() == signature)
    except OSError:
        return False


def preferred_tool(executable, stamp, signature):
    local = (executable, stamp, signature)
    if has_current_tool(*local):
        return local
    runtime = ROOT / 'runtime'
    platform = 'windows' if os.name == 'nt' else 'macos'
    shipped = (runtime / platform / executable.name, runtime / stamp.name, signature)
    return shipped if has_current_tool(*shipped) else local


def build_tool(root, spec, source, optimization, description, *, low_priority=False, timeout=None):
    """Compile beside the cache, publishing only a complete executable and stamp."""
    executable, stamp, signature = spec
    if has_current_tool(*spec):
        return executable
    compiler = compiler_command(root)
    executable.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="compile-", dir=executable.parent) as temporary:
        directory = Path(temporary)
        candidate = directory / executable.name
        if Path(compiler[0]).stem.lower() == "cl":
            command = compiler + ["/nologo", "/O2", "/std:c11", str(source), f"/Fe:{candidate}"]
        else:
            command = compiler + [optimization, "-std=c11", str(source), "-o", str(candidate)]
            if os.name != "nt": command.append("-lm")
        flags = getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0) if low_priority else 0
        timeout = 10 if low_priority else timeout
        result = subprocess.run(command, cwd=directory, capture_output=True, text=True, timeout=timeout, creationflags=flags)
        if result.returncode:
            raise RuntimeError(f"{description} could not be built: " + result.stderr[-2000:])
        if has_current_tool(*spec):
            return executable
        try:
            candidate.replace(executable)
        except PermissionError:
            # A competing publisher on Windows may already have started it.
            if not has_current_tool(*spec): raise
            return executable
        candidate_stamp = directory / stamp.name
        candidate_stamp.write_text(signature + "\n", encoding="utf-8")
        candidate_stamp.replace(stamp)
    return executable
