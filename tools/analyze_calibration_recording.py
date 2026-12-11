#!/usr/bin/env python3
"""Review a local practice WAV against the chart, live detector and game judgments.

This never plays or uploads audio. It reports evidence from the saved input,
not an assumed cause of a player's misses. Run after the recording is finalized:
  python3 tools/analyze_calibration_recording.py recordings/session.wav
  python3 tools/analyze_calibration_recording.py recordings/TIME_SONG --take 1
"""
from __future__ import annotations

import argparse
import array
import csv
from collections import Counter
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import statistics
import struct
import sys
import tempfile

import offline_audio
from recording_archive import RecordingArchive


def read_wav(path: Path, include_samples: bool = False) -> dict:
    raw = path.read_bytes()
    if len(raw) < 12 or raw[:4] != b"RIFF" or raw[8:12] != b"WAVE":
        raise ValueError("Not a little-endian RIFF/WAVE file")
    declared_end = struct.unpack_from("<I", raw, 4)[0] + 8
    if declared_end != len(raw):
        raise ValueError("WAV is not finalized, or its RIFF size does not match the file")
    fmt = None
    payload = None
    position = 12
    while position + 8 <= len(raw):
        kind = raw[position:position + 4]
        size = struct.unpack_from("<I", raw, position + 4)[0]
        start = position + 8
        end = start + size
        if end > len(raw):
            raise ValueError("Truncated WAV chunk")
        if kind == b"fmt ":
            if size < 16:
                raise ValueError("Invalid WAV format chunk")
            fmt = struct.unpack_from("<HHIIHH", raw, start)
        elif kind == b"data":
            payload = raw[start:end]
        position = end + (size & 1)
    if fmt is None or payload is None:
        raise ValueError("Missing WAV format or samples")
    encoding, channels, rate, _, block_align, bits = fmt
    if channels != 1 or rate <= 0:
        raise ValueError("This diagnostic expects the app's mono input recording")
    if encoding == 3 and bits == 32 and block_align == 4:
        samples = array.array("f")
        samples.frombytes(payload)
        if sys.byteorder != "little":
            samples.byteswap()
    elif encoding == 1 and bits == 16 and block_align == 2:
        pcm = array.array("h")
        pcm.frombytes(payload)
        if sys.byteorder != "little":
            pcm.byteswap()
        samples = array.array("f", (value / 32768.0 for value in pcm))
    else:
        raise ValueError("Supported recordings: mono float32 or PCM16 WAV")
    if len(payload) % block_align:
        raise ValueError("WAV sample count is incomplete")
    # Avoid expanding a song's float array into millions of Python float objects.
    squared = 0.0
    finite_count = 0
    peak = 0.0
    clipped = 0
    for sample in samples:
        if not math.isfinite(sample):
            continue
        finite_count += 1
        squared += sample * sample
        peak = max(peak, abs(sample))
        clipped += abs(sample) >= .99
    rms = math.sqrt(squared / max(1, finite_count))
    result = {"rate": rate, "channels": channels, "frames": len(samples),
            "duration_seconds": len(samples) / rate,
            "peak": peak,
            "rms_dbfs": 20 * math.log10(max(rms, 1e-12)),
            "clipped_samples": clipped,
            "nonfinite_samples": len(samples) - finite_count}
    if include_samples:
        result["samples"] = samples
    return result


def read_events(path: Path) -> list[dict]:
    with path.open(encoding="utf-8") as source:
        return parse_events(source, path.name)


def parse_events(source, filename: str) -> list[dict]:
    events = []
    for line_number, line in enumerate(source, 1):
        if not line.strip():
            continue
        value = json.loads(line)
        if not isinstance(value, dict):
            raise ValueError(f"{filename}:{line_number} is not an event object")
        events.append(value)
    return events


