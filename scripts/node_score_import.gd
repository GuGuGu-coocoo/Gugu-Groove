extends RefCounted
## Shared on-disk manifest and Node runtime used by Guitar Pro and MusicXML.

const ScoreIssue = preload("res://scripts/score_issue.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const ALPHATAB_IMPORT_SCRIPT := "res://tools/guitar_pro/import_guitar_pro.mjs"
const ALPHATAB_NOTATION_SCRIPT := "res://tools/guitar_pro/score_notation.mjs"
const PREPARE_SCRIPT := "res://tools/guitar_pro/prepare_alphatab.cjs"
# Only output-equivalent importer revisions share the previous cache location.
# Other changes still cause a fresh conversion and backing preparation.
const EQUIVALENT_IMPORT_HASHES := {
	# tools/musicxml/import_musicxml.mjs
	"fb3193c8f6c77b8c632d93f59511239cdff2cf405bc2b7efae5a4a5f8c9ffb31":
		"fbbe02259ce419d8f18d5f118f6746772f87a65ed26ae78a705c530d882d61c6",
	# tools/guitar_pro/import_guitar_pro.mjs
	"76a01c572ae24d3727be393854a995d283fb400c7c84cb03293af96288718e53":
		"ab7a97d5f705b1abad2a089c6ff213d8592199f194db4f01965142065c6cac76",
	# tools/guitar_pro/prepare_alphatab.cjs
	"b4b42fc05c9a376ad596a3c8a6a22f4855de217ffd6fdd14b851d1e4948b33fa":
		"4fac344b978b09bff208caed1cc148be770e979a6bf5f305feaeb323d6db02fb",
}
const NOTE_FIELDS := ["beat", "duration_beats", "midi", "string", "fret"]
const MAX_FILE_BYTES := 16 * 1024 * 1024
const REASONS := {
	"PERCUSSION": "打击乐伴奏音轨。",
	"NO_FINGERING": "此音轨没有吉他弦品信息，作为伴奏保留。",
	"EMPTY": "此音轨没有可练习的弦品音符，完整伴奏仍保留。",
}


static func source_error(path: String) -> Dictionary:
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null: return ScoreIssue.failure("SCORE_OPEN", "文件无法打开。")
	if source.get_length() > MAX_FILE_BYTES: return ScoreIssue.failure("SCORE_SIZE", "文件超过 16 MB，请拆分曲谱。")
	return {}


static func manifest_path(version: String, source_path: String, cache_root: String, dependencies: Array[String]) -> String:
	# Keep the input order used by each importer so existing manifests remain valid.
	var fingerprint := version + source_path + FileAccess.get_sha256(source_path)
	for dependency: String in dependencies:
		var revision := FileAccess.get_sha256(dependency)
		fingerprint += str(EQUIVALENT_IMPORT_HASHES.get(revision, revision))
	return ProjectSettings.globalize_path(cache_root.path_join(fingerprint.sha256_text())).path_join("song.json")


static func read_manifest(path: String, version: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {}
	var source := FileAccess.get_file_as_string(path)
	var value: Variant = JSON.parse_string(source)
	if not value is Dictionary or not bool(value.get("ok", false)): return {}
	if str(value.get("importer_version", "")) != version: return {}
	var backing: Dictionary = value.get("backing", {})
	var tracks: Array = backing.get("tracks", [])
	if tracks.is_empty(): return {}
	for track: Dictionary in tracks:
		var field := "audio_path" if track.get("kind", "") == "audio_file" else "midi_path"
		if not FileAccess.file_exists(str(track.get(field, ""))): return {}
	# The catalog can fingerprint this exact decoded backing before localizing it.
	# Embedded audio may still acquire in-memory timeline fields during attach().
	if not backing.has("external_audio"):
		value["_backing_manifest_sha256"] = source.sha256_text()
	return value


static func attach_source(song: Dictionary, path: String, cached: bool, full_document := false) -> Dictionary:
	song["path"] = path
	song["cache_hit"] = cached
	for track: Dictionary in song.get("tracks", []):
		var reason := str(track.get("reason_code", ""))
		track["reason"] = TranslationServer.translate(str(REASONS.get(reason, "")))
	return ExternalBacking.attach(song, path, full_document)


static func find_node() -> String:
	var configured := OS.get_environment("GUGU_GROOVE_NODE")
	if OS.get_name() == "Windows":
		# GUI launchers can inherit an older PATH. Resolve an existing executable
		# before spawning it, so a missing command does not add an error per song.
		var candidates: Array[String] = []
		if not configured.is_empty(): candidates.append(configured)
		for path_directory: String in OS.get_environment("PATH").split(";", false):
			var path := path_directory.strip_edges().trim_prefix("\"").trim_suffix("\"")
			if not path.is_empty(): candidates.append(path.path_join("node.exe"))
		for variable: String in ["ProgramW6432", "ProgramFiles", "ProgramFiles(x86)"]:
			var install_directory := OS.get_environment(variable)
			if not install_directory.is_empty(): candidates.append(install_directory.path_join("nodejs/node.exe"))
		var local_appdata := OS.get_environment("LOCALAPPDATA")
		if not local_appdata.is_empty():
			candidates.append(local_appdata.path_join("Programs/nodejs/node.exe"))
			candidates.append(local_appdata.path_join("nodejs/node.exe"))
		candidates.append("res://bin/node.exe")
		for candidate: String in candidates:
			var absolute := ProjectSettings.globalize_path(candidate if candidate.is_absolute_path() else "res://".path_join(candidate)).simplify_path()
			if FileAccess.file_exists(absolute): return absolute
		return ""
	if not configured.is_empty() and FileAccess.file_exists(configured): return configured
	var output: Array = []
	if OS.execute("node", PackedStringArray(["--version"]), output, true) == 0: return "node"
	output.clear()
	# GUI-launched apps may lack the user's normal login PATH.
	var shell := OS.get_environment("SHELL")
	if not shell.is_empty() and FileAccess.file_exists(shell):
		if OS.execute(shell, PackedStringArray(["-lc", "command -v node"]), output, true) == 0:
			for line: String in "\n".join(output).split("\n"):
				if FileAccess.file_exists(line.strip_edges()): return line.strip_edges()
	if OS.get_name() == "macOS":
		for installed: String in ["/opt/homebrew/bin/node", "/usr/local/bin/node"]:
			if FileAccess.file_exists(installed): return installed
	return ""


## Loads only the selected track's gameplay notes. The manifest itself never
## carries note arrays, so browsing the library stays cheap.
static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	var result := track.duplicate()
	if result.has("notes"): return result
	var parsed: Variant = _load_track_payload(song, track, "chart_file")
	if not parsed is Array: return result
	if track.has("chords_file"):
		var chords: Variant = _load_track_payload(song, track, "chords_file")
		if not chords is Array: return result
		result["chords"] = chords
	result["notes"] = parsed
	return result


## Notation is separate from gameplay notes and is read only for the visible
## score preview or a track that explicitly needs it.
static func load_track_score(song: Dictionary, track: Dictionary) -> Dictionary:
	var result := track.duplicate()
	if result.has("score_bars"): return result
	var parsed: Variant = _load_track_payload(song, track, "score_file")
	if parsed is Dictionary:
		result["score_bars"] = parsed["score_bars"]
		result["score_marks"] = parsed["score_marks"]
		result["score_bpm"] = parsed.get("score_bpm", track.get("bpm", 60))
	return result


static func _load_track_payload(song: Dictionary, track: Dictionary, field: String) -> Variant:
	var file := _track_file(song, track, field)
	if file.is_empty(): return null
	var payload: Variant = _read_track_payload(file, track, field)
	if payload != null: return payload
	_repair_track_payloads(song, track)
	return _read_track_payload(file, track, field)


static func _read_track_payload(file: String, track: Dictionary, field: String) -> Variant:
	if not FileAccess.file_exists(file): return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file)) != OK: return null
	var data: Variant = json.data
	if field == "source_file":
		if not data is Array or data.size() != int(track.get("source_note_count", -1)): return null
	elif field == "chords_file":
		if not data is Array or data.size() != int(track.get("chord_count", -1)): return null
	elif field == "chart_file":
		if not data is Array or data.size() != int(track.get("note_count", data.size())):
			return null
		for note: Variant in data:
			if not note is Dictionary or not note.has_all(NOTE_FIELDS): return null
	else:
		if not data is Dictionary or not data.get("score_bars") is Array or not data.get("score_marks") is Array:
			return null
		if track.get("playable", false) and data.score_bars.is_empty(): return null
		for bar: Variant in data.score_bars:
			if not bar is Dictionary or not bar.get("events") is Array: return null
	return data


