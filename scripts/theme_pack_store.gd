extends RefCounted
## Registry for data-only theme packs. A pack is validated before replacing its installation.

const INSTALL_ROOT := "user://theme_packs"
const MANIFEST := "manifest.json"
const PREVIOUS_PREFIX := ".previous-"
const SOURCE_IMAGES := ["png", "jpg", "jpeg", "webp"]
const BUILTIN_IDS := ["jazz_bar", "rehearsal_studio"]
const ERROR_OPEN := "无法读取主题包。"
const ERROR_PATH := "主题包包含不支持的文件或路径。"
const ERROR_MANIFEST := "主题包清单无效。"
const ERROR_STYLE := "主题包的界面风格无效。"
const ERROR_VIDEO := "主题包背景视频无效或包含音轨。"
const ERROR_INSTALL := "无法安装主题包。"

var packs: Dictionary = {}
var root_path := INSTALL_ROOT
var style_validator: Callable
var _id_pattern := RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,63}$")
var _invalid_path_character := RegEx.create_from_string("[\\x00-\\x1f<>:\"|?*\\\\]")
var _reserved_filename := RegEx.create_from_string("^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])$")


func load_installed() -> void:
	packs.clear()
	var root := ProjectSettings.globalize_path(root_path)
	var directory := DirAccess.open(root)
	if directory == null: return
	directory.include_hidden = true
	for folder: String in directory.get_directories():
		if not folder.begins_with(PREVIOUS_PREFIX) or directory.is_link(folder): continue
		var id := folder.trim_prefix(PREVIOUS_PREFIX)
		if _valid_id(id) and not directory.dir_exists(id) and not directory.file_exists(id):
			directory.rename(folder, id)
	for id: String in directory.get_directories():
		if not _valid_id(id) or directory.is_link(id): continue
		var result := _read_pack(root_path.path_join(id), false)
		if result.ok and result.pack.id == id: packs[id] = result.pack


