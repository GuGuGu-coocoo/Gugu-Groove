class_name GuitarLibraryFileImport
extends RefCounted
## Copy dropped score bundles without changing originals or overwriting songs.
const FORMATS := ["mid", "midi", "gp3", "gp4", "gp5", "gpx", "gp", "xml", "musicxml", "mxl", "wav", "mp3", "ogg", "flac", "m4a", "json", "png", "jpg", "jpeg", "md", "txt", "pdf"]

static func import_paths(paths: PackedStringArray, destination: String) -> Dictionary:
	var result := {"copied": 0, "errors": []}
	DirAccess.make_dir_recursive_absolute(destination)
	for source in paths:
		_copy(source, destination.path_join(source.trim_suffix("/").get_file()), result, 0)
	return result

static func _copy(source: String, destination: String, result: Dictionary, depth: int) -> void:
	if depth > 16: return
	if DirAccess.dir_exists_absolute(source):
		if destination.begins_with(source.trim_suffix("/") + "/"): return
		var directory := DirAccess.open(source)
		if directory == null:
			result.errors.append(TranslationServer.translate("无法读取曲谱文件夹：") + source)
			return
		for folder in directory.get_directories():
			if not folder.begins_with("."): _copy(source.path_join(folder), destination.path_join(folder), result, depth + 1)
		for filename in directory.get_files():
			if not filename.begins_with("."): _copy(source.path_join(filename), destination.path_join(filename), result, depth + 1)
		return
	if source.get_extension().to_lower() not in FORMATS: return
	if source == destination: return
	if FileAccess.file_exists(destination):
		if FileAccess.get_sha256(source) != FileAccess.get_sha256(destination):
			result.errors.append(TranslationServer.translate("文件已存在：") + destination.get_file())
		return
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	if DirAccess.copy_absolute(source, destination) == OK: result.copied += 1
	else: result.errors.append(TranslationServer.translate("无法复制文件：") + source.get_file())
