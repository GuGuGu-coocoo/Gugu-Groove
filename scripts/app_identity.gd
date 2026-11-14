class_name GuguGrooveIdentity
extends RefCounted
## Product identity; the legacy name below exists only to keep old preferences.
const NAME := "Gugu Groove"
const LEGACY_DIRECTORY_NAME := "Guitar Input Lab"
const PREFERENCE_FILES := ["app_settings.cfg", "input_calibration.cfg"]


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
