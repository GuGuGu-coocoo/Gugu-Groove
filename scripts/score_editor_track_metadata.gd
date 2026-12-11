extends RefCounted
## Track-indexed companion labels belong to a part even when its index changes.

const Backing := preload("res://scripts/external_backing.gd")
const MAX_BYTES := 8 * 1024 * 1024
const CHANGED := "editor.metadata.changed"
const WRITE_ERROR := "editor.metadata.write_error"


static func remap_parts(data: Dictionary, original_ids: Variant, next_ids: Dictionary) -> Dictionary:
	var result := data.duplicate()
	for field: String in ["track_translations", "notation_occurrences"]:
		var values: Variant = data.get(field)
		if not values is Dictionary: continue
		var remapped := {}
		for id: String in values:
			if id in original_ids and not next_ids.has(id): continue
			remapped[next_ids.get(id, id)] = values[id]
		result[field] = remapped
	var slides: Variant = data.get("continuous_shift_slide_tracks")
	if slides is Array:
		result["continuous_shift_slide_tracks"] = slides.filter(func(id: Variant) -> bool:
			return not id is String or id not in original_ids or next_ids.has(id)).map(func(id: Variant) -> Variant:
				return next_ids.get(id, id) if id is String else id)
	return result


static func publish(temporary: String, score: String, original_ids: Variant, next_ids: Dictionary) -> String:
	var path := Backing.metadata_path(score)
	if path.is_empty() or original_ids.size() == next_ids.size() and next_ids.keys().all(func(id: String) -> bool: return next_ids[id] == id):
		return "" if DirAccess.rename_absolute(temporary, score) == OK else WRITE_ERROR
	var before := _read(path)
	var metadata: Variant = JSON.parse_string(before.get_string_from_utf8())
	if not metadata is Dictionary: return "editor.metadata.read_error"
	var adapted := remap_parts(metadata, original_ids, next_ids)
	if adapted == metadata:
		return "" if DirAccess.rename_absolute(temporary, score) == OK else WRITE_ERROR
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()): return WRITE_ERROR
	var after := (JSON.stringify(adapted, "\t", false) + "\n").to_utf8_buffer()
	if after.size() > MAX_BYTES: return WRITE_ERROR
	var staged := temporary + ".json"
	if _write(staged, after) != OK:
		DirAccess.remove_absolute(staged)
		return WRITE_ERROR
	if _read(path) != before or Backing.metadata_path(score) != path:
		DirAccess.remove_absolute(staged)
		return CHANGED
	if DirAccess.rename_absolute(staged, path) != OK:
		DirAccess.remove_absolute(staged)
		return WRITE_ERROR
	if DirAccess.rename_absolute(temporary, score) == OK: return ""
	# The score is still original. Restore the original positional labels
	# unless a separate writer has since replaced them.
	if _read(path) == after and _write(staged, before) == OK:
		DirAccess.rename_absolute(staged, path)
	if FileAccess.file_exists(staged): DirAccess.remove_absolute(staged)
	return WRITE_ERROR


static func _read(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return PackedByteArray()
	return file.get_buffer(file.get_length())


static func _write(path: String, data: PackedByteArray) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_buffer(data)
	file.flush()
	var result := file.get_error()
	file.close()
	return result
