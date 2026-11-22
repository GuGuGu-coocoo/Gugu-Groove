class_name GuitarRecordingSession
extends RefCounted
## One song attempt owns one directory; pauses create further takes inside it.

var folder := ""
var manifest: Dictionary = {}
var error := ""
# Optional deterministic local timestamp for file-storage tests.
var started_datetime_override := ""


# Read historical files on a low-priority worker. Only Main may finalize a
# manifest or launch analysis. A clean folder returns no data to the game.
static func inspect_reports(path: String) -> Dictionary:
	var manifest_path := path.path_join("session.json")
	if not FileAccess.file_exists(manifest_path): return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not data is Dictionary or not data.get("segments", []) is Array: return {}
	var report_path := path.path_join("report.md")
	var summary_needed := not FileAccess.file_exists(report_path) or FileAccess.get_modified_time(manifest_path) > FileAccess.get_modified_time(report_path)
	if not summary_needed:
		var json_path := path.path_join("report.json")
		var report: Variant = JSON.parse_string(FileAccess.get_file_as_string(json_path)) if FileAccess.file_exists(json_path) else null
		var old: Variant = report.get("session") if report is Dictionary else null
		summary_needed = not old is Dictionary or old.get("status") != data.get("status") or old.get("reason") != data.get("reason")
	var finalizations: Array[Dictionary] = []
	var analyses: Array[String] = []
	for segment in data.get("segments", []):
		if not segment is Dictionary: continue
		var name := str(segment.get("wav_file", ""))
		if name != name.get_file() or not name.ends_with(".wav"): continue
		var wav := path.path_join(name)
		if not FileAccess.file_exists(wav): continue
		var events := FileAccess.open(wav.get_basename() + ".events.jsonl", FileAccess.READ)
		if events == null: continue
		var offset := maxi(0, events.get_length() - 65536)
		events.seek(offset)
		var tail := events.get_buffer(events.get_length() - offset)
		if offset > 0: tail = tail.slice(tail.find(10) + 1)
		# The last line is written by the native recorder and ends with a newline.
		var lines := tail.get_string_from_utf8().strip_edges().rsplit("\n", true, 1)
		if lines.is_empty(): continue
		var recording_end: Variant = JSON.parse_string(lines[-1])
		if not recording_end is Dictionary or recording_end.get("type") != "recording_end" or not recording_end.get("finalized", false): continue
		var expected := "saved" if recording_end.get("ok", false) else "failed"
		if segment.get("status") != expected or segment.get("frames") != recording_end.get("frames"):
			finalizations.append({"path": wav, "status": recording_end})
		if recording_end.get("ok", false) and not FileAccess.file_exists(wav.get_basename() + ".analysis.md"):
			analyses.append(wav)
	if not summary_needed and finalizations.is_empty() and analyses.is_empty(): return {}
	return {"manifest": data, "finalizations": finalizations, "analyses": analyses}


func begin(root_absolute: String, title: String, metadata: Dictionary = {}, defer_chart := false) -> bool:
	error = ""
	folder = ""
	manifest = {}
	if not root_absolute.is_absolute_path():
		error = "Recording root must be an absolute path."
		return false
	var result := DirAccess.make_dir_recursive_absolute(root_absolute)
	if result != OK:
		error = "Could not create recording root: %s" % error_string(result)
		return false
	var started := _local_datetime()
	var base := started.replace("T", "_").replace(":", "-") + "_" \
		+ _safe_filename_part(title, "未命名曲目", 120) + "_" \
		+ _safe_filename_part(_input_device_label(metadata), "unknown-device", 80)
	var suffix := 1
	while true:
		var name := base if suffix == 1 else base + "_%02d" % suffix
		var candidate := root_absolute.path_join(name)
		result = DirAccess.make_dir_absolute(candidate)
		if result == OK:
			folder = candidate
			break
		if result != ERR_ALREADY_EXISTS:
			error = "Could not create recording session: %s" % error_string(result)
			return false
		suffix += 1
	var details := metadata.duplicate()
	var chart: Variant = details.get("chart", {})
	details.erase("chart")
	details = details.duplicate(true)
	var zone := Time.get_time_zone_from_system()
	manifest = {"schema_version": 1, "song_title": title, "started_at_local": started,
		"started_at_unix": Time.get_unix_time_from_system(), "timezone_offset_minutes": zone.get("bias", 0),
		"timezone_name": zone.get("name", ""), "status": "recording", "metadata": details,
		"chart_file": "chart.json", "segments": []}
	if not defer_chart:
		error = write_chart_snapshot(folder, chart)
		if not error.is_empty(): return false
	return _save()


