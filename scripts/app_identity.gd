class_name GuguGrooveIdentity
extends RefCounted
## Product identity; the legacy name below exists only to keep old preferences.
const NAME := "Gugu Groove"
const DISPLAY_NAME := NAME + "™"
const WINDOWS_PLAYTEST := "windows_playtest"
const LEGACY_DIRECTORY_NAME := "Guitar Input Lab"
const PREFERENCE_FILES := ["app_settings.cfg", "input_calibration.cfg"]


## Native executables and score importers need real files beside the exported game.
static func file_path(path: String) -> String:
	if OS.has_feature(WINDOWS_PLAYTEST) and path.begins_with("res://"):
		return OS.get_executable_path().get_base_dir().path_join(path.trim_prefix("res://"))
	return ProjectSettings.globalize_path(path)


static func python_executable() -> String:
	if OS.has_feature(WINDOWS_PLAYTEST):
		return file_path("res://runtime/python/python.exe")
	var configured := OS.get_environment("GUGU_GROOVE_PYTHON")
	if not configured.is_empty(): return configured
	return "python" if OS.get_name() == "Windows" else "/usr/bin/python3"


static func mac_recording_runtime() -> String:
	if OS.get_name() != "macOS": return ""
	var resources := OS.get_executable_path().get_base_dir().path_join("../Resources").simplify_path()
	return resources if FileAccess.file_exists(resources.path_join("tools/recording_archive.py")) else ""


static func project_path(path: String) -> String:
	if OS.has_feature(WINDOWS_PLAYTEST):
		var base := OS.get_executable_path().get_base_dir() + "/"
		var normalized := path.simplify_path().replace("\\", "/")
		if normalized.to_lower().begins_with(base.to_lower()):
			return "res://" + normalized.substr(base.length())
	return ProjectSettings.localize_path(path).simplify_path()


static func migrate_preferences(current_directory := "", legacy_directory := "") -> Dictionary:
	var result := {"copied": [], "errors": []}
	var current := OS.get_user_data_dir() if current_directory.is_empty() else current_directory
	var legacy := current.get_base_dir().path_join(LEGACY_DIRECTORY_NAME) if legacy_directory.is_empty() else legacy_directory
	if current == legacy or not DirAccess.dir_exists_absolute(legacy): return result
	var created := DirAccess.make_dir_recursive_absolute(current)
	if created != OK:
		result.errors.append("Could not create the Gugu Groove settings directory.")
		return result
	for filename: String in PREFERENCE_FILES:
		var source := legacy.path_join(filename)
		var destination := current.path_join(filename)
		if not FileAccess.file_exists(source) or FileAccess.file_exists(destination): continue
		if DirAccess.copy_absolute(source, destination) == OK: result.copied.append(filename)
		else: result.errors.append("Could not migrate " + filename)
	return result
