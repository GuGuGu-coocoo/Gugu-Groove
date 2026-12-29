extends RefCounted
## Package score files into a ZIP or publish them in the game library.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const ChartLibrary = preload("res://scripts/chart_library.gd")
const ExternalBacking = preload("res://scripts/external_backing.gd")
const LibraryFileImport = preload("res://scripts/library_file_import.gd")
const LibraryOrder = preload("res://scripts/library_order.gd")
const ScoreIssue = preload("res://scripts/score_issue.gd")
const MAX_ENTRIES := 5000
const MAX_FILE_BYTES := 256 * 1024 * 1024
const MAX_ARCHIVE_BYTES := 1024 * 1024 * 1024
const WRITE_CHUNK := 1024 * 1024
const INVALID := "score_editor.collection_invalid"


static func inspect(archive_path: String) -> Dictionary:
	var zip := ZIPReader.new()
	var result := _open_archive(zip, archive_path)
	if result.ok: zip.close()
	result.erase("entries")
	return result


static func import_collection(archive_path: String, library_root: String, action := "", new_name := "") -> Dictionary:
	var zip := ZIPReader.new()
	var source := _open_archive(zip, archive_path)
	if not source.ok: return source
	var name: String = new_name.strip_edges() if action == "save_as" else source.name
	var directory := DirAccess.open(library_root)
	if directory == null or not _safe_name(name) or action not in ["", "save_as", "overwrite"]:
		zip.close()
		return _failure("COLLECTION_DESTINATION", "library.folder_unreadable")
	var conflict := _existing_name(directory, name)
	var root := ProjectSettings.globalize_path(library_root)
	if not conflict.is_empty():
		var replaceable := _can_replace(directory, root, conflict, "")
		if action != "overwrite" or not replaceable:
			zip.close()
			return _conflict_result(conflict, replaceable)
		name = conflict
	var stage_name := _temporary_name("collection-incoming")
	var stage := root.path_join(stage_name)
	var result := _extract(zip, source.entries, stage)
	zip.close()
	var song_count := 0
	if result.ok:
		var charts := ChartLibrary.score_paths(stage)
		song_count = charts.size()
		if charts.is_empty(): result = _failure("COLLECTION_CONTENT", INVALID)
		else: result = _validate_scores(charts, stage.path_join(".validation-cache"))
	if result.ok:
		result = _publish(directory, root, stage_name, name, conflict)
	if not result.ok:
		_remove_directory(stage)
		return result
	return {"ok": true, "path": library_root.path_join(name), "name": name, "song_count": song_count,
		"backup_path": result.get("backup_path", "")}


static func export_collection(source_path: String, archive_path: String) -> Dictionary:
	var source := _export_source(source_path)
	if not source.ok: return source
	var target := ProjectSettings.globalize_path(archive_path)
	if DirAccess.dir_exists_absolute(target): return _failure("COLLECTION_DESTINATION", "library.copy_failed")
	var temporary := target.get_base_dir().path_join(_temporary_name("collection-export") + ".zip")
	var packer := ZIPPacker.new()
	var error := packer.open(temporary)
	if error == OK:
		for relative: String in source.entries:
			error = _pack_file(packer, source.name.path_join(relative), source.root.path_join(relative))
			if error != OK: break
		var close_error := packer.close()
		if error == OK: error = close_error
	if error == OK and not inspect(temporary).ok: error = ERR_FILE_CORRUPT
	if error == OK: error = DirAccess.rename_absolute(temporary, target)
	if error != OK:
		if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
		return _failure("COLLECTION_EXPORT", "library.copy_failed")
	return {"ok": true, "path": archive_path, "name": source.name, "song_count": source.song_count}


