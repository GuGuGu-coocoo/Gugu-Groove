extends RefCounted
## Owned by one catalog watcher. Only its worker reads/writes this index.
## Publish cached rows first, then verify them against the live library in
## another pass. Song data, playback settings and scores never come from here.

const Library := preload("res://scripts/chart_library.gd")
const VERSION := 1
const MAX_BYTES := 128 * 1024 * 1024

var _directories := {}


func snapshot(root: String, previous_stamp: String, force: bool, locale: String,
		scan: Library.CatalogScan, publish_entries: Callable, cache_root: String) -> Dictionary:
	var file := cache_path(root, cache_root)
	if previous_stamp.is_empty() or force: _directories.clear()
	if previous_stamp.is_empty() and not force and DirAccess.dir_exists_absolute(root):
		var saved := _read(file, root)
		if not saved.is_empty() and not scan.canceled():
			_directories = saved.directories
			saved.erase("directories")
			# Rebuild references so reordering or moving songs also updates the preview.
			var collections := {}
			for entry: Dictionary in saved.entries:
				if entry.kind == "collection": collections[entry.path] = entry.rows
			saved["collections"] = collections
			if saved.locale != locale:
				saved.locale = locale
				saved.titles.clear()
			saved["restored"] = true
			return saved
	scan.directories = _directories
	var result := Library.catalog_snapshot(root, previous_stamp, force, locale, scan, publish_entries)
	if result.has("entries") and not scan.canceled():
		var data := result.duplicate()
		data.erase("collections")
		data["directories"] = _directories
		data["force"] = false
		_write(file, data)
	return result


static func cache_path(root: String, cache_root: String) -> String:
	var base := "user://" if cache_root.is_empty() else cache_root
	return ProjectSettings.globalize_path(base).path_join("catalog").path_join(
		ProjectSettings.globalize_path(root).sha256_text() + ".idx")


static func _digest(bytes: PackedByteArray) -> PackedByteArray:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return hash.finish()


static func _read(path: String, root: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() <= 36 or file.get_length() > MAX_BYTES: return {}
	if file.get_32() != VERSION: return {}
	var expected := file.get_buffer(32)
	var bytes := file.get_buffer(file.get_length() - file.get_position())
	if _digest(bytes) != expected: return {}
	var data: Variant = bytes_to_var(bytes)
	if not data is Dictionary or data.get("folder") != root: return {}
	if not data.get("entries") is Array[Dictionary] or not data.get("directories") is Dictionary: return {}
	if not data.has_all(["stamp", "captions", "titles", "locale", "force"]): return {}
	return data


static func _write(path: String, data: Dictionary) -> void:
	var bytes := var_to_bytes(data)
	if bytes.size() + 36 > MAX_BYTES: return
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return
	var pending := path + ".%d.tmp" % OS.get_process_id()
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null: return
	file.store_32(VERSION)
	file.store_buffer(_digest(bytes))
	file.store_buffer(bytes)
	file.flush()
	var status := file.get_error()
	file.close()
	if status == OK: status = DirAccess.rename_absolute(pending, path)
	if status != OK: DirAccess.remove_absolute(pending)
