#!/usr/bin/env python3
"""Measure one immutable accompaniment mix, off the playback path."""
import argparse
from contextlib import suppress
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from prepare_backing import find_ffmpeg, publish


def parent_running(pid):
    if os.name != "nt":
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        except PermissionError:
            pass
        return True
    # os.kill(pid, 0) would terminate the game on Windows.
    import _winapi
    try:
        handle = _winapi.OpenProcess(_winapi.SYNCHRONIZE, False, pid)
    except OSError as error:
        return error.winerror != 87  # ERROR_INVALID_PARAMETER: no such PID.
    try:
        return _winapi.WaitForSingleObject(handle, 0) != _winapi.WAIT_OBJECT_0
    finally:
        _winapi.CloseHandle(handle)


def measure(command, request_path, parent_pid):
    """Drain the process even if Godot changes songs or closes mid-analysis."""
    flags = getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)
    with tempfile.TemporaryFile() as log, subprocess.Popen(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=log, creationflags=flags) as child:
        try:
            while request_path.is_file() and parent_running(parent_pid):
                try:
                    status = child.wait(timeout=0.2)
                    break
                except subprocess.TimeoutExpired:
                    continue
            else:
                return None
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
        # Only the final summary matters, even for long songs with many inputs.
        log.seek(max(0, log.seek(0, os.SEEK_END) - 16384))
        tail = log.read().decode("utf-8", errors="replace")
    if status:
        raise RuntimeError(tail[-600:])
    summary = tail.rpartition("Summary:")[2]
    integrated = re.search(r"^\s*I:\s*(\S+)\s+LUFS", summary, re.M)
    true_peak = re.search(r"^\s*Peak:\s*(\S+)\s+dBFS", summary, re.M)
    if not integrated or not true_peak:
        raise ValueError("Missing EBU R128 integrated loudness or true peak")
    lufs, peak = float(integrated[1]), float(true_peak[1])
    # Below-gate audio and clips shorter than the integration window must not
    # receive a large boost based on FFmpeg's silence sentinel.
    if lufs == -math.inf:
        lufs = -70.0
    if peak == -math.inf:
        peak = -120.0
    if not math.isfinite(lufs) or not math.isfinite(peak):
        raise ValueError("Invalid EBU R128 measurement")
    return {"lufs": lufs, "true_peak_db": peak, "silent": lufs <= -70.0 or peak <= -120.0}


def analyze(request_path):
    request = json.loads(request_path.read_text(encoding="utf-8"))
    paths = request["paths"]
    output = Path(request["output"])
    parent = request["parent_pid"]
    key = request["key"]
    if not isinstance(paths, list) or not 1 <= len(paths) <= 32:
        raise ValueError("Expected 1–32 prepared stems")
    if not output.is_absolute() or output.suffix != ".json" or output == request_path:
        raise ValueError("Expected a separate cache file")
    if not isinstance(key, str) or not key or type(parent) is not int or parent <= 0:
        raise ValueError("Invalid mix identity or parent PID")
    if not request_path.exists() or not parent_running(parent):
        return
    ffmpeg, _ = find_ffmpeg()
    command = [ffmpeg, "-nostdin", "-hide_banner", "-nostats", "-xerror", "-filter_complex_threads", "1"]
    for path in paths:
        if not Path(path).is_absolute() or not Path(path).is_file():
            raise ValueError("Missing prepared audio")
        command += ["-threads", "1", "-f", "wav", "-i", path]
    # Rendered stems already share time zero and carry the score mix. Never
    # average them, including after a shorter stem has reached its end.
    inputs = "".join(f"[{i}:a:0]" for i in range(len(paths)))
    graph = (f"{inputs}amix=inputs={len(paths)}:normalize=0:duration=longest,"
             "ebur128=peak=true:framelog=verbose")
    result = measure(command + ["-filter_complex", graph, "-f", "null", "-"], request_path, parent)
    if result and request_path.is_file() and parent_running(parent):
        output.parent.mkdir(parents=True, exist_ok=True)
        publish(output, {"key": key, **result})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--request", type=Path, required=True)
    args = parser.parse_args()
    if hasattr(os, "nice"):
        # Sandboxed launches may disallow renicing even our own process.
        with suppress(PermissionError):
            os.nice(10)
    try:
        analyze(args.request)
    except (KeyError, ValueError, OSError, RuntimeError, TypeError) as error:
        if args.request.exists():
            print(f"Backing loudness: {error}", file=sys.stderr)
            sys.exit(1)