static func copy_to_library(source_path: String, library_root: String, action := "", new_name := "") -> Dictionary:
	var source := _export_source(source_path, false)
	if not source.ok: return source
	var directory := DirAccess.open(library_root)
	var name: String = new_name.strip_edges() if action == "save_as" else source.name
	if directory == null or not _safe_name(name) or action not in ["", "save_as", "overwrite"]:
		return _failure("COLLECTION_DESTINATION", "library.folder_unreadable")
	var root := _physical_path(ProjectSettings.globalize_path(library_root))
	var protected_source := _physical_path(source.path)
	if source.folder and _contains_path(protected_source, root): return _failure("COLLECTION_DESTINATION", "library.copy_failed")
	var conflict := _existing_name(directory, name)
	if not conflict.is_empty():
		var replaceable := _can_replace(directory, root, conflict, protected_source)
		if action != "overwrite" or not replaceable: return _conflict_result(conflict, replaceable)
		name = conflict
	var stage_name := _temporary_name("collection-incoming")
	var stage := root.path_join(stage_name)
	var result := _copy_files(source, stage)
	if result.ok:
		var charts := ChartLibrary.score_paths(stage)
		if charts.size() != source.song_count: result = _failure("COLLECTION_CONTENT", INVALID)
		else: result = _validate_scores(charts, stage.path_join(".validation-cache"))
	if result.ok: result = _publish(directory, root, stage_name, name, conflict, protected_source)
	if not result.ok:
		_remove_directory(stage)
		return result
	return {"ok": true, "path": library_root.path_join(name), "name": name, "song_count": source.song_count,
		"backup_path": result.get("backup_path", "")}


static func _export_source(source_path: String, archive_limits := true) -> Dictionary:
	var source := ProjectSettings.globalize_path(source_path.trim_suffix("/")).simplify_path()
	var folder := DirAccess.dir_exists_absolute(source)
	var root := source if folder else source.get_base_dir()
	var name := source.get_file() if folder else source.get_file().get_basename()
	if not _safe_name(name): return _failure("COLLECTION_DESTINATION", "library.copy_failed")
	var entries: Array[String] = []
	if folder:
		var status := _collect(root, "", entries)
		if status != OK: return _failure("COLLECTION_FILES", "library.folder_unreadable")
	elif ExternalBacking.is_score(source) and FileAccess.file_exists(source):
		entries = _song_entries(source)
	if entries.is_empty() or (archive_limits and entries.size() > MAX_ENTRIES): return _failure("COLLECTION_CONTENT", INVALID)
	var total := 0
	var songs := 0
	for relative: String in entries:
		if not _safe_file(root, relative): return _failure("COLLECTION_FILES", "library.folder_unreadable")
		var path := root.path_join(relative)
		if archive_limits:
			var file := FileAccess.open(path, FileAccess.READ)
			if file == null or file.get_length() > MAX_FILE_BYTES: return _failure("COLLECTION_CONTENT", INVALID)
			total += file.get_length()
			if total > MAX_ARCHIVE_BYTES: return _failure("COLLECTION_CONTENT", INVALID)
		if ExternalBacking.is_score(path): songs += 1
	if songs == 0: return _failure("COLLECTION_CONTENT", INVALID)
	return {"ok": true, "path": source, "folder": folder, "root": root, "name": name, "entries": entries, "song_count": songs}


static func _copy_files(source: Dictionary, stage: String) -> Dictionary:
	if DirAccess.make_dir_absolute(stage) != OK: return _failure("COLLECTION_EXPORT", "library.copy_failed")
	for relative: String in source.entries:
		var destination := stage.path_join(relative)
		if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK \
				or DirAccess.copy_absolute(source.root.path_join(relative), destination) != OK:
			return _failure("COLLECTION_EXPORT", "library.copy_failed")
	if not source.folder and not _mark_single_score(stage): return _failure("COLLECTION_EXPORT", "library.copy_failed")
	return {"ok": true}


static func _mark_single_score(stage: String) -> bool:
	var path := stage.path_join("song.json")
	var info := {}
	if FileAccess.file_exists(path):
		var existing: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		# Preserve even malformed descriptive metadata copied from the source.
		if not existing is Dictionary: return true
		info = existing
	var bundle: Variant = info.get(ChartLibrary.SINGLE_SCORE_BUNDLE, false)
	if bundle is bool and bundle: return true
	info[ChartLibrary.SINGLE_SCORE_BUNDLE] = true
	return SongMetadata.write(path, info) == OK


