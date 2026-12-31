#!/usr/bin/env python3
"""Render an imported score's per-track MIDI as pitch-preserving PCM stems.

Runs only while preparing a song, never in the real-time recognition path.
The result (including a useful error on failure) is written to OUTPUT/backing.json.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from backing_compiler import compiler_command
import backing_timeline
from backing_dependencies import preferred_tool, INPUTS, VERSION, build_tool, bundle_fingerprint, digest, has_current_tool, tool_inputs

ROOT = Path(__file__).resolve().parents[1]
FONT = ROOT / INPUTS["soundfont"]
SOURCE = ROOT / INPUTS["renderer"]["source"]
TRACK_PEAK = 0.85


def find_ffmpeg():
    configured = os.environ.get("GUGU_GROOVE_FFMPEG", "").strip()
    candidates = [configured] if configured else [shutil.which("ffmpeg"),
        str(ROOT / "bin/ffmpeg.exe") if os.name == "nt" else None,
        "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
    executable = next((shutil.which(item) or item for item in candidates
                       if item and (shutil.which(item) or Path(item).is_file())), None)
    if not executable:
        raise RuntimeError("FFmpeg is required for local audio backing. Install FFmpeg or set GUGU_GROOVE_FFMPEG to its executable.")
    try:
        result = subprocess.run([str(executable), "-version"], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise RuntimeError("FFmpeg could not be started; check GUGU_GROOVE_FFMPEG.") from error
    if result.returncode or not result.stdout.startswith("ffmpeg version "):
        raise RuntimeError("FFmpeg version could not be read; check GUGU_GROOVE_FFMPEG.")
    return str(executable), result.stdout.strip()


def tempo_filters(speed):
    result = []
    while speed < 0.5:
        result.append("atempo=0.5")
        speed /= 0.5
    while speed > 2:
        result.append("atempo=2")
        speed /= 2
    if not math.isclose(speed, 1): result.append(f"atempo={speed:.12g}")
    return result


def render_audio(ffmpeg, renderer, source, temporary, offset, speed, minimum_seconds, spans=None):
    filters = ["aresample=48000", "aformat=sample_fmts=flt:channel_layouts=stereo"]
    if offset > 0: filters.extend([f"atrim=start={offset:.12g}", "asetpts=PTS-STARTPTS"])
    elif offset < 0: filters.append(f"adelay={round(-offset * 48000)}S:all=1")
    decoded = temporary
    if spans is None:
        filters.extend(tempo_filters(speed))
        filters.extend([f"apad=whole_len={math.ceil((minimum_seconds + .5) * 48000)}", "asetpts=PTS-STARTPTS"])
    else:
        decoded = temporary.with_suffix(".original.f32")
    result = subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
        "-i", str(source), "-map", "0:a:0", "-vn", "-af", ",".join(filters),
        "-ar", "48000", "-ac", "2", "-c:a", "pcm_f32le", "-f", "f32le", str(decoded)],
        capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError("External audio could not be prepared: " + result.stderr[-1500:].strip())
    if spans is not None:
        backing_timeline.splice(decoded, temporary, spans, minimum_seconds, ffmpeg, tempo_filters)
    size = temporary.stat().st_size
    if size <= 0 or size % 8: raise ValueError("External audio did not produce valid stereo samples.")
    analysis = subprocess.run([str(renderer), "--analyze", str(temporary)], capture_output=True, text=True)
    if analysis.returncode: raise ValueError("External audio contains invalid samples or exceeds the duration limit.")
    return json.loads(analysis.stdout)


def publish(path, value):
    temporary = path.with_name(path.name + f".tmp-{os.getpid()}")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def renderer_build():
    directory = ROOT / "build/backing-tools"
    executable = directory / ("backing-render.exe" if os.name == "nt" else "backing-render")
    return preferred_tool(executable, directory / "source.sha256", digest(tool_inputs(ROOT, "renderer")))


def build_renderer(*, low_priority=False):
    spec = renderer_build()
    executable = build_tool(ROOT, spec, SOURCE, "-O2", "Backing renderer", low_priority=low_priority)
    return executable, spec[2]


def require_soundfont():
    try:
        with FONT.open("rb") as source:
            header = source.read(12)
    except OSError as error:
        raise FileNotFoundError("The bundled SONiVOX SoundFont is missing.") from error
    if len(header) != 12 or header[:4] != b"RIFF" or header[8:] != b"sfbk":
        raise ValueError("The bundled SONiVOX SoundFont is invalid or still a Git LFS pointer.")


def check_dependencies(midi_only=False):
    # Probe exactly the programs used by the renderer without rebuilding tools.
    from auto_backing_alignment import feature_build
    require_soundfont()
    builds = [renderer_build()]
    ffmpeg_version = ""
    if not midi_only:
        _, version = find_ffmpeg()
        ffmpeg_version = version.splitlines()[0]
        builds.append(feature_build())
    compiler = None if all(has_current_tool(*build) for build in builds) else compiler_command(ROOT)
    return {"ffmpeg": ffmpeg_version,
            "backing_tools": "prebuilt" if compiler is None else " ".join(compiler)}


def warm_tools():
    from auto_backing_alignment import _build_features, feature_build
    require_soundfont()
    if all(has_current_tool(*spec) for spec in (renderer_build(), feature_build())):
        return
    compiler_command(ROOT)
    workers = 2
    if hasattr(os, "nice"):
        try:
            os.nice(5)
        except OSError:
            workers = 1
    with ThreadPoolExecutor(max_workers=workers) as pool:
        renderer = pool.submit(build_renderer, low_priority=True)
        alignment = pool.submit(_build_features, low_priority=True)
        renderer.result()
        alignment.result()


def musical_seconds(tempos, length):
    result = 0.0
    for index, entry in enumerate(tempos):
        end = min(length, float(tempos[index + 1]["beat"])) if index + 1 < len(tempos) else length
        result += max(0.0, end - float(entry["beat"])) * 60.0 / float(entry["bpm"])
    return result


def balance_gain(metadata):
    peak = float(metadata["peak"])
    active = float(metadata.get("active_rms", 0.0))
    if not math.isfinite(peak) or not math.isfinite(active) or peak < 0 or active < 0:
        raise ValueError("The rendered audio has invalid level measurements.")
    # Never match active RMS across instruments. Source volume, expression and
    # velocity are already baked into MIDI-rendered samples. Only overload
    # protection can lower a source/group; a quiet track is never raised.
    return min(1.0, TRACK_PEAK / peak) if peak > 0 else 1.0


def render_stem(index, track, source, offset, speed, minimum_seconds, ffmpeg, renderer, raw, indexed):
    if source is None:
        frames = math.ceil((minimum_seconds + .5) * 48000)
        with raw.open("wb") as silence: silence.truncate(frames * 8)
        return {"frames": frames, "sample_rate": 48000, "peak": 0.0,
                "active_rms": 0.0, "first_audible_seconds": 0.0}
    if track.get("kind") == "audio_file":
        return render_audio(ffmpeg, renderer, source, raw, offset, speed, minimum_seconds, track.get("_audio_spans"))
    command = [str(renderer), str(FONT), str(source), str(raw), repr(speed), repr(minimum_seconds)]
    if indexed:
        command.append("--index")
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"Track {index + 1} could not be rendered: " + result.stderr.strip())
    return json.loads(result.stdout)


def convert_stem(renderer, raw, pcm, frames, gain, track_index, indexed):
    command = [str(renderer), "--pcm", str(raw), str(pcm), str(frames), repr(gain)]
    if indexed:
        command.append("--index")
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"Track {track_index + 1} PCM conversion failed.")


def prepare_group(group, group_kind, sources, speed, minimum_seconds, ffmpeg,
                  renderer, signature, cache_directory):
    """Render one source group, retaining relative levels even if it overloads.

    MIDI stems from one score share a single attenuation. Each external recording
    is its own group: there is no assumed loudness relationship with the SF2.
    Floating intermediates live only until this group's safe PCM is published.
    """
    identities = [(digest([sources[index][0]]) if sources[index][0] is not None else "silent",
                   sources[index][1]) for index, _track in group]
    key = hashlib.sha256((signature + repr((group_kind, identities, speed, minimum_seconds))).encode()).hexdigest()
    metadata_path = cache_directory / (key + ".json")
    if metadata_path.exists():
        try:
            cached = json.loads(metadata_path.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            cached = {}
        if isinstance(cached, dict) and cached.get("version") == VERSION:
            values = cached.get("stems", [])
            if len(values) == len(group) and all(Path(value["audio_path"]).is_file() for value in values):
                return values
    with tempfile.TemporaryDirectory(prefix=key[:12] + "-", dir=cache_directory) as temporary:
        directory = Path(temporary)
        raw_paths = [directory / f"track_{index}.f32" for index, _track in group]
        # Keep headroom for the game and optional external recording. Only
        # independent stems run concurrently, never the shared gain decision.
        worker_count = min(len(group), 4, max(1, (os.cpu_count() or 2) // 2))
        pcm_paths = [raw.with_suffix(".wav") for raw in raw_paths]
        # Start dense tracks first. Keep score order for the actual sample
        # sums, returned measurements and file names.
        active = [i for i, (index, _) in enumerate(group) if sources[index][0] is not None]
        indexed = len(active) > 1
        order = sorted(range(len(group)), key=lambda i: group[i][1].get("note_count") or 0, reverse=True)
        with ThreadPoolExecutor(max_workers=worker_count) as workers:
            renders = {}
            for i in order:
                index, track = group[i]
                renders[i] = workers.submit(render_stem, index, track, *sources[index], speed,
                                            minimum_seconds, ffmpeg, renderer, raw_paths[i], indexed)
            measurements = [renders[i].result() for i in range(len(group))]
            if indexed:
                command = [str(renderer), "--indexed-peak"]
                for i in active:
                    command.extend((str(raw_paths[i]), str(measurements[i]["frames"])))
                result = subprocess.run(command, capture_output=True, text=True)
                if result.returncode:
                    raise RuntimeError("The score's synchronized stem levels could not be measured.")
                group_peak = float(json.loads(result.stdout)["peak"])
            else:
                group_peak = max(float(value["peak"]) for value in measurements)
            gain = balance_gain({"peak": group_peak})
            jobs = [workers.submit(convert_stem, renderer, raw, pcm, metadata["frames"], gain,
                                   index, indexed and sources[index][0] is not None)
                    for (index, _), raw, pcm, metadata in zip(group, raw_paths, pcm_paths, measurements)]
            for job in jobs:
                job.result()
        values = []
        for position, (metadata, pcm) in enumerate(zip(measurements, pcm_paths)):
            output = cache_directory / f"{key}_{position}.wav"
            pcm.replace(output)
            values.append({"audio_path": str(output.resolve()), "duration_seconds": metadata["frames"] / 48000.0,
                "sample_rate": 48000, "peak": metadata["peak"] * gain,
                "active_rms": metadata.get("active_rms", 0) * gain,
                "source_peak": metadata["peak"], "source_active_rms": metadata.get("active_rms", 0),
                "preparation_gain": gain, "level_group": group_kind, "group_peak_bound": group_peak,
                "source_controllers_baked": group_kind == "score_midi",
                "first_audible_seconds": metadata.get("first_audible_seconds", 0.0)})
        publish(metadata_path, {"version": VERSION, "stems": values})
        return values


def align_external_audio(song, audio_sources, ffmpeg, cache_directory):
    backing = song["backing"]
    default_mode = backing.get("external_audio", {}).get("offset_mode", "manual")
    alignments = {}
    for index, (source, offset) in audio_sources.items():
        track = backing["tracks"][index]
        mode = track.get("offset_mode", default_mode)
        if mode == "auto":
            from auto_backing_alignment import resolve_alignment
            reference = {"backing": backing["audio_timeline"]} if backing.get("audio_timeline") else song
            alignment = resolve_alignment(reference, source, ffmpeg, cache_directory)
            offset = float(alignment.get("offset_seconds", 0.0))
            if not math.isfinite(offset): raise ValueError("Automatic audio offset must be finite.")
            audio_sources[index] = (source, offset)
        else:
            alignment = {"offset_seconds": offset, "status": "native" if mode == "native" else "manual",
                         "confidence": 1.0,
                         "reason": "Embedded Guitar Pro audio synchronization." if mode == "native"
                         else "Explicit audio timing configuration."}
        alignments[str(track["id"])] = alignment
    return alignments


def prepare(args):
    started = time.perf_counter()
    song = json.loads(args.song_import.read_text(encoding="utf-8"))
    if not isinstance(song, dict):
        raise ValueError("The imported score manifest must be an object.")
    backing = song.get("backing", {})
    tracks = backing.get("tracks", [])
    base_bpm = float(backing.get("bpm", 0))
    if not song.get("ok", False) or not tracks or not math.isfinite(base_bpm) or base_bpm <= 0:
        raise ValueError("The imported score has no valid backing tracks.")
    if len(tracks) > 32:
        raise ValueError("The synchronized player supports at most 32 backing tracks.")
    if not math.isfinite(args.bpm) or not 30 <= args.bpm <= 999:
        raise ValueError("Backing BPM must be between 30 and 999.")
    midi_tracks = [track for track in tracks if track.get("kind", "midi") != "audio_file"]
    if midi_tracks: require_soundfont()
    midi_paths = [Path(track["midi_path"]) for track in midi_tracks]
    if any(not path.is_file() for path in midi_paths):
        raise FileNotFoundError("An imported backing MIDI track is missing.")
    audio_sources = {}
    external = backing.get("external_audio", {})
    for index, track in enumerate(tracks):
        if track.get("kind") != "audio_file": continue
        path = Path(track["audio_path"])
        if not path.is_absolute(): path = args.song_import.parent / path
        if not path.is_file(): raise FileNotFoundError("An external backing audio file is missing.")
        offset = float(track.get("offset_seconds", external.get("offset_seconds", 0)))
        if not math.isfinite(offset): raise ValueError("External audio offset must be finite.")
        audio_sources[index] = (path, offset)
    source_paths = {path.resolve() for path in midi_paths + [entry[0] for entry in audio_sources.values()]}
    if any((args.output / f"track_{index}.wav").resolve() in source_paths for index in range(len(tracks))):
        raise ValueError("Backing output must not overwrite an original source file.")
    ffmpeg, ffmpeg_version = find_ffmpeg() if audio_sources else (None, "")
    renderer, renderer_hash = build_renderer()
    inputs = [args.song_import, *midi_paths, *[entry[0] for entry in audio_sources.values()]]
    key = hashlib.sha256((digest(inputs) + bundle_fingerprint(ROOT) + ffmpeg_version +
                          repr(args.bpm)).encode()).hexdigest()
    manifest_path = args.output / "backing.json"
    if manifest_path.exists():
        try:
            cached = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            cached = {}
        if not isinstance(cached, dict): cached = {}
        if cached.get("ok") and cached.get("version") == VERSION and cached.get("cache_key") == key and all(Path(track["audio_path"]).is_file() for track in cached.get("tracks", [])):
            return cached
    speed = args.bpm / base_bpm
    length_beats = float(backing.get("length_beats", 0))
    tempos = backing.get("tempo_map") or [{"beat": 0, "bpm": base_bpm}]
    minimum_seconds = musical_seconds(tempos, length_beats) / speed
    if not math.isfinite(minimum_seconds) or not 0 <= minimum_seconds < 7199.5:
        raise ValueError("The score duration is invalid or exceeds the two-hour preparation limit.")
    cache_directory = args.output.parent / "stems-v5"
    cache_directory.mkdir(parents=True, exist_ok=True)
    renderer_signature = digest(ROOT / name for name in INPUTS["workflow"]) + renderer_hash
    midi_signature = renderer_signature + digest([FONT]) if midi_tracks else ""
    external_signature = renderer_signature + ffmpeg_version
    if audio_sources and backing.get("audio_timeline"):
        spans = backing_timeline.plan(backing, speed)
        if spans is not None:
            external_signature += hashlib.sha256(repr(spans).encode()).hexdigest()
            for index in audio_sources:
                tracks[index]["_audio_spans"] = spans
    score_group = [(index, track) for index, track in enumerate(tracks) if index not in audio_sources]
    score_sources = {index: (None if track.get("note_count") == 0 else Path(track["midi_path"]), 0.0)
                     for index, track in score_group}
    # Render the independent recording immediately after alignment. Waiting
    # for parallel score synthesis before converting it leaves idle time.
    groups = [([(index, tracks[index])], "external_audio") for index in audio_sources]
    if score_group:
        groups.append((score_group, "score_midi"))
    prepared = [None] * len(tracks)
    with ThreadPoolExecutor(max_workers=1) as worker:
        # MIDI synthesis is already on the score clock. The recording's offset
        # is only needed by the separate external-audio groups.
        score_job = None
        if score_group and audio_sources:
            score_job = worker.submit(prepare_group, score_group, "score_midi", score_sources,
                                      speed, minimum_seconds, ffmpeg, renderer, midi_signature, cache_directory)
        alignments = align_external_audio(song, audio_sources, ffmpeg, args.output.parent / "alignment")
        sources = {**score_sources, **audio_sources}
        for group, group_kind in groups:
            if group_kind == "score_midi" and score_job is not None:
                values = score_job.result()
            else:
                signature = midi_signature if group_kind == "score_midi" else external_signature
                values = prepare_group(group, group_kind, sources, speed, minimum_seconds,
                                       ffmpeg, renderer, signature, cache_directory)
            for (index, track), value in zip(group, values):
                track.pop("_audio_spans", None)
                entry = {**track, **value}
                if index in audio_sources:
                    entry.update(source_audio_path=str(audio_sources[index][0].resolve()),
                                 offset_seconds=audio_sources[index][1], alignment=alignments[str(entry["id"])])
                prepared[index] = entry
    return {"ok": True, "version": VERSION, "cache_key": key, "target_bpm": args.bpm,
            "source_bpm": base_bpm, "length_beats": length_beats,
            "duration_seconds": max(track["duration_seconds"] for track in prepared),
            "mix_gain": 1.0, "audio_mix_gain": 1.0,
            "normalization": {"method": "source_relative_peak_v2", "max_gain": 1.0,
                "score_group": "samplewise_sum_absolute", "external_audio": "independent_peak_only",
                "track_peak_ceiling": TRACK_PEAK, "mix_limiter_ceiling_db": -1.5},
            "alignment": alignments, "preparation_seconds": time.perf_counter() - started,
            "ffmpeg_version": ffmpeg_version.splitlines()[0] if ffmpeg_version else "",
            "soundfont": "SONiVOX / Apache-2.0" if midi_tracks else "", "tracks": prepared}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    operations = parser.add_mutually_exclusive_group()
    operations.add_argument("--check-dependencies", action="store_true",
                        help="verify backing tools without compiling or writing a cache")
    operations.add_argument("--warm-tools", action="store_true",
                            help="build stale tools at low priority without decoding songs")
    parser.add_argument("--midi-only", action="store_true",
                        help="check MIDI synthesis without external-audio decoding or alignment")
    parser.add_argument("--song-import", type=Path)
    parser.add_argument("--bpm", type=float)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.warm_tools:
        try:
            warm_tools()
        except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired):
            return 1
        return 0
    if args.check_dependencies:
        try:
            print(json.dumps({"ok": True, **check_dependencies(args.midi_only)}))
        except (ValueError, OSError, RuntimeError) as error:
            print(json.dumps({"ok": False, "error": str(error)}))
            return 1
        return 0
    if args.song_import is None or args.bpm is None or args.output is None:
        parser.error("rendering requires --song-import, --bpm and --output")
    args.output.mkdir(parents=True, exist_ok=True)
    try:
        value = prepare(args)
    except (ValueError, TypeError, KeyError, OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        value = {"ok": False, "version": VERSION, "target_bpm": args.bpm, "error": str(error)}
    publish(args.output / "backing.json", value)
    print(json.dumps({"ok": value["ok"], "manifest": str((args.output / "backing.json").resolve()),
                      "error": value.get("error", "")}))
    return 0 if value["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
