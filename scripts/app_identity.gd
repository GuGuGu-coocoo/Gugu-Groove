class_name GuguGrooveIdentity
extends RefCounted
const NAME := "Gugu Groove"
const DISPLAY_NAME := NAME + "™"


## Native executables and score importers need real files beside the exported game.
static func file_path(path: String) -> String:
	return ProjectSettings.globalize_path(path)


static func python_executable() -> String:
	var configured := OS.get_environment("GUGU_GROOVE_PYTHON")
	if not configured.is_empty(): return configured
	if OS.get_name() == "Windows": return "python"
	for path in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]:
		if FileAccess.file_exists(path): return path
	return "/usr/bin/python3"


static func mac_recording_runtime() -> String:
	if OS.get_name() != "macOS": return ""
	var resources := OS.get_executable_path().get_base_dir().path_join("../Resources").simplify_path()
	return resources if FileAccess.file_exists(resources.path_join("tools/recording_archive.py")) else ""


static func project_path(path: String) -> String:
	return ProjectSettings.localize_path(path).simplify_path()