static func _open_archive(zip: ZIPReader, path: String) -> Dictionary:
	var sizes := _zip_entry_sizes(path)
	if sizes.is_empty() or zip.open(path) != OK: return _failure("COLLECTION_ARCHIVE", INVALID)
	var result := _archive_entries(zip.get_files(), sizes, path.get_file().get_basename())
	if not result.ok: zip.close()
	return result


static func _archive_entries(names: PackedStringArray, sizes: PackedInt64Array, default_name: String) -> Dictionary:
	if names.size() != sizes.size(): return _failure("COLLECTION_ARCHIVE", INVALID)
	var entries: Array[Dictionary] = []
	var known := {}
	var prefix := ""
	var nested := true
	var songs := 0
	for index in names.size():
		var entry := names[index]
		var directory := entry.ends_with("/")
		var relative := entry.trim_suffix("/")
		var parts := relative.split("/")
		if parts.size() > 17 or not Array(parts).all(_safe_name_or_finder): return _failure("COLLECTION_ARCHIVE", INVALID)
		if parts[0] == "__MACOSX" or parts[-1] == ".DS_Store": continue
		if not Array(parts).all(_safe_name): return _failure("COLLECTION_ARCHIVE", INVALID)
		var key := relative.to_lower()
		if known.has(key): return _failure("COLLECTION_ARCHIVE", INVALID)
		known[key] = directory
		if directory: continue
		if relative.get_extension().to_lower() not in LibraryFileImport.FORMATS:
			return _failure("COLLECTION_ARCHIVE", INVALID)
		if entries.is_empty(): prefix = parts[0]
		if parts.size() == 1 or parts[0] != prefix: nested = false
		if relative.get_extension().to_lower() in ChartLibrary.SCORE_EXTENSIONS: songs += 1
		entries.append({"source": entry, "relative": relative, "size": sizes[index]})
	if songs == 0: return _failure("COLLECTION_CONTENT", INVALID)
	for entry: Dictionary in entries:
		var ancestor: String = entry.relative.get_base_dir()
		while not ancestor.is_empty():
			if known.has(ancestor.to_lower()) and not known[ancestor.to_lower()]: return _failure("COLLECTION_ARCHIVE", INVALID)
			ancestor = ancestor.get_base_dir()
		if nested: entry.relative = entry.relative.trim_prefix(prefix + "/")
	var name := prefix if nested else default_name
	if not _safe_name(name): return _failure("COLLECTION_ARCHIVE", INVALID)
	return {"ok": true, "name": name, "song_count": songs, "entries": entries}


static func _extract(zip: ZIPReader, entries: Array, stage: String) -> Dictionary:
	if DirAccess.make_dir_absolute(stage) != OK: return _failure("COLLECTION_IMPORT", "library.copy_failed")
	for entry: Dictionary in entries:
		var bytes := zip.read_file(entry.source, true)
		if bytes.size() != entry.size: return _failure("COLLECTION_ARCHIVE", INVALID)
		var destination := stage.path_join(entry.relative)
		if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK:
			return _failure("COLLECTION_IMPORT", "library.copy_failed")
		var file := FileAccess.open(destination, FileAccess.WRITE)
		if file == null: return _failure("COLLECTION_IMPORT", "library.copy_failed")
		file.store_buffer(bytes)
		file.flush()
		if file.get_error() != OK: return _failure("COLLECTION_IMPORT", "library.copy_failed")
	return {"ok": true}


static func _validate_scores(charts: Array[String], cache: String) -> Dictionary:
	var result := {"ok": true}
	for path: String in charts:
		var extension := path.get_extension().to_lower()
		if extension in ChartLibrary.GUITAR_PRO_EXTENSIONS:
			result = ChartLibrary.GuitarPro.load_file(path, cache)
		elif extension in ChartLibrary.MUSICXML_EXTENSIONS:
			result = ChartLibrary.MusicXML.load_file(path, cache)
		else: result = ChartLibrary.Midi.load_file(path, cache)
		if not result.ok: break
		if LibraryFileImport.complete_import(path) != OK:
			result = _failure("COLLECTION_IMPORT", "library.copy_failed")
			break
	if DirAccess.dir_exists_absolute(cache):
		_remove_directory(cache)
		if DirAccess.dir_exists_absolute(cache): return _failure("COLLECTION_IMPORT", "library.copy_failed")
	return result