func import_zip(path: String) -> Dictionary:
	var zip := ZIPReader.new()
	if zip.open(path) != OK: return _failure(ERROR_OPEN)
	var files := _archive_files(zip)
	if not files.ok:
		zip.close()
		return files
	var root := ProjectSettings.globalize_path(root_path)
	var staging := root.path_join(".incoming-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var result := _extract_files(zip, files.paths, files.prefix, staging)
	zip.close()
	if result.ok: result = _read_pack(staging, true)
	if not result.ok:
		_remove_directory(staging)
		return result
	var pack: Dictionary = result.pack
	var id: String = pack.id
	if not _install(root, staging, id):
		_remove_directory(staging)
		return _failure(ERROR_INSTALL)
	_set_pack_paths(pack, root_path.path_join(id))
	packs[id] = pack
	return {"ok": true, "id": id, "error": ""}


func _archive_files(zip: ZIPReader) -> Dictionary:
	var paths: PackedStringArray = []
	var seen := {}
	for entry: String in zip.get_files():
		var directory := entry.ends_with("/")
		var path := entry.trim_suffix("/")
		var filename := path.get_file()
		var mac_metadata := "__MACOSX" in path.split("/")
		var finder_file := not directory and (filename == ".DS_Store" \
				or (mac_metadata and filename.begins_with("._") and filename.length() > 2))
		if not _safe_relative_path(path, finder_file): return _failure(ERROR_PATH)
		var key := path.to_lower()
		if seen.has(key): return _failure(ERROR_PATH)
		seen[key] = true
		if directory or finder_file: continue
		if mac_metadata: return _failure(ERROR_PATH)
		paths.append(path)
	var prefix := ""
	if not paths.has(MANIFEST):
		for path: String in paths:
			if path.count("/") != 1 or path.get_file() != MANIFEST: continue
			if not prefix.is_empty(): return _failure(ERROR_MANIFEST)
			prefix = path.get_base_dir() + "/"
		if prefix.is_empty(): return _failure(ERROR_MANIFEST)
	for path: String in paths:
		if not prefix.is_empty() and not path.begins_with(prefix): return _failure(ERROR_PATH)
		var relative := path.trim_prefix(prefix)
		if relative != MANIFEST and relative.get_extension().to_lower() not in SOURCE_IMAGES and not _is_ogv(relative):
			return _failure(ERROR_PATH)
	return {"ok": true, "paths": paths, "prefix": prefix}


func _extract_files(zip: ZIPReader, paths: PackedStringArray, prefix: String, staging: String) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(staging) != OK: return _failure(ERROR_INSTALL)
	for path: String in paths:
		var contents := zip.read_file(path, true)
		if contents.is_empty(): return _failure(ERROR_OPEN)
		var destination := staging.path_join(path.trim_prefix(prefix))
		if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK: return _failure(ERROR_INSTALL)
		var out := FileAccess.open(destination, FileAccess.WRITE)
		if out == null: return _failure(ERROR_INSTALL)
		out.store_buffer(contents)
		if out.get_error() != OK: return _failure(ERROR_INSTALL)
	return {"ok": true}


func _read_pack(folder: String, strict_videos: bool) -> Dictionary:
	if not _file_in_pack(folder, MANIFEST): return _failure(ERROR_MANIFEST)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(MANIFEST)))
	if not parsed is Dictionary or parsed.get("schema_version") != 1 or not _valid_id(parsed.get("id")) \
			or str(parsed.id) in BUILTIN_IDS or not _nonblank(parsed.get("name")) \
			or (parsed.has("author") and not parsed.author is String) \
			or (parsed.has("license") and not parsed.license is String):
		return _failure(ERROR_MANIFEST)
	var styles: Variant = parsed.get("styles")
	if not styles is Array or styles.is_empty(): return _failure(ERROR_STYLE)
	var style_ids := {}
	for style: Variant in styles:
		if not style is Dictionary or not _valid_id(style.get("id")) or style_ids.has(style.id) \
				or not _nonblank(style.get("name")) or (style.has("palette") and not style.palette is Dictionary) \
				or (style.has("appearance") and not style.appearance is Dictionary) \
				or (style.has("layout") and not style.layout is Array):
			return _failure(ERROR_STYLE)
		if style_validator.is_valid():
			var error := str(style_validator.call(style, folder))
			if not error.is_empty(): return _failure(error)
		style_ids[style.id] = true
	var default_style: Variant = parsed.get("default_style", styles[0].id)
	if not default_style is String or not style_ids.has(default_style): return _failure(ERROR_STYLE)
	var video_result := _read_videos(parsed.get("videos"), folder, strict_videos)
	if not video_result.ok: return video_result
	var pack := {"schema_version": 1, "id": parsed.id, "name": parsed.name.strip_edges(),
		"author": str(parsed.get("author", "")).strip_edges(), "license": str(parsed.get("license", "")).strip_edges(),
		"styles": styles, "default_style": default_style,
		"videos": video_result.videos}
	_set_pack_paths(pack, folder)
	return {"ok": true, "pack": pack}


func _read_videos(declarations: Variant, folder: String, strict: bool) -> Dictionary:
	if not declarations is Array or declarations.is_empty(): return _failure(ERROR_VIDEO)
	var videos: Array[Dictionary] = []
	var seen := {}
	for video: Variant in declarations:
		if not video is Dictionary or not video.get("file") is String \
				or not _safe_relative_path(video.file) or seen.has(video.file.to_lower()) \
				or (video.has("name") and not _nonblank(video.name)):
			return _failure(ERROR_VIDEO)
		var path: String = video.file
		seen[path.to_lower()] = true
		if _is_ogv(path) and _file_in_pack(folder, path) and _silent_theora(folder.path_join(path)):
			videos.append({"file": path, "name": str(video.get("name", path.get_file().get_basename())).strip_edges()})
		elif strict: return _failure(ERROR_VIDEO)
	if not strict:
		var parent := DirAccess.open(folder)
		if parent != null and not parent.is_link("videos"):
			var directory := DirAccess.open(folder.path_join("videos"))
			if directory != null:
				for filename: String in directory.get_files():
					var path := "videos/" + filename
					if seen.has(path.to_lower()) or not _is_ogv(path) or not _safe_relative_path(path) or directory.is_link(filename): continue
					if _silent_theora(folder.path_join(path)):
						videos.append({"file": path, "name": filename.get_basename()})
	if videos.is_empty(): return _failure(ERROR_VIDEO)
	return {"ok": true, "videos": videos}


