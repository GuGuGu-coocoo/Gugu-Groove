#!/usr/bin/env python3
"""Read local Gugu Groove recordings and finalize closed v2 sessions."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import uuid


ROOT = Path(__file__).resolve().parents[1]
CHUNK = 1024 * 1024
SUFFIXES = {"wav": ".wav", "events": ".events.jsonl", "game": ".game.jsonl"}
CANCELLED_EXIT = 75


class ArchiveError(ValueError):
    """A manifest or payload does not describe a readable archive."""


class ArchiveCancelled(Exception):
    pass


class CodecUnavailable(ArchiveError):
    pass


def _safe_member(folder, name):
    if (not isinstance(name, str) or not name or name in {".", ".."}
            or any(character in name for character in ("/", "\\", ":", "\x00"))):
        raise ArchiveError(f"Invalid recording member: {name!r}")
    member = folder / name
    if member.is_symlink() or (member.exists() and not member.is_file()):
        raise ArchiveError(f"Recording member is not a regular file: {name}")
    return member


def _read_object(stream, member):
    value = json.load(stream)
    if not isinstance(value, dict):
        raise ArchiveError(f"Expected a JSON object in {member}")
    return value


def zstd_executable(root=ROOT):
    name = "zstd.exe" if os.name == "nt" else "zstd"
    configured = os.environ.get("GUGU_GROOVE_ZSTD")
    if configured:
        resolved = shutil.which(configured)
        if resolved:
            return resolved
        raise CodecUnavailable(f"GUGU_GROOVE_ZSTD does not name an executable: {configured}")
    bundled = Path(root) / "runtime" / "zstd" / name
    if bundled.is_file() and os.access(bundled, os.X_OK):
        return str(bundled)
    discovered = shutil.which(name)
    if discovered:
        return discovered
    if sys.platform == "darwin":
        for candidate in ("/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"):
            if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
                return candidate
    raise CodecUnavailable("Zstandard is unavailable. Install zstd or set GUGU_GROOVE_ZSTD.")


def _check_cancelled(cancel_file):
    if cancel_file is not None and cancel_file.exists():
        raise ArchiveCancelled()


def _digest(stream, cancel_file=None):
    checksum = hashlib.sha256()
    length = 0
    while True:
        _check_cancelled(cancel_file)
        chunk = stream.read(CHUNK)
        if not chunk:
            return {"uncompressed_bytes": length, "sha256": checksum.hexdigest()}
        checksum.update(chunk)
        length += len(chunk)


def _run_encoder(source, target, level, cancel_file):
    _check_cancelled(cancel_file)
    # Python opens the path. The codec receives streams, so its Windows
    # argument encoding cannot change filenames with non-ASCII characters.
    command = [zstd_executable(), "-q", "-T1", "--check", f"-{level}", "-c",
               f"--stream-size={source.stat().st_size}"]
    with source.open("rb") as input_file, target.open("wb") as output, tempfile.TemporaryFile() as errors:
        with subprocess.Popen(command, stdout=output, stderr=errors, stdin=input_file) as process:
            try:
                while True:
                    _check_cancelled(cancel_file)
                    try:
                        status = process.wait(timeout=0.05)
                        break
                    except subprocess.TimeoutExpired:
                        continue
            except BaseException:
                process.kill()
                raise
        if status:
            errors.seek(0)
            detail = errors.read(4096).decode("utf-8", errors="replace").strip()
            raise ArchiveError(f"Cannot compress {source.name}: {detail}")
        output.flush()
        os.fsync(output.fileno())


@contextmanager
def _decompress(member):
    command = [zstd_executable(), "-q", "-d", "--check", "-c"]
    with member.open("rb") as input_file, tempfile.TemporaryFile() as errors:
        with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=errors, stdin=input_file) as process:
            assert process.stdout is not None
            try:
                yield process.stdout
                if process.wait():
                    errors.seek(0)
                    detail = errors.read(4096).decode("utf-8", errors="replace").strip()
                    raise ArchiveError(f"Cannot decompress {member.name}: {detail}")
            except BaseException:
                if process.poll() is None:
                    process.kill()
                raise


class _VerifiedPayload(io.RawIOBase):
    """Verify the uncompressed payload as callers consume it."""

    def __init__(self, stream, expected):
        super().__init__()
        self._stream = stream
        self._expected = expected
        self._sha = hashlib.sha256()
        self._length = 0

    def readable(self):
        return True

    def readinto(self, buffer):
        count = self._stream.readinto(buffer)
        self._length += count
        if self._length > self._expected["uncompressed_bytes"]:
            raise ArchiveError("Decoded recording exceeds its manifest length")
        self._sha.update(memoryview(buffer)[:count])
        return count

    def verify(self):
        if (self._length != self._expected["uncompressed_bytes"]
                or self._sha.hexdigest() != self._expected["sha256"]):
            raise ArchiveError("Decoded recording does not match its manifest checksum")


class RecordingArchive:
    """Read a v1 session or v2 archive without changing any of its files."""

    def __init__(self, folder):
        self.folder = Path(folder).resolve()
        path = _safe_member(self.folder, "session.json")
        self._manifest_snapshot = path.read_bytes()
        self.manifest = _read_object(io.BytesIO(self._manifest_snapshot), path.name)
        self.schema_version = self.manifest.get("schema_version", 1)
        if self.schema_version not in (1, 2):
            raise ArchiveError(f"Unsupported recording schema: {self.schema_version}")
        self.archive_state = self.manifest.get("archive_state", "legacy")
        if self.schema_version == 2 and self.archive_state not in {"pending", "ready", "incomplete"}:
            raise ArchiveError(f"Unknown recording archive state: {self.archive_state}")
        self.segments = self.manifest.get("segments", [])
        if not isinstance(self.segments, list) or any(not isinstance(segment, dict) for segment in self.segments):
            raise ArchiveError("Recording segments must be a list of objects")

    def segment(self, take):
        if isinstance(take, dict):
            if take in self.segments:
                return take
        elif isinstance(take, int):
            for segment in self.segments:
                if segment.get("index") == take:
                    return segment
        elif isinstance(take, str):
            for segment in self.segments:
                wav = segment.get("wav_file", "")
                if isinstance(wav, str) and wav.removesuffix(".zst") == take.removesuffix(".zst"):
                    return segment
        raise ArchiveError(f"Unknown recording take: {take!r}")

    @classmethod
    def for_wav(cls, path):
        path = Path(path)
        if not (path.parent / "session.json").is_file():
            return None, None
        archive = cls(path.parent)
        try:
            return archive, archive.segment(path.name)
        except ArchiveError:
            if archive.schema_version == 1 and not path.name.endswith(".zst"):
                return None, None
            raise

    def _member(self, name, suffix):
        path = _safe_member(self.folder, name)
        if not path.name.removesuffix(".zst").endswith(suffix):
            raise ArchiveError(f"Unexpected recording filename: {path.name}")
        if self.schema_version == 2 and self.archive_state == "ready" and path.suffix != ".zst":
            raise ArchiveError(f"Ready archive refers to an uncompressed member: {path.name}")
        return path

    def member(self, take, kind):
        segment = self.segment(take)
        name = segment.get(f"{kind}_file")
        if not name and kind != "wav" and self.schema_version == 1:
            wav = self._member(segment.get("wav_file"), ".wav")
            name = wav.stem + SUFFIXES[kind]
        return self._member(name, SUFFIXES[kind])

    @contextmanager
    def _open_payload(self, member):
        if member.suffix != ".zst":
            with member.open("rb") as stream:
                yield stream
            return
        integrity = self.manifest.get("integrity", {})
        expected = integrity.get(member.name) if isinstance(integrity, dict) else None
        if (not isinstance(expected, dict)
                or type(expected.get("uncompressed_bytes")) is not int
                or expected["uncompressed_bytes"] < 0
                or not isinstance(expected.get("sha256"), str)
                or len(expected["sha256"]) != 64):
            raise ArchiveError(f"Missing integrity index for {member.name}")
        with _decompress(member) as decompressed, io.BufferedReader(_VerifiedPayload(decompressed, expected)) as stream:
            yield stream
            # A consumer may only look at the first line. Check the rest as well.
            while stream.read(CHUNK):
                pass
            stream.raw.verify()

    @contextmanager
    def source(self, take, kind):
        """Provide a seekable uncompressed path for WAV or a legacy tool."""
        member = self.member(take, kind)
        if member.suffix != ".zst":
            if not member.is_file():
                raise FileNotFoundError(member)
            yield member
            return
        with tempfile.TemporaryDirectory(prefix="gugu-recording-") as directory:
            path = Path(directory) / member.name.removesuffix(".zst")
            with self._open_payload(member) as stream, path.open("wb") as output:
                shutil.copyfileobj(stream, output, length=CHUNK)
            yield path

    @contextmanager
    def open_text(self, take, kind):
        if kind not in {"events", "game"}:
            raise ValueError(f"Not a recording event stream: {kind}")
        with self._open_payload(self.member(take, kind)) as payload:
            stream = io.TextIOWrapper(payload, encoding="utf-8", newline="")
            try:
                yield stream
            finally:
                # Integrity verification owns the binary stream's lifetime.
                if not stream.closed:
                    stream.detach()

    def chart(self):
        with self.open_chart() as payload:
            member = self.manifest.get("chart_file", "chart.json")
            return _read_object(payload, member)

    def open_chart(self):
        member = self._member(self.manifest.get("chart_file", "chart.json"), ".json")
        return self._open_payload(member)


def _tail_events(member, count=1):
    with member.open("rb") as stream:
        position = stream.seek(0, os.SEEK_END)
        if not position:
            raise ArchiveError(f"Empty event stream: {member.name}")
        stream.seek(-1, os.SEEK_END)
        if stream.read(1) != b"\n":
            raise ArchiveError(f"Unsealed event stream: {member.name}")
        position -= 1  # The newline at EOF is already known.
        parts = []
        delimiters = 0
        while position:
            start = max(0, position - 8192)
            stream.seek(start)
            block = stream.read(position - start)
            parts.append(block)
            delimiters += block.count(b"\n")
            if delimiters >= count: break
            position = start
        lines = b"".join(reversed(parts)).rsplit(b"\n", count)[-count:]
        events = [json.loads(line) for line in lines]
        if not all(isinstance(event, dict) for event in events):
            raise ArchiveError(f"Invalid final event in {member.name}")
        return events


def _wav_shape(member):
    # The two native writers produce the same fixed Float32 mono RIFF header.
    with member.open("rb") as stream:
        header = stream.read(56)
        size = os.fstat(stream.fileno()).st_size
    if (len(header) != 56 or header[:4] != b"RIFF" or header[8:16] != b"WAVEfmt "
            or header[36:40] != b"fact" or header[48:52] != b"data"):
        raise ArchiveError(f"Invalid Float32 WAV header: {member.name}")
    riff_size, = struct.unpack_from("<I", header, 4)
    fmt_size, encoding, channels, rate, byte_rate, block, bits = struct.unpack_from("<IHHIIHH", header, 16)
    fact_size, frames = struct.unpack_from("<II", header, 40)
    data_size, = struct.unpack_from("<I", header, 52)
    if ((fmt_size, encoding, channels, block, bits, fact_size) != (16, 3, 1, 4, 32, 4)
            or rate <= 0 or byte_rate != rate * block or frames * block != data_size
            or riff_size + 8 != size or data_size + 56 != size):
        raise ArchiveError(f"Unsealed WAV or mismatched sample count: {member.name}")
    return rate, frames


def _check_session_unchanged(archive):
    if (archive.folder / "session.json").read_bytes() != archive._manifest_snapshot:
        raise ArchiveError("Recording manifest changed during archiving")


def _writer_alive(pid):
    if type(pid) is not int or pid <= 0:
        return False
    if os.name != "nt":
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        except PermissionError:
            return True
        return True

    import ctypes
    from ctypes import wintypes

    # Unlike POSIX, os.kill(pid, 0) terminates another process on Windows.
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    handle = kernel.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
    if not handle:
        return ctypes.get_last_error() != 87  # ERROR_INVALID_PARAMETER: no matching PID.
    try:
        return kernel.WaitForSingleObject(handle, 0) != 0  # WAIT_OBJECT_0: process exited.
    finally:
        kernel.CloseHandle(handle)


def _atomic_manifest(archive, workspace):
    target = workspace / "session.json"
    with target.open("w", encoding="utf-8", newline="\n") as stream:
        json.dump(archive.manifest, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    _check_session_unchanged(archive)
    target.replace(archive.folder / "session.json")
    if os.name != "nt":
        directory = os.open(archive.folder, os.O_RDONLY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)


@contextmanager
def _archive_lock(folder):
    # Keep one OS lock per local session. The kernel releases it on interruption
    # and the sentinel file is kept to avoid two processes locking different inodes.
    with _safe_member(folder, ".archive.lock").open("a+b") as lock:
        if lock.tell() == 0:
            lock.write(b"0")
            lock.flush()
        lock.seek(0)
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def _recording_files(archive, cancel_file):
    manifest = archive.manifest
    issues = []
    chart = None
    try:
        chart = archive._member(manifest.get("chart_file", "chart.json"), ".json")
        with chart.open("rb") as stream:
            _read_object(stream, chart.name)
    except (OSError, ValueError) as error:
        issues.append(f"Frozen chart: {error}")
    if not archive.segments:
        issues.append("No recording takes finished")
    for take in archive.segments:
        _check_cancelled(cancel_file)
        take_index = take.get("index", "?")
        try:
            wav = archive.member(take, "wav")
            rate, frames = _wav_shape(wav)
            events = _tail_events(archive.member(take, "events"), 2)
            end = events[-1]
            if end.get("type") != "recording_end" or end.get("finalized") is not True:
                raise ArchiveError("Native recording did not seal")
            reported_failure = take.get("ok") is False
            if not reported_failure:
                # Repair an acknowledgement lost after both native files closed.
                for field in ("active", "finalized", "ok", "sample_rate", "channels",
                              "frames", "duration_seconds", "reason", "error"):
                    if field in end:
                        take[field] = end[field]
                take["status"] = "saved" if end.get("ok") is True else "failed"
            if reported_failure or end.get("ok") is not True:
                raise ArchiveError(take.get("error") or take.get("reason") or "Native recording failed")
            reason = end.get("reason")
            if len(events) == 2 and events[0].get("type") == "input_error":
                diagnostics = events[0].get("diagnostics")
                if isinstance(diagnostics, dict): reason = diagnostics.get("reason", reason)
            if reason in {"capture_queue_overflow", "device_position_gap", "driver_discontinuity", "mapped_boundary_gap"}:
                raise ArchiveError(f"Capture data was lost: {reason}")
            if end.get("frames") != frames or end.get("sample_rate") != rate:
                raise ArchiveError("Native finalization does not match the audio sample count or rate")
            game_end, = _tail_events(archive.member(take, "game"))
            if game_end.get("type") != "end" or take.get("trace_error"):
                raise ArchiveError(take.get("trace_error") or "Game recording did not seal")
        except (OSError, ValueError) as error:
            issues.append(f"Take {take_index}: {error}")
    if issues:
        manifest["archive_errors"] = issues
        return {}
    files = {chart: 1}
    for take in archive.segments:
        for kind in SUFFIXES:
            path = archive.member(take, kind)
            if path in files or path.suffix == ".zst":
                raise ArchiveError(f"Duplicate or already archived pending member: {path.name}")
            files[path] = 3 if kind == "wav" else 1
    return files


def _finish_cleanup(archive, cancel_file):
    """A previous run may have committed the archive before removing raw twins."""
    members = [archive._member(archive.manifest.get("chart_file"), ".json")]
    members.extend(archive.member(take, kind) for take in archive.segments for kind in SUFFIXES)
    for member in members:
        raw = _safe_member(archive.folder, member.name.removesuffix(".zst"))
        if not raw.is_file():
            continue
        with raw.open("rb") as stream:
            raw_digest = _digest(stream, cancel_file)
        with archive._open_payload(member) as stream:
            compressed_digest = _digest(stream, cancel_file)
        if raw_digest == compressed_digest:
            _check_session_unchanged(archive)
            raw.unlink(missing_ok=True)


def _archive_session(archive, recover, cancel_file, workspace):
    manifest = archive.manifest
    if archive.archive_state != "pending":
        return archive.archive_state
    writer = manifest.get("writer_pid")
    if manifest.get("status") == "recording":
        if not recover or _writer_alive(writer):
            raise ArchiveError("Cannot archive an open recording; use --recover only after the game exits")
        manifest["status"] = "stopped"
        manifest.setdefault("reason", "app_interrupted")
        manifest.setdefault("ended_at_local", datetime.now().isoformat(timespec="seconds"))
    if recover and not _writer_alive(writer):
        # On quit the input helper may still be sealing its files after the
        # game process has exited. A still-live owner is not a recording gap.
        native_writer = manifest.get("metadata", {}).get("runtime", {}).get("native", {}).get("process_id")
        until = time.monotonic() + 3.0
        while _writer_alive(native_writer):
            _check_cancelled(cancel_file)
            if time.monotonic() >= until:
                raise ArchiveError("The native recording writer is still closing its files")
            time.sleep(.05)
    manifest.setdefault("recording_id", uuid.uuid4().hex)
    files = _recording_files(archive, cancel_file)
    _check_cancelled(cancel_file)
    if not files:
        if _writer_alive(writer) and any(take.get("status") in {"requested", "recording"} for take in archive.segments):
            raise ArchiveError("The recording writer has not finalized all takes")
        manifest["archive_state"] = "incomplete"
        _atomic_manifest(archive, workspace)
        return "incomplete"

    integrity = {}
    for source, level in files.items():
        decoded_name = source.name + ".zst"
        temporary = workspace / decoded_name
        with source.open("rb") as stream:
            expected = _digest(stream, cancel_file)
        _run_encoder(source, temporary, level, cancel_file)
        with _decompress(temporary) as stream:
            if _digest(stream, cancel_file) != expected:
                raise ArchiveError(f"Archive verification failed: {source.name}")
        integrity[decoded_name] = expected
    _check_cancelled(cancel_file)
    _check_session_unchanged(archive)
    for name in integrity:
        (workspace / name).replace(_safe_member(archive.folder, name))
    manifest["chart_file"] = archive._member(manifest.get("chart_file", "chart.json"), ".json").name + ".zst"
    for take in archive.segments:
        for kind in SUFFIXES:
            key = f"{kind}_file"
            take[key] = take[key] + ".zst"
    manifest["integrity"] = integrity
    manifest["archive_state"] = "ready"
    manifest.pop("archive_errors", None)
    _atomic_manifest(archive, workspace)
    for source in files:
        source.unlink(missing_ok=True)
    return "ready"


def archive_session(folder, recover=False, cancel_file=None):
    folder = Path(folder).resolve()
    cancel_file = Path(cancel_file) if cancel_file is not None else None
    _check_cancelled(cancel_file)
    archive = RecordingArchive(folder)
    if archive.schema_version == 1:
        raise ArchiveError("Legacy v1 recordings are read-only")
    with _archive_lock(folder):
        archive = RecordingArchive(folder)
        if archive.archive_state == "ready":
            _finish_cleanup(archive, cancel_file)
            return "ready"
        # Previous interrupted encoders can still hold a temporary file on
        # Windows. A fresh workspace avoids reusing their uncommitted bytes.
        with tempfile.TemporaryDirectory(prefix=".archive-", dir=folder) as temporary:
            return _archive_session(archive, recover, cancel_file, Path(temporary))


def extract_session(folder, output, take=None):
    """Write a checked working copy for replay, outside the session directory."""
    archive = RecordingArchive(folder)
    output = Path(output).resolve()
    if output.is_relative_to(archive.folder):
        raise ArchiveError("Choose an extraction directory outside the recording")
    if output.exists():
        raise FileExistsError(output)
    segments = archive.segments if take is None else [archive.segment(take)]
    with tempfile.TemporaryDirectory(prefix=".recording-extract-", dir=output.parent) as directory:
        workspace = Path(directory)
        with archive.open_chart() as stream, (workspace / "chart.json").open("xb") as target:
            shutil.copyfileobj(stream, target, length=CHUNK)
        for segment in segments:
            for kind in SUFFIXES:
                member = archive.member(segment, kind)
                target = workspace / member.name.removesuffix(".zst")
                with archive._open_payload(member) as stream, target.open("xb") as copy:
                    shutil.copyfileobj(stream, copy, length=CHUNK)
        output.mkdir()
        for entry in workspace.iterdir():
            entry.rename(output / entry.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_subparsers(dest="action", required=True)
    archive = action.add_parser("archive", help="finalize a closed v2 recording")
    archive.add_argument("folder", type=Path)
    archive.add_argument("--recover", action="store_true", help="recover after a previous process exited")
    archive.add_argument("--cancel-file", type=Path, help="abort before publishing if this file appears")
    extract = action.add_parser("extract", help="copy verified WAV, logs, and chart into a replay directory")
    extract.add_argument("folder", type=Path)
    extract.add_argument("output", type=Path, help="new directory outside the session")
    extract.add_argument("--take", type=int, help="extract only this take index")
    arguments = parser.parse_args()
    try:
        if arguments.action == "extract":
            extract_session(arguments.folder, arguments.output, arguments.take)
            return 0
        state = archive_session(arguments.folder, arguments.recover, arguments.cancel_file)
        print(state)
        return 0
    except ArchiveCancelled:
        return CANCELLED_EXIT
    except CodecUnavailable as error:
        print(f"Recording archive: {error}", file=sys.stderr)
        return 69
    except (OSError, ValueError) as error:
        print(f"Recording archive: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