static func _publish(directory: DirAccess, root: String, stage_name: String, name: String, conflict: String, source := "") -> Dictionary:
	var current := _existing_name(directory, name)
	var replaceable := _can_replace(directory, root, current, source)
	if current != conflict or (not current.is_empty() and not replaceable):
		return _conflict_result(name, replaceable)
	var destination := root.path_join(name)
	var table := LibraryOrder.read_table(root)
	var previous := "" if conflict.is_empty() else LibraryFileImport.catalog_path(destination, table)
	var backup_name := "" if conflict.is_empty() else _temporary_name("collection-previous")
	if not backup_name.is_empty() and directory.rename(name, backup_name) != OK:
		return _failure("COLLECTION_IMPORT", "library.copy_failed")
	var status := directory.rename(stage_name, name)
	if status == OK:
		# Only the parent table changes. Keep the imported collection's own
		# metadata byte-for-byte, including the order of all its scores.
		var entry := LibraryFileImport.catalog_path(destination, table)
		if previous.is_empty(): status = LibraryOrder.append_paths(root, [entry])
		elif previous != entry: status = LibraryOrder.replace_path(root, previous, entry)
		if status != OK: directory.rename(name, stage_name)
	if status != OK:
		var failed := _failure("COLLECTION_IMPORT", "library.copy_failed")
		if not backup_name.is_empty() and directory.rename(backup_name, name) != OK:
			failed.backup_path = root.path_join(backup_name)
		return failed
	if backup_name.is_empty(): return {"ok": true}
	# Retain the replaced collection until the player deliberately removes it.
	return {"ok": true, "backup_path": root.path_join(backup_name)}


static func _can_replace(directory: DirAccess, root: String, name: String, source: String) -> bool:
	return not name.is_empty() and directory.dir_exists(name) and not directory.is_link(name) \
		and (source.is_empty() or not _contains_path(root.path_join(name), source))


static func _contains_path(parent: String, child: String) -> bool:
	var prefix := parent.simplify_path().trim_suffix("/").to_lower()
	var path := child.simplify_path().trim_suffix("/").to_lower()
	return path == prefix or path.begins_with(prefix + "/")


static func _physical_path(path: String, links_left := 16) -> String:
	# The same collection can be opened through a symlink while the library uses its real path.
	var clean := path.simplify_path()
	var base := clean.get_base_dir()
	var name := clean.get_file()
	if links_left == 0 or name.is_empty() or base == clean: return clean
	var parent := _physical_path(base, links_left)
	var directory := DirAccess.open(parent)
	var link := directory.read_link(name).replace("\\", "/") if directory != null and directory.is_link(name) else ""
	if link.is_empty(): return parent.path_join(name)
	return _physical_path(link if link.is_absolute_path() else parent.path_join(link), links_left - 1)


static func _conflict_result(name: String, can_overwrite: bool) -> Dictionary:
	return _failure("COLLECTION_EXISTS", "library.file_exists").merged({"conflict": true, "name": name, "can_overwrite": can_overwrite})


static func _collect(root: String, relative: String, entries: Array[String]) -> Error:
	if relative.count("/") > 15: return ERR_FILE_BAD_PATH
	var directory := DirAccess.open(root.path_join(relative))
	if directory == null: return ERR_FILE_CANT_OPEN
	for folder: String in directory.get_directories():
		if not _safe_name(folder) or directory.is_link(folder): continue
		var status := _collect(root, relative.path_join(folder), entries)
		if status != OK: return status
	for filename: String in directory.get_files():
		if _safe_name(filename) and not directory.is_link(filename) and filename.get_extension().to_lower() in LibraryFileImport.FORMATS:
			entries.append(relative.path_join(filename))
	return OK


static func _song_entries(source: String) -> Array[String]:
	var entries: Array[String] = [source.get_file()]
	for relative: String in ExternalBacking.bundle_companions(source, _safe_name):
		if not entries.has(relative): entries.append(relative)
	return entries