## Only failed reads on the chosen track get here. Rebuild in isolation so an
## ongoing accompaniment prepare still sees the same manifest and MIDI files.
static func _repair_track_payloads(song: Dictionary, track: Dictionary) -> void:
	var directory := str(song.get("cache_directory", "")).replace("\\", "/").simplify_path()
	var source := str(song.get("path", ""))
	if directory.is_empty() or source.is_empty() or not source_error(source).is_empty(): return
	source = ProjectSettings.globalize_path(source)
	var cache_root := directory.get_base_dir()
	var manifest := directory.path_join("song.json")
	var importer: Script = GuitarChartLibrary.MusicXML if song.get("format") == "musicxml" else GuitarChartLibrary.GuitarPro
	if importer._manifest_path(source, cache_root).replace("\\", "/").simplify_path() != manifest: return
	var staging := directory.path_join(".repair-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(staging) != OK: return
	var rebuilt: Dictionary = importer._import_file(source, staging.path_join("song.json"))
	# A source replaced during conversion belongs in its new cache directory.
	if rebuilt.get("ok", false) and importer._manifest_path(source, cache_root).replace("\\", "/").simplify_path() == manifest:
		for replacement: Dictionary in rebuilt["tracks"]:
			if replacement.get("id") != track.get("id"): continue
			for field: String in ["chart_file", "score_file", "source_file", "chords_file"]:
				var name := str(track.get(field, ""))
				if not name.is_valid_filename() or replacement.get(field) != name: continue
				var target := directory.path_join(name)
				var repair := staging.path_join(name)
				if _read_track_payload(target, track, field) == null and _read_track_payload(repair, track, field) != null:
					DirAccess.rename_absolute(repair, target)
			break
	for filename: String in DirAccess.get_files_at(staging):
		DirAccess.remove_absolute(staging.path_join(filename))
	DirAccess.remove_absolute(staging)


static func _track_file(song: Dictionary, track: Dictionary, field: String) -> String:
	var file := str(track.get(field, ""))
	if file.is_empty(): return ""
	if file.is_absolute_path(): return file
	var root := str(song.get("cache_directory", ""))
	if root.is_empty():
		var manifest := str(song.get("backing", {}).get("import_manifest", ""))
		root = manifest.get_base_dir()
	return root.path_join(file) if not root.is_empty() else ""