def percentile(values: list[float], fraction: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    position = (len(ordered) - 1) * fraction
    lower = int(position)
    upper = min(len(ordered) - 1, lower + 1)
    return ordered[lower] + (ordered[upper] - ordered[lower]) * (position - lower)


def summarize(wav: Path, events_path: Path | None = None, audio: dict | None = None) -> dict:
    audio = audio if audio is not None else read_wav(wav)
    event_file = events_path or wav.with_suffix(".events.jsonl")
    return summarize_events(wav, event_file, audio, read_events(event_file))


def summarize_events(wav: Path, event_file: Path, audio: dict, events: list[dict]) -> dict:
    starts = [event for event in events if event.get("type") == "recording_start"]
    ends = [event for event in events if event.get("type") == "recording_end"]
    onsets = [event for event in events if event.get("type") == "onset"]
    pitches = [event["pitch"] for event in events
               if event.get("type") == "pitch" and isinstance(event.get("pitch"), dict)]
    blocks = [event for event in events if event.get("type") == "audio_block"]
    onset_times = sorted(float(event["sample_host_seconds"]) for event in onsets)
    confirmations: dict[float, dict] = {}
    for pitch in pitches:
        if pitch.get("recognition_measured") and pitch.get("pitch_stable"):
            onset = float(pitch.get("onset_host_seconds", 0))
            confirmations.setdefault(onset, pitch)
    measured = [confirmations[time] for time in onset_times if time in confirmations]
    intervals = [(b - a) * 1000 for a, b in zip(onset_times, onset_times[1:])]
    latencies = [float(event["recognition_latency_ms"]) for event in measured
                 if float(event.get("recognition_latency_ms", -1)) >= 0]
    rejection_counts = Counter(str(pitch.get("pitch_rejection", "unknown")) for pitch in pitches)
    gaps = [event for event in blocks if abs(float(event.get("gap_seconds", 0))) > 0.001]
    recorded_frames = sum(int(event.get("frame_count", 0)) for event in blocks)
    ending = ends[-1] if ends else {}
    diagnostics = ending.get("diagnostics", {})
    return {"wav_path": str(wav), "events_path": str(event_file), "audio": audio,
            "finalized": bool(ends), "recording_ok": ending.get("ok"),
            "recording_reason": ending.get("reason"), "metadata": starts[0].get("metadata", {}) if starts else {},
            "frame_count_matches_events": recorded_frames == audio["frames"],
            "audio_discontinuities": len(gaps),
            "dropped_frames": diagnostics.get("dropped_frames"),
            "invalid_timestamps": diagnostics.get("invalid_timestamps"),
            "onset_count": len(onsets), "confirmed_onsets": len(measured),
            "onsets_without_stable_pitch": len(onsets) - len(measured),
            "onset_times_host_seconds": onset_times,
            "onset_intervals_ms": intervals,
            "recognition_median_ms": statistics.median(latencies) if latencies else None,
            "recognition_p95_ms": percentile(latencies, 0.95),
            "pitch_frames": len(pitches), "pitch_rejections": dict(rejection_counts),
            "gate_open_frames": sum(bool(event.get("noise_gate", {}).get("gate_open")) for event in pitches),
            "calibrating_frames": sum(bool(event.get("noise_gate", {}).get("calibrating")) for event in pitches)}


HIT_GRADES = {"PERFECT", "GOOD", "EARLY", "LATE"}
REASON_TEXT = {
    "chord_voice_omitted": offline_audio.ATTRIBUTION_TEXT["chord_voice_omitted"],
    "hit": "游戏已命中",
    "score_conflict": offline_audio.ATTRIBUTION_TEXT["score_conflict"],
    "score_conflict_unconfirmed": offline_audio.ATTRIBUTION_TEXT["score_conflict_unconfirmed"],
    "manual_skip": "玩家在等待模式主动跳过，记为未完成",
    "not_reached": "录音结束时尚未到该音符判定截止点",
    "clock_unmapped": "时钟未同步，无法可靠对齐音频起音",
    "gate_calibrating_observed": "窗口附近噪声门仍在校准",
    "gate_closed_observed": "窗口附近噪声门保持关闭",
    "no_pitch_telemetry": "没有对应音高诊断数据",
    "no_onset_in_window": "窗口内没有检测起音，不能据此区分未弹、偏拍或检测漏起音",
    "onset_without_confirmed_pitch": "有起音，但没有稳定音高确认",
    "different_pitch_observed": "稳定确认的音高与目标不同",
    "confirmation_after_deadline": "原生音高确认发生在判定截止之后",
    "delivery_after_deadline": "正确确认到达游戏时已过判定截止",
    "confirmed_pitch_but_miss": "有正确原生音高确认，游戏仍未记为命中，需查看逐次事件",
    "confirmation_delivery_unobserved": "本次起音已确认，但没有对应的游戏接收记录，无法确定递送或判定原因",
    "onset_assigned_other_target": "与独立音频匹配的同次起音被游戏记给其他目标",
    "judgment_assignment_uncertain": "本次起音的历史接收记录不能唯一关联判定目标",
    "audio_attack_unresolved": "没有可一对一关联的独立音频攻击，不能用邻音确认本目标",
    "continuation_requires_review": "延续或连音目标不要求新拨弦，须结合前驱与持续音高核对，单音起音复查不能判定责任",
    "outside_input_window": "同次原生起音的可用时刻在接受窗外；包含采集等待，不能仅据此归因玩家偏拍",
    "gp_evidence_unverified": "GP复音或技巧目标尚无独立验证，不能用单音YIN或持续主音确认替代新分量证据",
    "gp_judgment_unverified": "单音及新分量证据相符，但相邻目标归属与持续状态尚未重放，不能据此认定判定错误",
}

TARGET_CONTRACT_FIELDS = ("attack_required", "pitch_required", "tie_continuation", "techniques",
                          "attack_group", "source_note_id", "tie_origin_id", "tie_destination_id",
                          "hammer_origin_id", "slide_origin_id", "staff_id", "pitch_curve", "score_assist")


def _score_position(note: dict) -> tuple:
    return note.get("loop_round") or 1, note.get("chart_due_usec", note.get("due_usec")), note.get("midi"), note.get("string")


def _target_ids_by_position(by_id: dict[int, dict]) -> dict[tuple, list[int]]:
    positions: dict[tuple, list[int]] = {}
    for target_id, target in by_id.items():
        position = _score_position(target)
        if None not in position[1:]:
            positions.setdefault(position, []).append(target_id)
    return positions


def _judged_target_id(event: dict, by_id: dict[int, dict], positions: dict[tuple, list[int]]) -> int | None:
    target_id = int(event.get("id", -1))
    position = _score_position(event)
    # Legacy events may contain only a scheduled ID. When a complete position
    # disagrees with the ID, require a unique voice before remapping it.
    target = by_id.get(target_id)
    if target is not None and (None in position[1:] or _score_position(target) == position):
        return target_id
    matches = positions.get(position, [])
    return matches[0] if len(matches) == 1 else None


def game_session(game_events: list[dict]) -> dict:
    sessions = [event for event in game_events if event.get("type") == "session"]
    if not sessions:
        raise ValueError("Game sidecar has no session header")
    session = sessions[0].copy()
    targets = session.get("targets", [])
    if not isinstance(targets, list):
        raise ValueError("Game sidecar targets must be a list")
    by_id = {int(target.get("id", -1)): target for target in targets}
    for event in game_events:
        if event.get("type") == "target" and isinstance(event.get("note"), dict):
            target = event["note"]
            by_id.setdefault(int(target.get("id", -1)), target)
    positions = _target_ids_by_position(by_id)
    # Finite GP headers can use source IDs while judges use scheduled IDs.
    # Only reconcile explicit automatic grades, at the same score position.
    assisted_positions: dict[tuple, list[int]] = {}
    for target_id, target in by_id.items():
        if target.get("score_assist"):
            assisted_positions.setdefault(_score_position(target), []).append(target_id)
    for event in game_events:
        if event.get("type") == "chord_voice_omitted":
            omitted_id = _judged_target_id(event, by_id, positions)
            if omitted_id is not None:
                by_id[omitted_id] = dict(by_id[omitted_id], chord_voice_omitted=True)
        if event.get("type") != "judge" or event.get("reason") != "score_conflict":
            continue
        target_id = int(event["id"])
        position = _score_position(event)
        if target_id not in by_id or _score_position(by_id[target_id]) != position:
            matches = assisted_positions.get(position, [])
            if len(matches) != 1:
                continue
            target_id = matches[0]
        by_id[target_id] = dict(by_id[target_id], score_assist=True, score_conflict_judge=event)
    session["targets"] = sorted(by_id.values(), key=lambda target: int(target["due_usec"]))
    return session


def native_onset_evidence(events: list[dict], game_events: list[dict],
                          target_ids: dict[int, int | None] | None = None) -> list[dict]:
    """Follow each actual native onset, never a target's overlapping hit window."""
    by_time: dict[float, dict] = {}
    for event in events:
        if event.get("type") != "onset" or event.get("sample_host_seconds") is None:
            continue
        sample = float(event["sample_host_seconds"])
        by_time.setdefault(round(sample, 6), {
            "sample_host_seconds": sample,
            "available_host_seconds": float(event.get("available_host_seconds", sample)),
            "onset_id": event.get("onset_id"), "session_id": event.get("session_id"),
            "confirmations": {}, "attack_confirmations": {}, "attack_evidence_explicit": False,
            "judgments": [], "unresolved_judgments": [],
        })

    for source, delivered in ((events, False), (game_events, True)):
        for event in source:
            if event.get("type") != "pitch":
                continue
            pitch = event if delivered else event.get("pitch", {})
            record = by_time.get(round(float(pitch.get("onset_host_seconds", 0)), 6))
            if record is None:
                continue
            # Native events have no ID in older recordings. Pitch telemetry can
            # supply it, but only for this exact native sample timestamp.
            if any(record.get(key) is not None and pitch.get(key) is not None
                   and record[key] != pitch[key] for key in ("onset_id", "session_id")):
                continue
            for key in ("onset_id", "session_id"):
                if record[key] is None and pitch.get(key) is not None:
                    record[key] = pitch[key]
            if "onset_notes" in pitch:
                record["attack_evidence_explicit"] = True
            if not pitch.get("recognition_measured"):
                continue
            field = "first_game_received_usec" if delivered else "first_decision_host_seconds"
            value = pitch.get("received_usec" if delivered else "decision_host_seconds")
            scalar = [int(pitch.get("midi", -1))] if pitch.get("pitch_stable") else []
            fresh = [int(midi) for midi in pitch.get("onset_notes", [])
                     if isinstance(midi, (int, float)) and not isinstance(midi, bool) and 0 <= midi <= 127]
            for key, midis in (("confirmations", scalar), ("attack_confirmations", fresh)):
                for midi in midis:
                    confirmation = record[key].setdefault(midi, {"midi": midi})
                    if value is not None:
                        confirmation[field] = min(confirmation.get(field, value), value)

    records = sorted(by_time.values(), key=lambda record: record["sample_host_seconds"])
    for index, event in enumerate(game_events):
        if event.get("type") != "judge" or event.get("grade") not in HIT_GRADES or event.get("reason") == "score_conflict":
            continue
        target_id = int(event.get("id", -1)) if target_ids is None else target_ids.get(index)
        sample = float(event.get("onset_host_seconds", 0))
        onset_id = event.get("onset_id")
        explicit = sample > 0 or onset_id is not None and onset_id > 0
        if explicit:
            candidates = [record for record in records
                          if (sample <= 0 or abs(record["sample_host_seconds"] - sample) <= .000001)
                          and (onset_id is None or onset_id <= 0 or record["onset_id"] == onset_id)
                          and (not event.get("session_id") or record["session_id"] == event["session_id"])]
        else:
            # Historical judges precede their pitch log by tens of microseconds
            # in the same receive batch. Infer only a unique FIRST confirmation
            # within 1 ms; a later ringing-tail frame is not a new association.
            received = event.get("received_usec")
            candidates = [] if received is None else [record for record in records
                if not record["judgments"] and any(
                    confirmation["midi"] == int(event.get("midi", -1))
                    and confirmation.get("first_game_received_usec") is not None
                    and abs(confirmation["first_game_received_usec"] - received) <= 1000
                    for confirmation in record["confirmations"].values())]
        if len(candidates) == 1 and target_id is not None:
            candidates[0]["judgments"].append({
                "id": target_id, "grade": event["grade"],
                "reason": event.get("reason"),
                "received_usec": event.get("received_usec"), "inferred": not explicit,
                "association": "received_batch" if not explicit else "onset_identity",
            })
        elif candidates and target_id is None:
            for record in candidates:
                record["unresolved_judgments"].append({"id": int(event.get("id", -1)),
                    "inferred": not explicit, "reason": "unresolved_target_identity"})
        elif len(candidates) > 1:
            for record in candidates:
                record["unresolved_judgments"].append({"id": target_id,
                    "inferred": not explicit, "reason": "ambiguous_onset_identity" if explicit else "ambiguous_received_batch"})
    for record in records:
        record["confirmations"] = list(record["confirmations"].values())
        record["attack_confirmations"] = list(record["attack_confirmations"].values())
        record["confirmed_midi"] = sorted(confirmation["midi"] for confirmation in record["confirmations"]
                                          if "first_decision_host_seconds" in confirmation)
    return records


def correlate_game(events: list[dict], game_events: list[dict]) -> dict:
    session = game_session(game_events)
    targets = session["targets"]
    offset = float(session.get("clock_offset_seconds", 0))
    mapped = bool(session.get("clock_ready", False))
    timing_offset = float(session.get("timing_offset_ms", 0)) / 1000
    window = float(session.get("hit_window_ms", 250)) / 1000
    grace = float(session.get("delivery_grace_ms", 150)) / 1000
    tempo = float(session.get("bpm", 60))
    onsets = [event for event in events if event.get("type") == "onset"]
    native_pitch = [event["pitch"] for event in events
                    if event.get("type") == "pitch" and isinstance(event.get("pitch"), dict)]
    gp_extended = any(pitch.get("extended_guitar") for pitch in native_pitch)
    attack_sizes = Counter((target.get("loop_round"), str(target.get("attack_group", target.get("beat")))) for target in targets
                           if target.get("attack_required", True) and not target.get("score_assist"))
    game_pitch = [event for event in game_events if event.get("type") == "pitch"]
    extra_wrong = [event.copy() for event in game_events
                   if event.get("type") == "judge" and event.get("grade") == "WRONG" and event.get("extra") is True]
    summaries = [event["summary"] for event in game_events
                 if event.get("type") in {"end", "pause"} and isinstance(event.get("summary"), dict)]
    judgments: dict[int, list[dict]] = {}
    target_ids: dict[int, int | None] = {}
    by_id = {int(target.get("id", -1)): target for target in targets}
    positions = _target_ids_by_position(by_id)
    for index, event in enumerate(game_events):
        if event.get("type") == "judge" and event.get("extra") is not True and event.get("reason") != "score_conflict":
            target_id = _judged_target_id(event, by_id, positions)
            target_ids[index] = target_id
            if target_id is not None:
                judgments.setdefault(target_id, []).append(event)
    stop_ticks = [int(event["received_usec"]) for event in game_events
                  if event.get("type") in {"end", "pause"} and event.get("received_usec") is not None]
    native_ends = [float(event["ended_host_seconds"]) for event in events
                   if event.get("type") == "recording_end" and event.get("ended_host_seconds") is not None]
    ended_tick = max(stop_ticks, default=0)
    if not ended_tick and mapped and native_ends:
        ended_tick = round((native_ends[-1] - offset) * 1000000)
    groups: dict[str, dict] = {}
    rows = []
    for target in targets:
        target_id = int(target.get("id", -1))
        due_tick = int(target["due_usec"])
        assisted = bool(target.get("score_assist"))
        due_host = due_tick / 1000000 + offset + (0 if assisted else timing_offset)
        deadline = due_host if assisted else due_host + window + grace
        duration_beats = float(target.get("duration_beats", float(target.get("duration_usec", 0)) / 1000000 * tempo / 60))
        rhythm = "quarter" if abs(duration_beats - 1) < 0.01 else "eighth" if abs(duration_beats - 0.5) < 0.01 else "other"
        note_judgments = judgments.get(target_id, [])
        if assisted:
            note_judgments = [target["score_conflict_judge"]] if "score_conflict_judge" in target else []
        grades = [str(event.get("grade", "")) for event in note_judgments]
        hit = any(grade in HIT_GRADES for grade in grades)
        physical_onsets = [] if assisted else onsets
        nearby = [event for event in physical_onsets
                  if abs(float(event.get("available_host_seconds", event.get("sample_host_seconds", 0))) - due_host) <= window]
        nearest = min(physical_onsets, key=lambda event: abs(float(event.get("available_host_seconds", event.get("sample_host_seconds", 0))) - due_host), default=None)
        onset_samples = {float(event.get("sample_host_seconds", 0)) for event in nearby}
        context = [] if assisted else [pitch for pitch in native_pitch
                   if abs(float(pitch.get("sample_host_seconds", 0)) - due_host) <= window]
        confirmations = [pitch for pitch in native_pitch if pitch.get("recognition_measured") and pitch.get("pitch_stable")
                         and float(pitch.get("onset_host_seconds", 0)) in onset_samples]
        matching = [pitch for pitch in confirmations if int(pitch.get("midi", -1)) == int(target.get("midi", -1))]
        first_confirmed = min(matching, key=lambda pitch: float(pitch.get("decision_host_seconds", float("inf"))), default=None)
        game_matching = [pitch for pitch in game_pitch if pitch.get("recognition_measured") and pitch.get("pitch_stable")
                         and float(pitch.get("onset_host_seconds", 0)) in onset_samples
                         and int(pitch.get("midi", -1)) == int(target.get("midi", -1))]
        first_received = min((int(pitch["received_usec"]) for pitch in game_matching if pitch.get("received_usec") is not None), default=None)
        deadline_tick = round((deadline - offset) * 1000000)
        if assisted:
            if hit:
                reason = "score_conflict"
            elif ended_tick and ended_tick < due_tick:
                reason = "not_reached"
            else:
                reason = "score_conflict_unconfirmed"
        elif hit:
            reason = "hit"
        elif target.get("chord_voice_omitted"):
            reason = "chord_voice_omitted"
        elif any(event.get("reason") == "manual_skip" for event in note_judgments):
            reason = "manual_skip"
        elif not note_judgments and ended_tick and ended_tick < deadline_tick:
            reason = "not_reached"
        elif not mapped:
            reason = "clock_unmapped"
        elif not nearby:
            if any(pitch.get("noise_gate", {}).get("calibrating") for pitch in context):
                reason = "gate_calibrating_observed"
            elif context and not any(pitch.get("noise_gate", {}).get("gate_open") for pitch in context):
                reason = "gate_closed_observed"
            else:
                reason = "no_onset_in_window" if context else "no_pitch_telemetry"
        elif not confirmations:
            reason = "onset_without_confirmed_pitch"
        elif not matching:
            reason = "different_pitch_observed"
        elif first_confirmed is not None and float(first_confirmed.get("decision_host_seconds", 0)) > deadline:
            reason = "confirmation_after_deadline"
        elif first_received is not None and first_received > deadline_tick:
            reason = "delivery_after_deadline"
        else:
            reason = "confirmed_pitch_but_miss"
        nearest_delta = None if nearest is None or not mapped else (float(nearest.get("available_host_seconds", nearest.get("sample_host_seconds", 0))) - due_host) * 1000
        row = {"id": target_id, "beat": target.get("beat"), "rhythm": rhythm,
               "due_usec": due_tick, "expected_midi": target.get("midi"), "string": target.get("string"),
               "due_host_seconds": due_host, "deadline_host_seconds": deadline, "deadline_usec": deadline_tick,
               "fret": target.get("fret"), "duration_beats": duration_beats, "grades": grades,
               "reason": reason, "evidence": REASON_TEXT[reason], "nearby_onsets": len(nearby),
               "nearest_onset_delta_ms": nearest_delta,
               "confirmed_midi": sorted({int(pitch.get("midi", -1)) for pitch in confirmations}),
               "first_correct_game_received_usec": first_received,
               "gate_observations": [{"sample_host_seconds": pitch.get("sample_host_seconds"),
                                      "gate_open": pitch.get("noise_gate", {}).get("gate_open"),
                                      "calibrating": pitch.get("noise_gate", {}).get("calibrating")}
                                     for pitch in context if pitch.get("noise_gate")],
               "rejection_frames": dict(Counter(str(pitch.get("pitch_rejection", "unknown")) for pitch in context))}
        row.update({key: target[key] for key in TARGET_CONTRACT_FIELDS if key in target})
        for field in ("loop_round", "wait_mode", "chart_due_usec", "arrival_wall_usec"):
            if field in target:
                row[field] = target[field]
        row["attack_required"] = bool(target.get("attack_required", True))
        row["simultaneous_attack_targets"] = attack_sizes[target.get("loop_round"), str(target.get("attack_group", target.get("beat")))]
        row["review_scope"] = "monophonic_attack"
        if assisted:
            row["review_scope"] = "score_conflict"
        elif gp_extended:
            techniques = set(target.get("techniques", [])) - {"tie"}
            row["review_scope"] = ("gp_polyphonic_unverified" if row["simultaneous_attack_targets"] > 1 else
                                   "gp_technique_unverified" if techniques or not target.get("pitch_required", True) else
                                   "gp_single_attack")
        if not assisted:
            row["input_window_start_host_seconds"] = due_host - window
            row["input_window_end_host_seconds"] = due_host + window
        rows.append(row)
        group = groups.setdefault(rhythm, {"notes": 0, "hits": 0, "misses": 0, "not_reached": 0, "reasons": {}})
        group["notes"] += 1
        group["not_reached"] += reason == "not_reached"
        group["hits"] += hit
        group["misses"] += not hit and reason not in {"not_reached", "score_conflict_unconfirmed", "chord_voice_omitted"}
        group["reasons"][reason] = group["reasons"].get(reason, 0) + 1
    for row in rows:
        if row["attack_required"] or row.get("score_assist"):
            continue
        row["review_scope"] = "continuation_unverified"
        preceding = [note for note in rows if note.get("string") == row.get("string")
                     and note.get("staff_id", 0) == row.get("staff_id", 0)
                     and note.get("loop_round") == row.get("loop_round")
                     and float(note.get("beat", 0)) < float(row.get("beat", 0))]
        previous = max(preceding, key=lambda note: float(note.get("beat", 0)), default=None)
        row["predecessor_evidence"] = None if previous is None else {
            "id": previous["id"], "grades": previous["grades"],
            "held_seconds": None, "note": "续段需前驱/持续证据；现有侧录未保存逐目标持续完成量"}
    return {"clock_ready": mapped, "bpm": tempo, "gp_extended": gp_extended, "groups": groups, "notes": rows,
            "practice_transport": bool(session.get("practice_transport")),
            "scoring": session.get("scoring"), "summary": summaries[-1] if summaries else {},
            "extra_wrong_count": len(extra_wrong), "extra_wrong_events": extra_wrong,
            "native_onset_evidence": native_onset_evidence(events, game_events, target_ids),
            "interpretation": "证据分类不是真值。单音YIN只能核对明确单音攻击，GP复音、技巧及连音/延续尚未独立验证。这里只区分记录的起音可用时刻接受窗与确认/接收截止，未重放相邻目标归属和逐目标held_seconds；稳定主音不能替代GP显式新攻击分量。"}


def analyze_recording(wav: Path, events_path: Path | None = None, game_path: Path | None = None) -> dict:
    if events_path is None and game_path is None:
        archive, segment = RecordingArchive.for_wav(wav)
        if archive is not None and archive.schema_version == 2:
            return analyze_archive_take(archive, segment)
    pcm = read_wav(wav, include_samples=True)
    event_file = events_path or wav.with_suffix(".events.jsonl")
    game_file = game_path or wav.with_suffix(".game.jsonl")
    game_events = read_events(game_file) if game_file.exists() else []
    if game_path is not None and not game_events:
        raise ValueError(f"Game sidecar does not exist or is empty: {game_file}")
    return analyze_take_data(wav, event_file, game_file, pcm, read_events(event_file), game_events)


def analyze_take_data(wav: Path, event_file: Path, game_file: Path, pcm: dict,
                      native_events: list[dict], game_events: list[dict],
                      incomplete_reason: str | None = None) -> dict:
    samples = pcm.pop("samples")
    result = summarize_events(wav, event_file, pcm, native_events)
    session = game_session(game_events) if game_events else result.get("metadata", {})
    result["offline_audio"] = offline_audio.analyze(samples, pcm["rate"], native_events, session)
    if incomplete_reason:
        result["recording_incomplete"] = incomplete_reason
    elif game_events:
        result["game_path"] = str(game_file)
        result["game"] = correlate_game(native_events, game_events)
        offline_audio.attach_evidence(result["game"], result["offline_audio"], float(session.get("hit_window_ms", 250)), REASON_TEXT)
    return result


def analyze_archive_take(archive: RecordingArchive, take) -> dict:
    segment = archive.segment(take)
    if archive.archive_state == "pending" or archive.manifest.get("status") == "recording":
        raise ValueError("Recording is still being saved; try again after archival")
    with archive.source(segment, "wav") as wav:
        pcm = read_wav(wav, include_samples=True)
    event_file = archive.member(segment, "events")
    game_file = archive.member(segment, "game")
    with archive.open_text(segment, "events") as source:
        native_events = parse_events(source, event_file.name)
    game_events = []
    if archive.schema_version == 2 or game_file.is_file():
        with archive.open_text(segment, "game") as source:
            game_events = parse_events(source, game_file.name)
    incomplete_reason = None
    if archive.schema_version == 2:
        end = native_events[-1] if native_events else {}
        diagnostics = end.get("diagnostics", {})
        lost_frames = isinstance(diagnostics, dict) and bool(diagnostics.get("dropped_frames"))
        if (segment.get("status") == "failed" or segment.get("trace_error") or lost_frames
                or not end.get("ok") or not end.get("finalized") or end.get("frames") != pcm["frames"]
                or end.get("type") != "recording_end" or not game_events or game_events[-1].get("type") != "end"):
            incomplete_reason = str(segment.get("trace_error") or segment.get("error") or "录音或判定记录未完整收尾")
    return analyze_take_data(archive.member(segment, "wav"), event_file, game_file, pcm,
                             native_events, game_events, incomplete_reason)


def note_name(midi) -> str:
    if midi is None or int(midi) < 0:
        return "—"
    midi = int(midi)
    return ("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")[midi % 12] + str(midi // 12 - 1)


def markdown_report(result: dict) -> str:
    audio = result["audio"]
    median = "—" if result["recognition_median_ms"] is None else f"{result['recognition_median_ms']:.1f}"
    p95 = "—" if result["recognition_p95_ms"] is None else f"{result['recognition_p95_ms']:.1f}"
    metadata = result.get("metadata", {})
    title = str(metadata.get("song_title", metadata.get("title", ""))).replace("|", "\\|")
    lines = ["# 演奏录音分析", "", f"曲目：{title}。" if title else "",
             f"录音：`{Path(result['wav_path']).name}`。{audio['rate']} Hz，单声道，{audio['duration_seconds']:.3f} 秒。", "",
             f"平均电平 {audio['rms_dbfs']:.1f} dBFS，峰值 {audio['peak']:.4f}；削波样本 {audio['clipped_samples']}，音频时间间断 {result['audio_discontinuities']}。",
             f"WAV 已结束：{result['finalized']}；记录成功：{result['recording_ok']}；音频块帧数一致：{result['frame_count_matches_events']}。", "",
             f"实时检测到 {result['onset_count']} 个起音，其中 {result['confirmed_onsets']} 个取得稳定音高确认，{result['onsets_without_stable_pitch']} 个尚无稳定确认。",
             f"原生识别耗时中位数 / p95：{median} / {p95} ms。", ""]
    lines += ["来源：合成测试信号（非真实演奏）。" if metadata.get("simulation") else "来源：所选输入设备的录音。", ""]
    offline = result.get("offline_audio", {})
    if offline:
        lines += [f"独立音频复查：{len(offline.get('onsets', []))} 个包络起音；降采样后 YIN 单音估计，使用 {offline['backend']}。",
                  "此复查直接分析原始 WAV，不以实时音高作为答案；它也可能受谐波、噪声、失真及叠音影响，结论均为证据或疑似原因。", ""]
    game = result.get("game")
    if game is not None:
        if game.get("practice_transport"):
            lines += ["练习目标按本轮已经结算的音符记录。等待期间和未到达的位置不计漏弹。逐音符命中的 WAV 时间指向识别到的输入，不能用此处音差衡量跟拍快慢。", ""]
        lines += ["复查边界：" + game.get("interpretation", ""), ""]
        summary = game.get("summary", {})
        scoring = summary.get("scoring") if isinstance(summary, dict) else None
        scoring = scoring if isinstance(scoring, dict) else game.get("scoring")
        if isinstance(scoring, dict):
            lines += [f"计分版本：`{scoring.get('version', '—')}`；综合评分 {scoring.get('performance_percent', '—')}%。", ""]
        lines += [f"游戏记录的额外错音：{game.get('extra_wrong_count', 0)} 次；单列保存，不计入谱面目标命中或漏弹数量。", ""]
        if game.get("extra_wrong_events"):
            lines += ["## 额外错音事件", "", "以下保留游戏的判定记录，尚未据此作独立音频归因。", "",
                      "| 输入音 | 起音ID | 游戏输入时刻（µs） |", "| --- | ---: | ---: |"]
            for event in game["extra_wrong_events"]:
                lines.append(f"| {note_name(event.get('actual_midi', event.get('midi')))} | {event.get('onset_id', '—')} | {event.get('input_usec', '—')} |")
            lines.append("")
        lines += ["## 逐类结果", "", "| 证据类别 | 音符数 |", "| --- | ---: |"]
        for key, count in game.get("attribution_counts", {}).items():
            lines.append(f"| {offline_audio.ATTRIBUTION_TEXT[key]} | {count} |")
        lines += ["", "## 时值对比", "", "| 时值 | 音符 | 命中 | 未命中 | 和弦容错省略 | 尚未到达 |", "| --- | ---: | ---: | ---: | ---: | ---: |"]
        names = {"quarter": "四分音符", "eighth": "八分音符", "other": "其他时值"}
        for key, group in game["groups"].items():
            lines.append(f"| {names[key]} | {group['notes']} | {group['hits']} | {group['misses']} | {group['reasons'].get('chord_voice_omitted', 0)} | {group['not_reached']} |")
        lines += ["", "## 需复查的音符", "", "时间是 WAV 内的秒数，便于直接试听定位。每行保留实时与独立音频两份证据。", "",
                  "| 音符 | 拍点 | WAV秒 | 目标 / 离线音高 | 离线起音偏差 | 观察结果 |", "| ---: | ---: | ---: | --- | ---: | --- |"]
        for note in game["notes"]:
            if note.get("attribution") in {"agreement", "not_reached", "score_conflict", "chord_voice_omitted"}:
                continue
            review = note.get("offline", {})
            pitch = (review.get("onset") or {}).get("pitch", {})
            heard = note_name(pitch.get("midi")) if pitch.get("clear") else "不确定"
            second = "—" if review.get("audio_seconds") is None else f"{review['audio_seconds']:.3f}"
            delta = "—" if review.get("onset_delta_ms") is None else f"{review['onset_delta_ms']:+.1f} ms"
            observation = note.get("attribution_evidence", note["evidence"])
            lines.append(f"| {note['id'] + 1} | {note['beat']} | {second} | {note_name(note['expected_midi'])} / {heard} | {delta} | {observation}；实时：{note['evidence']} |")
        lines += ["", "录音安静不能证明玩家没弹，也可能是硬件静音或输入路由；缺口、不明确的攻击、叠音或不稳定音高不强行归因。"]
    elif result.get("recording_incomplete"):
        lines += [f"录音资料不完整：{result['recording_incomplete']}。缺失的数据不计为漏识别或漏弹。"]
    else:
        lines += ["没有找到游戏拍点侧录，只能分析音频与原生识别事件，无法逐音判断 MISS。"]
    lines += ["", "完整逐音证据见 `.analysis.json`，可筛选表见 `.notes.csv`；原始 WAV 与事件文件保留供复查。", ""]
    return "\n".join(lines)


def write_notes_csv(result: dict, path: Path) -> None:
    columns = ["note_id", "beat", "string", "fret", "duration_beats", "expected_note", "expected_midi", "game_grades",
               "live_confirmed_midi", "wav_seconds", "offline_note", "offline_midi", "offline_periodicity", "offline_onset_delta_ms",
               "attribution", "attribution_evidence", "live_reason"]
    with atomic_text_file(path, encoding="utf-8-sig") as output:
        writer = csv.DictWriter(output, fieldnames=columns)
        writer.writeheader()
        for note in result.get("game", {}).get("notes", []):
            review = note.get("offline", {})
            pitch = (review.get("onset") or {}).get("pitch", {})
            writer.writerow({"note_id": note["id"], "beat": note["beat"], "string": note.get("string"), "fret": note.get("fret"),
                             "duration_beats": note.get("duration_beats"), "expected_note": note_name(note["expected_midi"]),
                             "expected_midi": note["expected_midi"], "game_grades": ",".join(note["grades"]),
                             "live_confirmed_midi": ",".join(map(str, note["confirmed_midi"])), "wav_seconds": review.get("audio_seconds"),
                             "offline_note": note_name(pitch.get("midi")) if pitch.get("clear") else "uncertain",
                             "offline_midi": pitch.get("midi"), "offline_periodicity": pitch.get("periodicity"),
                             "offline_onset_delta_ms": review.get("onset_delta_ms"), "attribution": note.get("attribution"),
                             "attribution_evidence": note.get("attribution_evidence"), "live_reason": note["reason"]})


@contextmanager
def atomic_text_file(path: Path, encoding: str = "utf-8"):
    temporary = None
    try:
        with tempfile.NamedTemporaryFile("w", encoding=encoding, newline="", dir=path.parent,
                                         prefix="." + path.name + "-", suffix=".tmp", delete=False) as target:
            temporary = Path(target.name)
            yield target
            target.flush()
            os.fsync(target.fileno())
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def atomic_write(path: Path, content: str) -> None:
    with atomic_text_file(path) as output:
        output.write(content)


def take_report_prefix(directory: Path, wav_name: str) -> Path:
    return directory / Path(wav_name.removesuffix(".zst")).stem


def write_take_reports(result: dict, prefix: Path) -> tuple[Path, Path]:
    json_path = Path(str(prefix) + ".analysis.json")
    markdown_path = Path(str(prefix) + ".analysis.md")
    atomic_write(markdown_path, markdown_report(result))
    write_notes_csv(result, Path(str(prefix) + ".notes.csv"))
    atomic_write(json_path, json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    return markdown_path, json_path


def analysis_directory(archive: RecordingArchive) -> Path:
    directory = archive.folder / "analysis"
    if directory.is_symlink():
        raise ValueError("The session's analysis directory cannot be a symbolic link")
    directory.mkdir(exist_ok=True)
    return directory


def take_report_key(archive: RecordingArchive, segment: dict) -> str:
    # Include the actual encoded bytes so corrupt or replaced archive members
    # cannot match a report cached from the verified original.
    key = hashlib.sha256()
    integrity = archive.manifest.get("integrity", {})
    if not isinstance(integrity, dict):
        raise ValueError("Invalid recording integrity index")
    metadata = {"schema": archive.schema_version, "archive_state": archive.archive_state,
                "segment_status": segment.get("status"), "segment_error": segment.get("error"),
                "trace_error": segment.get("trace_error"),
                "offline_backend": offline_audio.backend_name()}
    paths = [Path(__file__), Path(offline_audio.__file__)]
    for kind in ("wav", "events", "game"):
        path = archive.member(segment, kind)
        metadata[kind] = [path.name, integrity.get(path.name), path.is_file()]
        if path.is_file():
            paths.append(path)
    key.update(json.dumps(metadata, sort_keys=True).encode())
    for path in paths:
        checksum = hashlib.sha256()
        with path.open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                checksum.update(chunk)
        key.update(checksum.digest())
    return key.hexdigest()


def analyze_take_to_directory(archive: RecordingArchive, take, directory: Path) -> tuple[dict, Path, Path]:
    segment = archive.segment(take)
    if archive.archive_state == "pending" or archive.manifest.get("status") == "recording":
        raise ValueError("Recording is still being saved; try again after archival")
    prefix = take_report_prefix(directory, archive.member(segment, "wav").name)
    key = take_report_key(archive, segment)
    json_path = Path(str(prefix) + ".analysis.json")
    markdown_path = Path(str(prefix) + ".analysis.md")
    csv_path = Path(str(prefix) + ".notes.csv")
    if json_path.is_file() and markdown_path.is_file() and csv_path.is_file():
        try:
            cached = json.loads(json_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            cached = None
        if isinstance(cached, dict) and cached.get("analysis_source_key") == key:
            return cached, markdown_path, json_path
    result = analyze_archive_take(archive, segment)
    result["analysis_source_key"] = key
    markdown_path, json_path = write_take_reports(result, prefix)
    return result, markdown_path, json_path


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="WAV, archived WAV, or recording session directory")
    parser.add_argument("--take", type=int, help="take index when using a session directory (default: 1)")
    parser.add_argument("--events", type=Path)
    parser.add_argument("--game", type=Path, help="game timing/judgment JSONL; defaults to the WAV's .game.jsonl")
    parser.add_argument("--output-prefix", type=Path, help="report filename prefix; defaults to the WAV basename")
    parser.add_argument("--json", action="store_true", help="print machine-readable summary")
    args = parser.parse_args()
    if args.source.is_dir():
        archive = RecordingArchive(args.source)
        take = 1 if args.take is None else args.take
    else:
        if args.take is not None:
            parser.error("--take requires a session directory")
        archive, take = RecordingArchive.for_wav(args.source)
    overrides = args.events or args.game or args.output_prefix
    if archive is not None and (archive.schema_version == 2 or args.source.is_dir() or not overrides):
        if overrides:
            parser.error("session reports use their recorded events and the session's analysis directory")
        result, markdown_path, json_path = analyze_take_to_directory(archive, take, analysis_directory(archive))
    else:
        result = analyze_recording(args.source, args.events, args.game)
        prefix = args.output_prefix or args.source.with_suffix("")
        if args.output_prefix is None and archive is not None:
            prefix = analysis_directory(archive) / prefix.name
        markdown_path, json_path = write_take_reports(result, prefix)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    audio = result["audio"]
    print(f"{Path(result['wav_path']).name}: {audio['rate']} Hz, mono, {audio['duration_seconds']:.3f} s")
    print(f"RMS {audio['rms_dbfs']:.1f} dBFS; peak {audio['peak']:.4f}; clipped samples {audio['clipped_samples']}")
    print(f"Finalized {result['finalized']}; recording OK {result['recording_ok']}; gaps {result['audio_discontinuities']}; frame count matches {result['frame_count_matches_events']}")
    print(f"Onsets {result['onset_count']}; stable pitch confirmations {result['confirmed_onsets']}; unconfirmed onsets {result['onsets_without_stable_pitch']}")
    print("Onset intervals (ms): " + ", ".join(f"{value:.1f}" for value in result["onset_intervals_ms"]))
    print(f"Recognition median/p95 (ms): {result['recognition_median_ms']} / {result['recognition_p95_ms']}")
    print("Pitch rejection frames: " + json.dumps(result["pitch_rejections"], ensure_ascii=False))
    print(f"Reports: {markdown_path} / {json_path}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, struct.error, json.JSONDecodeError) as error:
        raise SystemExit(f"Analysis failed: {error}") from error