func next_take(metadata: Dictionary = {}) -> String:
	error = ""
	if folder.is_empty() or manifest.get("status", "") != "recording":
		error = "No open recording session."
		return ""
	var segments: Array = manifest["segments"]
	var index := 1 if segments.is_empty() else int(segments[-1]["index"]) + 1
	var prefix := "take-%03d" % index
	while _take_exists(prefix):
		index += 1
		prefix = "take-%03d" % index
	var take := {"index": index, "wav_file": prefix + ".wav", "game_file": prefix + ".game.jsonl",
		"events_file": prefix + ".events.jsonl", "started_at_local": _local_datetime(),
		"status": "requested", "metadata": metadata.duplicate(true)}
	segments.append(take)
	if not _save():
		segments.pop_back()
		return ""
	return folder.path_join(str(take["wav_file"]))


func finish_take(path: String, status: Dictionary) -> void:
	error = ""
	if folder.is_empty() or path.get_base_dir() != folder:
		error = "Recording take is outside this session."
		return
	for take: Dictionary in manifest.get("segments", []):
		if take["wav_file"] != path.get_file(): continue
		for key in ["active", "finalized", "ok", "sample_rate", "channels", "frames", "duration_seconds", "reason", "error"]:
			if status.has(key): take[key] = status[key]
		if not bool(status.get("ok", true)):
			take["status"] = "failed"
		elif bool(status.get("active", false)):
			take["status"] = "recording"
		elif bool(status.get("finalized", false)):
			take["status"] = "saved" if bool(status.get("ok", false)) else "failed"
		if bool(status.get("finalized", false)) and not take.has("ended_at_local"): take["ended_at_local"] = _local_datetime()
		_save()
		return
	error = "Recording take is not registered in this session."


func end(reason: String, summary: Dictionary = {}) -> void:
	error = ""
	if folder.is_empty(): return
	manifest["status"] = "complete" if reason == "complete" else "stopped"
	manifest["reason"] = reason
	manifest["ended_at_local"] = _local_datetime()
	if not summary.is_empty(): manifest["metadata"]["summary"] = summary.duplicate(true)
	_save()


func _take_exists(prefix: String) -> bool:
	for suffix in [".wav", ".game.jsonl", ".events.jsonl"]:
		if FileAccess.file_exists(folder.path_join(prefix + suffix)): return true
	return false


func _local_datetime() -> String:
	return Time.get_datetime_string_from_system() if started_datetime_override.is_empty() else started_datetime_override


func _input_device_label(metadata: Dictionary) -> String:
	var input: Variant = metadata.get("input", {})
	if not input is Dictionary: return "unknown-device"
	var device: Variant = input.get("device", {})
	if device is String and not device.strip_edges().is_empty(): return device
	if not device is Dictionary: device = {}
	for candidate in [device.get("name", ""), input.get("name", ""), device.get("uid", ""), input.get("uid", "")]:
		if candidate is String and not candidate.strip_edges().is_empty(): return candidate
	return "unknown-device"


func _safe_filename_part(value: String, fallback: String, max_bytes: int) -> String:
	var safe := ""
	for index in range(value.length()):
		var character := value.substr(index, 1)
		safe += "_" if value.unicode_at(index) < 32 or "/\\:*?\"<>|".contains(character) else character
	safe = safe.strip_edges()
	while safe.begins_with("."): safe = safe.substr(1)
	while safe.ends_with(".") or safe.ends_with(" "): safe = safe.left(safe.length() - 1)
	# Both parts together leave room for the date and collision suffix below 255 bytes.
	while safe.to_utf8_buffer().size() > max_bytes: safe = safe.left(safe.length() - 1)
	while safe.ends_with(".") or safe.ends_with(" "): safe = safe.left(safe.length() - 1)
	return fallback if safe.is_empty() else safe


func _save() -> bool:
	error = _write_json(folder.path_join("session.json"), manifest, "\t")
	return error.is_empty()


static func write_chart_snapshot(directory: String, chart: Variant) -> String:
	return _write_json(directory.path_join("chart.json"), chart, "")


static func _write_json(path: String, value: Variant, indent: String) -> String:
	# Analysis can read this manifest while a take is finalized; replace a complete
	# file so it never observes a partially written JSON document.
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return "Could not write %s: %s" % [path.get_file(), error_string(FileAccess.get_open_error())]
	file.store_string(JSON.stringify(value, indent, not indent.is_empty()) + "\n")
	file.flush()
	var result := file.get_error()
	file.close()
	if result == OK: result = DirAccess.rename_absolute(temporary, path)
	if result != OK:
		return "Could not save %s: %s" % [path.get_file(), error_string(result)]
	return ""
