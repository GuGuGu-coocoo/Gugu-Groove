#!/usr/bin/env python3
"""Combine one song attempt's saved take analyses without modifying its audio.

Usage: python3 tools/summarize_recording_session.py recordings/TIME_SONG
The report describes available evidence. Missing/failed analyses are explicit;
they are never silently interpreted as a clean performance.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
import math
from pathlib import Path
import struct
from urllib.parse import quote

from analyze_calibration_recording import (analysis_directory, analyze_take_to_directory,
                                           atomic_write, take_report_prefix)
from recording_archive import RecordingArchive


HIT_GRADES = {"PERFECT", "GOOD", "EARLY", "LATE", "GREAT"}


def read_object(path: Path, issues: list[dict], description: str) -> dict | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(value, dict):
            raise ValueError("JSON root is not an object")
        return value
    except (OSError, UnicodeError, ValueError) as error:
        issues.append({"file": path.name, "kind": description, "error": str(error)})
        return None


def member(folder: Path, name, issues: list[dict]) -> Path | None:
    """A manifest owns filenames inside its session, not arbitrary paths."""
    if not isinstance(name, str) or not name or Path(name).name != name or name in {".", ".."}:
        issues.append({"file": str(name), "kind": "invalid_filename", "error": "不是会话内的文件名"})
        return None
    return folder / name


def number(value) -> float | None:
    if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
        return float(value)
    return None


def attribution(note: dict) -> tuple[str, str]:
    value = note.get("attribution", "inconclusive")
    if isinstance(value, dict):
        code = str(value.get("code", value.get("category", value.get("reason", "inconclusive"))))
        label = str(value.get("evidence", value.get("description", value.get("label", code))))
    else:
        code = str(value or "inconclusive")
        label = code
    return code, str(note.get("attribution_evidence", label))


def outcome(note: dict) -> str:
    grades = note.get("grades", [])
    grades = grades if isinstance(grades, list) else []
    if note.get("reason") == "hit" or any(grade in HIT_GRADES for grade in grades if isinstance(grade, str)):
        return "hit"
    if note.get("reason") == "chord_voice_omitted":
        return "omitted"
    if note.get("reason") == "not_reached" or attribution(note)[0] == "not_reached":
        return "not_reached"
    return "miss"


def effective_grade(note: dict) -> str:
    grades = note.get("grades", [])
    grades = [grade for grade in grades if isinstance(grade, str)] if isinstance(grades, list) else []
    hits = [grade for grade in grades if grade in HIT_GRADES]
    return hits[-1] if hits else grades[-1] if grades else "HIT" if outcome(note) == "hit" else "UNREPORTED"


def identity(note: dict) -> tuple:
    note_id = number(note.get("id"))
    if note_id is not None and note_id >= 0:
        return ("id", int(note_id))
    return ("position", str(note.get("beat")), str(note.get("expected_midi")),
            str(note.get("string")), str(note.get("fret")))


def priority(note: dict, take_order: int, row_order: int) -> tuple:
    state = outcome(note)
    # A paused segment may contain a future target that is judged on resume.
    # Preserve any actual hit; otherwise prefer the final actual judgment.
    actual = state == "omitted" or isinstance(note.get("grades"), list) and bool(note["grades"])
    rank = 3 if state == "hit" else 2 if actual else 1 if state == "miss" else 0
    return rank, take_order, row_order


def summarize(folder: Path, archive: RecordingArchive | None = None,
              report_directory: Path | None = None, take_failures: dict | None = None) -> dict:
    folder = folder.resolve()
    issues: list[dict] = []
    manifest = archive.manifest if archive else read_object(folder / "session.json", issues, "manifest_unavailable") or {}
    if archive is None and manifest.get("schema_version") == 2:
        archive = RecordingArchive(folder)
    version_two = archive is not None and archive.schema_version == 2
    report_directory = report_directory or (folder / "analysis" if version_two else folder)
    chart_path = member(folder, manifest.get("chart_file", "chart.json"), issues)
    chart = {}
    if archive is not None and chart_path is not None:
        try:
            chart = archive.chart()
        except (OSError, ValueError, UnicodeError) as error:
            issues.append({"file": chart_path.name, "kind": "chart_unavailable", "error": str(error)})
    elif chart_path is not None:
        chart = read_object(chart_path, issues, "chart_unavailable") or {}
    if version_two and archive.archive_state != "ready":
        errors = manifest.get("archive_errors", [])
        error = "，".join(map(str, errors)) if isinstance(errors, list) and errors else "归档仍在保存或录音资料不完整"
        issues.append({"file": "session.json", "kind": "archive_" + archive.archive_state, "error": error})
    chart_notes = chart.get("notes", [])
    chart_notes = chart_notes if isinstance(chart_notes, list) else []
    chart_by_id = {index: note for index, note in enumerate(chart_notes) if isinstance(note, dict)}
    segments = manifest.get("segments", [])
    if not isinstance(segments, list):
        issues.append({"file": "session.json", "kind": "invalid_segments", "error": "segments不是数组"})
        segments = []
    take_rows = []
    extra_wrong_events = []
    candidates: dict[tuple, list[tuple]] = {}
    for take_order, segment in enumerate(segments):
        if not isinstance(segment, dict):
            issues.append({"file": "session.json", "kind": "invalid_segment", "error": f"第{take_order + 1}段不是对象"})
            continue
        wav = member(folder, segment.get("wav_file"), issues)
        row = {"index": segment.get("index", take_order + 1), "wav_file": segment.get("wav_file"),
               "status": segment.get("status", "unknown"), "audio": {}, "analysis_status": "pending",
               "metadata": segment.get("metadata", {}), "extra_wrong_count": None}
        take_rows.append(row)
        if wav is None:
            row["analysis_status"] = "invalid"
            continue
        prefix = take_report_prefix(report_directory, wav.name)
        analysis_path = Path(str(prefix) + ".analysis.json")
        markdown_path = Path(str(prefix) + ".analysis.md")
        csv_path = Path(str(prefix) + ".notes.csv")
        row.update({"analysis_json": analysis_path.name, "analysis_markdown": markdown_path.name,
                    "notes_csv": csv_path.name})
        row["available_files"] = [path.name for path in (wav, analysis_path, markdown_path, csv_path) if path.is_file()]
        if segment.get("status") == "failed" or segment.get("ok") is False:
            row["analysis_status"] = "recording_failed"
            issues.append({"file": wav.name, "kind": "recording_failed", "error": str(segment.get("error", segment.get("reason", "保存失败")))})
            continue
        if take_failures and wav.name in take_failures:
            row["analysis_status"] = "recording_incomplete"
            row["available_files"] = [wav.name] if wav.is_file() else []
            issues.append({"file": wav.name, "kind": "recording_incomplete", "error": take_failures[wav.name]})
            continue
        if not analysis_path.exists():
            row["analysis_status"] = "pending" if segment.get("status") in {"requested", "recording"} else "missing"
            issues.append({"file": analysis_path.name, "kind": "analysis_" + row["analysis_status"], "error": "尚无可读取的逐段分析"})
            continue
        analysis = read_object(analysis_path, issues, "analysis_invalid")
        if analysis is None:
            row["analysis_status"] = "invalid"
            continue
        row["audio"] = analysis.get("audio", {})
        row["finalized"] = analysis.get("finalized")
        row["recording_ok"] = analysis.get("recording_ok")
        game = analysis.get("game")
        if isinstance(game, dict):
            row["scoring"] = game.get("scoring")
            row["summary"] = game.get("summary", {})
        if analysis.get("recording_incomplete") or analysis.get("recording_ok") is False or analysis.get("finalized") is False:
            row["analysis_status"] = "recording_incomplete"
            issues.append({"file": analysis_path.name, "kind": "recording_incomplete",
                           "error": analysis.get("recording_incomplete") or "录音未成功结束，不将其音符当作可靠统计"})
            continue
        notes = game.get("notes") if isinstance(game, dict) else None
        if not isinstance(notes, list):
            row["analysis_status"] = "no_note_results"
            issues.append({"file": analysis_path.name, "kind": "no_note_results", "error": "分析缺少逐音结果，不能统计漏弹"})
            continue
        row["analysis_status"] = "analyzed"
        extra_events = game.get("extra_wrong_events")
        if isinstance(extra_events, list):
            recorded_extras = [event for event in extra_events if isinstance(event, dict)
                               and event.get("extra") is True and event.get("grade") == "WRONG"]
            if len(recorded_extras) == len(extra_events):
                row["extra_wrong_count"] = len(recorded_extras)
            else:
                issues.append({"file": analysis_path.name, "kind": "invalid_extra_wrong_events",
                               "error": "额外错音列表含无效事件，完整次数未知"})
            extra_wrong_events.extend({**event, "take_index": row["index"], "wav_file": wav.name,
                                       "analysis_json": analysis_path.name} for event in recorded_extras)
        if isinstance(analysis.get("metadata"), dict):
            row["metadata"] = {**(row["metadata"] if isinstance(row["metadata"], dict) else {}), **analysis["metadata"]}
        row["note_rows"] = len(notes)
        for row_order, note in enumerate(notes):
            if not isinstance(note, dict):
                issues.append({"file": analysis_path.name, "kind": "invalid_note", "error": f"第{row_order + 1}个逐音结果不是对象"})
                continue
            if note.get("extra") is True:
                continue
            key = identity(note)
            stored = dict(note)
            chart_note = chart_by_id.get(int(key[1]), {}) if key[0] == "id" else {}
            for field in ("beat", "string", "fret", "duration_beats"):
                if stored.get(field) is None and field in chart_note:
                    stored[field] = chart_note[field]
            if stored.get("expected_midi") is None:
                stored["expected_midi"] = chart_note.get("midi")
            stored["take_index"] = row["index"]
            stored["wav_file"] = wav.name
            stored["analysis_json"] = analysis_path.name
            stored["analysis_markdown"] = markdown_path.name
            candidates.setdefault(key, []).append((priority(stored, take_order, row_order), stored))
    notes = []
    duplicate_rows = 0
    for versions in candidates.values():
        selected = dict(max(versions, key=lambda value: value[0])[1])
        selected["source_takes"] = list(dict.fromkeys(value[1]["take_index"] for value in versions))
        selected["outcome"] = outcome(selected)
        code, label = attribution(selected)
        selected["attribution"] = code
        selected["attribution_evidence"] = label
        notes.append(selected)
        duplicate_rows += len(versions) - 1
    notes.sort(key=lambda note: (number(note.get("beat")) or 0, number(note.get("id")) or 0))
    evaluated = [note for note in notes if note["outcome"] != "not_reached"]
    by_outcome = Counter(note["outcome"] for note in notes)
    by_attribution = Counter(note["attribution"] for note in notes)
    by_grade = Counter(effective_grade(note) for note in evaluated if note["outcome"] != "omitted")
    complete = bool(manifest) and manifest.get("status") != "recording" and bool(take_rows) and not issues
    extra_wrong_complete = complete and all(row["extra_wrong_count"] is not None for row in take_rows)
    metadata = manifest.get("metadata", {})
    metadata = metadata if isinstance(metadata, dict) else {}
    session = {key: manifest.get(key) for key in ("song_title", "started_at_local", "timezone_offset_minutes",
               "timezone_name", "status", "reason", "ended_at_local", "metadata")}
    session.update(scoring=metadata.get("scoring"), summary=metadata.get("summary", {}))
    return {"schema_version": 1, "session_folder": str(folder),
            "recording_schema_version": manifest.get("schema_version", 1),
            "archive_state": archive.archive_state if version_two else None,
            "session": session,
            "files": {"manifest": "session.json", "chart": chart_path.name if chart_path else None},
            "chart": {"note_count": len(chart_notes), "bpm": chart.get("bpm"), "length_beats": chart.get("length_beats")},
            "coverage": {"complete": complete, "segments_expected": len(segments),
                         "segments_analyzed": sum(row["analysis_status"] == "analyzed" for row in take_rows),
                         "unique_targets_observed": len(notes), "duplicate_rows_merged": duplicate_rows,
                         "extra_wrong_complete": extra_wrong_complete},
            "counts": {"notes_evaluated": len(evaluated), "hits": by_outcome["hit"] if evaluated else None,
                       "misses": by_outcome["miss"] if evaluated else None, "not_reached": by_outcome["not_reached"],
                       "chord_voices_omitted": by_outcome["omitted"],
                       "extra_wrong": len(extra_wrong_events) if extra_wrong_complete else None,
                       "extra_wrong_observed": len(extra_wrong_events),
                       "by_attribution": dict(by_attribution), "by_grade": dict(by_grade)},
            "segments": take_rows, "notes": notes, "extra_wrong_events": extra_wrong_events, "issues": issues,
            "interpretation": "归因是录音、离线复查和实时事件的对照证据，不是演奏真值。安静输入不能区分未弹、硬件静音或路由问题。保留全部原始文件供试听。"}


def text(value) -> str:
    return str(value if value is not None else "—").replace("|", "\\|").replace("\n", " ").replace("`", "'")


def link(label: str, filename: str) -> str:
    return f"[{text(label)}]({quote(filename, safe='/')})"


def note_name(value) -> str:
    midi = number(value)
    if midi is None or midi < 0:
        return "—"
    midi = int(midi)
    return ("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")[midi % 12] + str(midi // 12 - 1)


def note_table(notes: list[dict], source_prefix: str = "") -> list[str]:
    lines = ["| 音符 | 段 | 拍点 | 弦 / 品 | 目标音 | WAV秒 | 实时证据 | 独立音频复查 |",
             "| ---: | --- | ---: | --- | --- | ---: | --- | --- |"]
    for note in notes:
        offline = note.get("offline", {})
        offline = offline if isinstance(offline, dict) else {}
        onset = offline.get("onset") or {}
        pitch = onset.get("pitch", {}) if isinstance(onset, dict) else {}
        pitch = pitch if isinstance(pitch, dict) else {}
        second = number(offline.get("audio_seconds", note.get("audio_seconds")))
        second_text = "—" if second is None else f"{second:.3f}"
        string_index = number(note.get("string"))
        fingering = f"{6 - int(string_index)}弦 / {text(note.get('fret'))}品" if string_index is not None else "—"
        heard = f"；离线音高 {note_name(pitch.get('midi'))}" if pitch.get("clear") else ""
        delta = number(offline.get("onset_delta_ms"))
        timing = "" if delta is None else f"；起音 {delta:+.1f} ms"
        observation = text(note.get("attribution_evidence", note.get("attribution"))) + heard + timing
        note_id = number(note.get("id"))
        realtime = text(note.get("evidence", note.get("reason"))) + "（" + text(note.get("reason")) + "）"
        lines.append(f"| {int(note_id) + 1 if note_id is not None else '—'} | {link(str(note['take_index']), source_prefix + note['wav_file'])} | {text(note.get('beat'))} | {fingering} | {note_name(note.get('expected_midi'))} | {second_text} | {realtime} | {observation} |")
    return lines


def markdown_report(result: dict, nested: bool = False) -> str:
    session = result["session"]
    metadata = session.get("metadata") or {}
    metadata = metadata if isinstance(metadata, dict) else {}
    inputs = metadata.get("input", metadata.get("input_config", metadata.get("device", {})))
    inputs = inputs if isinstance(inputs, dict) else {"value": inputs}
    device = inputs.get("device", {})
    device = device if isinstance(device, dict) else {"name": device}
    device_text = device.get("name", inputs.get("name", device.get("uid", inputs.get("uid", "—"))))
    counts = result["counts"]
    coverage = result["coverage"]
    source_prefix = "../" if nested else ""
    chart = result["files"]["chart"]
    lines = ["# 演奏会话分析", "", f"曲目：**{text(session.get('song_title'))}**。",
             f"开始时间：{text(session.get('started_at_local'))}；时区偏移 {text(session.get('timezone_offset_minutes'))} 分钟；状态 {text(session.get('status'))}。",
             f"输入：{text(device_text)}；通道 {text(inputs.get('channel'))}（从0起）；请求采样率 {text(inputs.get('sample_rate_requested'))} Hz；缓冲 {text(inputs.get('buffer_requested'))} 采样点。",
             f"起始 BPM：{text(metadata.get('bpm', result['chart'].get('bpm')))}；谱面共 {result['chart']['note_count']} 音。",
             f"{link('会话元数据', source_prefix + 'session.json')} · {link('冻结曲谱', source_prefix + chart) if chart else '冻结曲谱不可用'}。", ""]
    summary = metadata.get("summary", {})
    if isinstance(summary, dict) and summary:
        lines += [f"游戏结果：{text(summary.get('score'))} / {text(summary.get('score_max'))} 分，最高连击 {text(summary.get('best_combo'))}。", ""]
    scoring = summary.get("scoring") if isinstance(summary, dict) else None
    scoring = scoring if isinstance(scoring, dict) else session.get("scoring")
    if isinstance(scoring, dict):
        lines += [f"计分版本：`{text(scoring.get('version'))}`；综合评分 {text(scoring.get('performance_percent'))}%。", ""]
    if metadata.get("simulation"):
        lines += ["来源：合成测试信号，非真实演奏。", ""]
    lines += ["## 分析覆盖", "", f"已分析 {coverage['segments_analyzed']} / {coverage['segments_expected']} 段；"
              + ("全部已保存录音段都有可读报告。" if coverage["complete"] else "分析尚不完整，以下只统计已有证据，不能当作整首最终结果。")]
    if counts["notes_evaluated"]:
        lines.append(f"已评价 {counts['notes_evaluated']} 个唯一音符：命中 {counts['hits']}、未命中 {counts['misses']}；和弦容错省略 {counts.get('chord_voices_omitted', 0)}；另有 {counts['not_reached']} 个目标尚未到达。")
    else:
        lines.append(f"目前没有可评价音符，命中与未命中数量未知；尚未到达的目标 {counts['not_reached']} 个。")
    lines.append(f"已记录额外错音 {counts['extra_wrong_observed']} 次；"
                 + ("各段额外错音记录完整。" if coverage["extra_wrong_complete"] else "部分旧分析未记录此项或分析未完成，完整次数未知。"))
    if coverage["duplicate_rows_merged"]:
        lines.append(f"已合并暂停前后重复目标 {coverage['duplicate_rows_merged']} 行；优先保留命中，否则取最后实际判定，不把尚未到达算成漏弹。")
    if result["issues"]:
        lines += ["", "待处理或失败："]
        lines += [f"- `{text(issue['file'])}`：{text(issue['kind'])}，{text(issue['error'])}。" for issue in result["issues"]]
    lines += ["", "## 各段素材", "", "| 段 | BPM | 录音状态 | 分析状态 | 实际采样率 / 时长 | 文件 |", "| ---: | ---: | --- | --- | --- | --- |"]
    for take in result["segments"]:
        audio = take.get("audio", {})
        audio = audio if isinstance(audio, dict) else {}
        duration = number(audio.get("duration_seconds"))
        details = f"{text(audio.get('rate', audio.get('sample_rate')))} Hz / {duration:.3f} s" if duration is not None else "—"
        available = take.get("available_files", [])
        files = [link("音频", source_prefix + take["wav_file"])] if take.get("wav_file") in available else ["音频缺失或尚未保存"]
        for key, label in (("analysis_markdown", "逐段报告"), ("analysis_json", "JSON"), ("notes_csv", "逐音CSV")):
            if take.get(key) in available:
                files.append(link(label, take[key]))
        take_metadata = take.get("metadata", {})
        take_bpm = take_metadata.get("bpm") if isinstance(take_metadata, dict) else None
        lines.append(f"| {text(take['index'])} | {text(take_bpm)} | {text(take['status'])} | {text(take['analysis_status'])} | {details} | {' · '.join(files)} |")
    labels = {note["attribution"]: note["attribution_evidence"] for note in result["notes"]}
    lines += ["", "## 归因证据计数", "", "| 证据类别 | 唯一音符数 |", "| --- | ---: |"]
    for category, count in counts["by_attribution"].items():
        lines.append(f"| {text(labels.get(category, category))} | {count} |")
    if not counts["by_attribution"]:
        lines.append("| 暂无可读取的逐音证据 | — |")
    misses = [note for note in result["notes"] if note["outcome"] == "miss"]
    lines += ["", "## 未命中音符复查", "", "WAV秒数是对应录音段内的位置；弦号以吉他1–6弦显示。", ""]
    lines += note_table(misses, source_prefix) if misses else ["已有报告内没有未命中音符。" if counts["notes_evaluated"] else "尚无足够报告评价未命中情况。"]
    disagreements = [note for note in result["notes"] if note["outcome"] == "hit" and note["attribution"] == "offline_live_disagree"]
    if disagreements:
        lines += ["", "## 命中但需试听复核", ""] + note_table(disagreements, source_prefix)
    if result["extra_wrong_events"]:
        lines += ["", "## 额外错音事件", "", "以下为游戏记录的空拍错音，不计入谱面目标命中或漏弹数量。", "",
                  "| 段 | 输入音 | 起音ID | 游戏输入时刻（µs） |", "| --- | --- | ---: | ---: |"]
        for event in result["extra_wrong_events"]:
            lines.append(f"| {link(str(event['take_index']), source_prefix + event['wav_file'])} | {note_name(event.get('actual_midi', event.get('midi')))} | {text(event.get('onset_id'))} | {text(event.get('input_usec'))} |")
    lines += ["", result["interpretation"], "", "原始 WAV、实时事件与逐段分析均保留；本工具不自动删除或改写素材。", ""]
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--analysis-dir", type=Path, help="regenerate reports in <session>/analysis, leaving existing v1 reports intact")
    parser.add_argument("--json", action="store_true", help="also print the combined JSON")
    args = parser.parse_args()
    if not args.folder.is_dir():
        parser.error("session folder does not exist")
    folder = args.folder.resolve()
    manifest = read_object(folder / "session.json", [], "manifest_unavailable") or {}
    nested = args.analysis_dir is not None or manifest.get("schema_version") == 2
    if nested:
        archive = RecordingArchive(folder)
        if args.analysis_dir is not None and args.analysis_dir.resolve() != folder / "analysis":
            parser.error("--analysis-dir must be the session's analysis directory")
        if archive.archive_state == "pending" or manifest.get("status") == "recording":
            raise ValueError("Recording is still being saved; try again after archival")
        output = analysis_directory(archive)
        failures = {}
        for segment in archive.segments:
            if segment.get("status") == "failed" or segment.get("ok") is False:
                continue
            try:
                analyze_take_to_directory(archive, segment, output)
            except (OSError, ValueError, KeyError, struct.error) as error:
                failures[str(segment.get("wav_file", ""))] = str(error)
        result = summarize(folder, archive, output, failures)
    else:
        output = folder
        result = summarize(folder)
    markdown = output / "report.md"
    atomic_write(markdown, markdown_report(result, nested))
    atomic_write(output / "report.json", json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(result, ensure_ascii=False, indent=2) if args.json else str(markdown))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        raise SystemExit(f"Analysis failed: {error}") from error
