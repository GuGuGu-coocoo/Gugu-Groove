extends RefCounted
## Shared on-disk manifest and Node runtime used by Guitar Pro and MusicXML.

const ScoreIssue = preload("res://scripts/score_issue.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const ALPHATAB_IMPORT_SCRIPT := "res://tools/guitar_pro/import_guitar_pro.mjs"
const ALPHATAB_NOTATION_SCRIPT := "res://tools/guitar_pro/score_notation.mjs"
const PREPARE_SCRIPT := "res://tools/guitar_pro/prepare_alphatab.cjs"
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
		fingerprint += FileAccess.get_sha256(dependency)
	return ProjectSettings.globalize_path(cache_root.path_join(fingerprint.sha256_text())).path_join("song.json")


static func read_manifest(path: String, version: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not value is Dictionary or not bool(value.get("ok", false)): return {}
	if str(value.get("importer_version", "")) != version: return {}
	var backing: Dictionary = value.get("backing", {})
	var tracks: Array = backing.get("tracks", [])
	if tracks.is_empty(): return {}
	for track: Dictionary in tracks:
		var field := "audio_path" if track.get("kind", "") == "audio_file" else "midi_path"
		if not FileAccess.file_exists(str(track.get(field, ""))): return {}
	return value


static func attach_source(song: Dictionary, path: String, cached: bool) -> Dictionary:
	song["path"] = path
	song["cache_hit"] = cached
	for track: Dictionary in song.get("tracks", []):
		var reason := str(track.get("reason_code", ""))
		track["reason"] = TranslationServer.translate(str(REASONS.get(reason, "")))
	return ExternalBacking.attach(song, path)


static func find_node() -> String:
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
