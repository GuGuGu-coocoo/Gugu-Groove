class_name GuitarProChart
extends RefCounted
## Import changed Guitar Pro files once. Runtime recognition never invokes Node.

const ExternalBacking = preload("res://scripts/external_backing.gd")
const EXTENSIONS := ["gp3", "gp4", "gp5", "gpx", "gp"]
const IMPORT_SCRIPT := "res://tools/guitar_pro/import_guitar_pro.mjs"
const NOTATION_SCRIPT := "res://tools/guitar_pro/score_notation.mjs"
const PREPARE_SCRIPT := "res://tools/guitar_pro/prepare_alphatab.cjs"
const IMPORT_VERSION := "gp-1.8.4-v13"
const MAX_FILE_BYTES := 16 * 1024 * 1024
const REASONS := {
	"PERCUSSION": "打击乐伴奏音轨。",
	"NO_FINGERING": "此音轨没有吉他弦品信息，作为伴奏保留。",
	"EMPTY": "此音轨没有可练习的弦品音符，完整伴奏仍保留。",
}


static func load_file(path: String, cache_root: String = "user://guitar_pro_cache") -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS:
		return _failure("不支持此 Guitar Pro 文件扩展名。")
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null: return _failure("文件无法打开。")
	if source.get_length() > MAX_FILE_BYTES: return _failure("文件超过 16 MB，请拆分曲谱。")
	var absolute_path := ProjectSettings.globalize_path(path)
	var importer_path := GuguGrooveIdentity.file_path(IMPORT_SCRIPT)
	var notation_path := GuguGrooveIdentity.file_path(NOTATION_SCRIPT)
	var prepare_path := GuguGrooveIdentity.file_path(PREPARE_SCRIPT)
	var cache_key := (IMPORT_VERSION + absolute_path + FileAccess.get_sha256(absolute_path) + FileAccess.get_sha256(importer_path) + FileAccess.get_sha256(notation_path) + FileAccess.get_sha256(prepare_path)).sha256_text()
	var cache_directory := ProjectSettings.globalize_path(cache_root.path_join(cache_key))
	var manifest_path := cache_directory.path_join("song.json")
	var cached := _read_manifest(manifest_path)
	if not cached.is_empty(): return _localize(cached, path, true)
	var dependency_path := GuguGrooveIdentity.file_path("res://tools/guitar_pro/node_modules/@coderline/alphatab/package.json")
	if not FileAccess.file_exists(dependency_path):
		return _failure("尚未安装 Guitar Pro 导入组件，请按项目说明安装本地依赖。")
	var node := _find_node()
	if node.is_empty(): return _failure("未找到 Node.js，请安装 Node.js 或设置 GUGU_GROOVE_NODE。")
	var output: Array = []
	var exit_code := OS.execute(node, PackedStringArray(["--require", prepare_path, importer_path, absolute_path, cache_directory]), output, true)
	if exit_code != 0:
		push_warning("Guitar Pro importer: " + "\n".join(output))
		return _failure("Guitar Pro 曲谱无法解析，文件可能损坏或版本不受支持。")
	var imported := _read_manifest(manifest_path)
	if imported.is_empty(): return _failure("Guitar Pro 导入未生成有效曲谱。")
	return _localize(imported, path, false)


## Loads only the selected track's gameplay notes. The manifest itself never
## carries note arrays, so browsing the library stays cheap.
static func load_track_chart(song: Dictionary, track: Dictionary) -> Dictionary:
	var result := track.duplicate()
	if result.has("notes"): return result
	var file := _track_file(song, track, "chart_file")
	if file.is_empty(): return result
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if parsed is Array: result["notes"] = parsed
	return result


## Notation is separate from gameplay notes and is read only for the visible
## score preview or a track that explicitly needs it.
static func load_track_score(song: Dictionary, track: Dictionary) -> Dictionary:
	var result := track.duplicate()
	if result.has("score_bars"): return result
	var file := _track_file(song, track, "score_file")
	if file.is_empty(): return result
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if parsed is Dictionary:
		result["score_bars"] = parsed.get("score_bars", [])
		result["score_marks"] = parsed.get("score_marks", [])
		result["score_bpm"] = parsed.get("score_bpm", track.get("bpm", 60))
	return result


static func _track_file(song: Dictionary, track: Dictionary, field: String) -> String:
	var file := str(track.get(field, ""))
	if file.is_empty(): return ""
	if file.is_absolute_path(): return file
	var root := str(song.get("cache_directory", ""))
	if root.is_empty():
		var manifest := str(song.get("backing", {}).get("import_manifest", ""))
		root = manifest.get_base_dir()
	return root.path_join(file) if not root.is_empty() else ""


static func _read_manifest(path: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not value is Dictionary or not bool(value.get("ok", false)): return {}
	if str(value.get("importer_version", "")) != IMPORT_VERSION: return {}
	var backing: Dictionary = value.get("backing", {})
	var tracks: Array = backing.get("tracks", [])
	if tracks.is_empty(): return {}
	for track: Dictionary in tracks:
		var source := str(track.get("audio_path", "")) if track.get("kind", "") == "audio_file" else str(track.get("midi_path", ""))
		if not FileAccess.file_exists(source): return {}
	return value


static func _localize(song: Dictionary, path: String, cached: bool) -> Dictionary:
	song["path"] = path
	song["cache_hit"] = cached
	for track: Dictionary in song.get("tracks", []):
		var reason := str(track.get("reason_code", ""))
		track["reason"] = TranslationServer.translate(str(REASONS.get(reason, "")))
	return ExternalBacking.attach(song, path)


static func _companion_audio(path: String) -> String:
	return ExternalBacking.companion_audio(path)


static func _find_node() -> String:
	if OS.has_feature(GuguGrooveIdentity.WINDOWS_PLAYTEST):
		var bundled := GuguGrooveIdentity.file_path("res://bin/node.exe")
		return bundled if FileAccess.file_exists(bundled) else ""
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


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": TranslationServer.translate(message), "title": "", "tracks": []}