func _set_pack_paths(pack: Dictionary, folder: String) -> void:
	pack.asset_root = folder
	for video: Dictionary in pack.videos:
		video.path = folder.path_join(video.file)


func _is_ogv(path: String) -> bool:
	return path.get_extension().to_lower() == "ogv"


func _silent_theora(path: String) -> bool:
	var video := FileAccess.open(path, FileAccess.READ)
	if video == null: return false
	var serial := -1
	var ended := false
	while video.get_position() < video.get_length():
		var header := video.get_buffer(27)
		if ended or header.size() != 27 or header.slice(0, 4).get_string_from_ascii() != "OggS" or header[4] != 0: return false
		var flags := header[5]
		var page_serial := header.decode_u32(14)
		var segments := video.get_buffer(header[26])
		if segments.size() != header[26]: return false
		var size := 0
		for length: int in segments: size += length
		var payload := video.get_position()
		if payload + size > video.get_length(): return false
		if serial == -1:
			# A single Theora logical stream cannot carry an audio stream.
			if (flags & 2) == 0 or segments.is_empty() or segments[0] < 42: return false
			var signature := video.get_buffer(7)
			if signature[0] != 0x80 or signature.slice(1).get_string_from_ascii() != "theora": return false
			serial = page_serial
		elif page_serial != serial or (flags & 2) != 0: return false
		ended = (flags & 4) != 0
		video.seek(payload + size)
	return serial != -1 and ended


func _install(root: String, staging: String, id: String) -> bool:
	var directory := DirAccess.open(root)
	if directory == null or directory.is_link(id) or directory.file_exists(id): return false
	var previous := PREVIOUS_PREFIX + id
	if directory.is_link(previous) or directory.file_exists(previous): return false
	if directory.dir_exists(previous):
		if not directory.dir_exists(id):
			if directory.rename(previous, id) != OK: return false
		else:
			_remove_directory(root.path_join(previous))
			if directory.dir_exists(previous): return false
	var replacing := directory.dir_exists(id)
	if replacing and directory.rename(id, previous) != OK: return false
	if directory.rename(staging.get_file(), id) != OK:
		if replacing: directory.rename(previous, id)
		return false
	if replacing: _remove_directory(root.path_join(previous))
	return true


func _remove_directory(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null: return
	directory.include_hidden = true
	for filename: String in directory.get_files(): directory.remove(filename)
	for folder: String in directory.get_directories():
		if directory.is_link(folder): directory.remove(folder)
		else: _remove_directory(path.path_join(folder))
	DirAccess.remove_absolute(path)


func _valid_id(value: Variant) -> bool:
	return value is String and _id_pattern.search(value) != null and _reserved_filename.search(value) == null


func _nonblank(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty()


func _safe_relative_path(path: String, finder_file := false) -> bool:
	if _invalid_path_character.search(path) != null: return false
	var parts := path.split("/")
	for index in parts.size():
		var part := parts[index]
		var allow_hidden := finder_file and index == parts.size() - 1
		if part.is_empty() or (part.begins_with(".") and not allow_hidden) or part != part.strip_edges() or part.ends_with(".") \
				or _reserved_filename.search(part.get_slice(".", 0).strip_edges().to_lower()) != null:
			return false
	return true


func _file_in_pack(folder: String, relative: String) -> bool:
	var parts := relative.split("/")
	for index in parts.size():
		var directory := DirAccess.open(folder)
		if directory == null or directory.is_link(parts[index]): return false
		if index == parts.size() - 1: return directory.file_exists(parts[index])
		folder = folder.path_join(parts[index])
	return false


func _failure(error: String) -> Dictionary:
	return {"ok": false, "id": "", "error": error}
