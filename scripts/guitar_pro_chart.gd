class_name GuitarProChart
extends RefCounted
## Import changed Guitar Pro files once. Runtime recognition never invokes Node.

const ScoreIssue = preload("res://scripts/score_issue.gd")
const ImportRuntime = preload("res://scripts/node_score_import.gd")
const EXTENSIONS := ["gp3", "gp4", "gp5", "gpx", "gp"]
const IMPORT_VERSION := "gp-1.8.4-v16"
const REASONS := ImportRuntime.REASONS
const NOTE_FIELDS := ["beat", "duration_beats", "midi", "string", "fret"]


static func load_file(path: String, cache_root: String = "user://guitar_pro_cache") -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS:
		return ScoreIssue.failure("GP_EXTENSION", "不支持此 Guitar Pro 文件扩展名。")
	var source_error := ImportRuntime.source_error(path)
	if not source_error.is_empty(): return source_error
	var absolute_path := ProjectSettings.globalize_path(path)
	var manifest_path := _manifest_path(absolute_path, cache_root)
	var cached := ImportRuntime.read_manifest(manifest_path, IMPORT_VERSION)
	if not cached.is_empty(): return ImportRuntime.attach_source(cached, path, true)
	var imported := _import_file(absolute_path, manifest_path)
	return ImportRuntime.attach_source(imported, path, false) if imported.get("ok", false) else imported


static func _manifest_path(absolute_path: String, cache_root: String) -> String:
	var importer_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var notation_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_NOTATION_SCRIPT)
	var prepare_path := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	return ImportRuntime.manifest_path(IMPORT_VERSION, absolute_path, cache_root,
		[importer_path, notation_path, prepare_path])


static func _import_file(absolute_path: String, manifest_path: String) -> Dictionary:
	var dependency_path := GuguGrooveIdentity.file_path("res://tools/guitar_pro/node_modules/@coderline/alphatab/package.json")
	if not FileAccess.file_exists(dependency_path):
		return ScoreIssue.failure("GP_DEPENDENCY", "尚未安装 Guitar Pro 导入组件，请按项目说明安装本地依赖。")
	var node := ImportRuntime.find_node()
	if node.is_empty(): return ScoreIssue.failure("GP_NODE_MISSING", "未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var importer_path := GuguGrooveIdentity.file_path(ImportRuntime.ALPHATAB_IMPORT_SCRIPT)
	var prepare_path := GuguGrooveIdentity.file_path(ImportRuntime.PREPARE_SCRIPT)
	var output: Array = []
	var exit_code := OS.execute(node, PackedStringArray(["--require", prepare_path, importer_path, absolute_path,
		manifest_path.get_base_dir()]), output, true)
	if exit_code != 0:
		push_warning("Guitar Pro importer: " + "\n".join(output))
		return ScoreIssue.failure("GP_PARSE", "Guitar Pro 曲谱无法解析，文件可能损坏或版本不受支持。")
	var imported := ImportRuntime.read_manifest(manifest_path, IMPORT_VERSION)
	if imported.is_empty(): return ScoreIssue.failure("GP_EMPTY", "Guitar Pro 导入未生成有效曲谱。")
	return imported


## Loads only the selected track's gameplay notes. The manifest itself never
## carries note arrays, so browsing the library stays cheap.
static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	var result := track.duplicate()
	if result.has("notes"): return result
	var parsed: Variant = _load_track_payload(song, track, "chart_file")
	if parsed is Array: result["notes"] = parsed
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
	if field == "chart_file":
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
	if directory.is_empty() or source.is_empty() or not ImportRuntime.source_error(source).is_empty(): return
	source = ProjectSettings.globalize_path(source)
	var cache_root := directory.get_base_dir()
	var manifest := directory.path_join("song.json")
	if _manifest_path(source, cache_root).replace("\\", "/").simplify_path() != manifest: return
	var staging := directory.path_join(".repair-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(staging) != OK: return
	var rebuilt := _import_file(source, staging.path_join("song.json"))
	# A source replaced during conversion belongs in its new cache directory.
	if rebuilt.get("ok", false) and _manifest_path(source, cache_root).replace("\\", "/").simplify_path() == manifest:
		for replacement: Dictionary in rebuilt["tracks"]:
			if replacement.get("id") != track.get("id"): continue
			for field: String in ["chart_file", "score_file"]:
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