static func _pack_file(packer: ZIPPacker, entry: String, source: String) -> Error:
	var file := FileAccess.open(source, FileAccess.READ)
	if file == null: return ERR_FILE_CANT_OPEN
	var error := packer.start_file(entry)
	if error != OK: return error
	while file.get_position() < file.get_length():
		var length := mini(WRITE_CHUNK, file.get_length() - file.get_position())
		var bytes := file.get_buffer(length)
		if bytes.size() != length: return ERR_FILE_CANT_READ
		error = packer.write_file(bytes)
		if error != OK: return error
	return packer.close_file()


static func _safe_file(root: String, relative: String) -> bool:
	var parts := relative.split("/")
	if not Array(parts).all(_safe_name): return false
	for index in parts.size():
		var directory := DirAccess.open(root)
		if directory == null or directory.is_link(parts[index]): return false
		if index == parts.size() - 1: return directory.file_exists(parts[index])
		root = root.path_join(parts[index])
	return false


static func _safe_name_or_finder(name: String) -> bool:
	return _safe_name(name) or name == ".DS_Store" or (name.begins_with("._") and _safe_name(name.substr(2)))


static func _safe_name(name: String) -> bool:
	if name.is_empty() or name != name.strip_edges() or name.begins_with(".") or name.ends_with(".") \
			or name.to_utf8_buffer().size() > 255 or not name.is_valid_filename(): return false
	for character in name:
		if character.unicode_at(0) < 32: return false
	var device := name.get_slice(".", 0).strip_edges().to_upper()
	if device in ["CON", "PRN", "AUX", "NUL"]: return false
	return not ((device.begins_with("COM") or device.begins_with("LPT")) and device.length() == 4 and device[3] in "123456789¹²³")


static func _existing_name(directory: DirAccess, name: String) -> String:
	for entry: String in Array(directory.get_directories()) + Array(directory.get_files()):
		if name.nocasecmp_to(entry) == 0: return entry
	return name if directory.is_link(name) else ""


static func _remove_directory(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null: return
	for filename: String in directory.get_files(): directory.remove(filename)
	for folder: String in directory.get_directories(): _remove_directory(path.path_join(folder))
	DirAccess.remove_absolute(path)


static func _temporary_name(prefix: String) -> String:
	return ".%s-%d-%d" % [prefix, OS.get_process_id(), Time.get_ticks_usec()]


static func _failure(code: String, key: String) -> Dictionary:
	return ScoreIssue.failure(code, key)


## ZIPReader reads a complete member into memory. Bound every advertised size
## from the ZIP32 central directory before asking it to decode any member.
static func _zip_entry_sizes(path: String) -> PackedInt64Array:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 22 or file.get_length() > MAX_ARCHIVE_BYTES: return []
	var tail_offset := maxi(0, file.get_length() - 65557)
	file.seek(tail_offset)
	var tail := file.get_buffer(file.get_length() - tail_offset)
	var end := tail.size() - 22
	while end >= 0:
		if tail.decode_u32(end) == 0x06054b50 and end + 22 + tail.decode_u16(end + 20) == tail.size(): break
		end -= 1
	if end < 0 or tail.decode_u32(end + 4) != 0: return []
	var count := tail.decode_u16(end + 10)
	if count != tail.decode_u16(end + 8) or count < 1 or count > MAX_ENTRIES: return []
	var offset := tail.decode_u32(end + 16)
	var central_end := offset + tail.decode_u32(end + 12)
	if central_end > tail_offset + end: return []
	file.seek(offset)
	var result := PackedInt64Array()
	var total := 0
	for index in count:
		if file.get_position() + 46 > central_end: return []
		var header := file.get_buffer(46)
		if header.decode_u32(0) != 0x02014b50: return []
		var uncompressed := header.decode_u32(24)
		var next := file.get_position() + header.decode_u16(28) + header.decode_u16(30) + header.decode_u16(32)
		total += uncompressed
		if next > central_end or uncompressed > MAX_FILE_BYTES or total > MAX_ARCHIVE_BYTES: return []
		file.seek(next)
		result.append(uncompressed)
	return result
