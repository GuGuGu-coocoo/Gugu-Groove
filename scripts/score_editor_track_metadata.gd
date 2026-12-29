extends RefCounted
## Track-indexed companion labels belong to a part even when its index changes.

const SongMetadata := preload("res://scripts/song_metadata.gd")
const Backing := preload("res://scripts/external_backing.gd")
const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const MAX_BYTES := 8 * 1024 * 1024
const CHANGED := "editor.metadata.changed"
const WRITE_ERROR := "editor.metadata.write_error"


## Positions stay keyed by original track ID until the track map is applied
## at preview or publication. Successive edits shift the last staged positions.
static func measure_labels(document: Dictionary, bar: int, insert: bool) -> Dictionary:
	var labels: Dictionary = document.get("_measure_labels", {})
	if labels.is_empty():
		var path := Backing.metadata_path(document.path)
		var info: Variant = SongMetadata.decode(_read(path).get_string_from_utf8()) if not path.is_empty() else {}
		if not info is Dictionary: return {}
		labels = {"before": info.get("notation_occurrences"), "after": info.get("notation_occurrences")}
	if labels.after == null: return labels
	if not labels.after is Dictionary: return {}
	var mapped: Variant = shift_occurrences(labels.after, bar, insert, true)
	return {"before": labels.before, "after": mapped} if mapped != null else {}


## Positions use ChartLibrary.notation_key. Change only the written bar,
## keeping beat, staff, voice, language and all other text coordinates.
static func shift_occurrences(by_track: Dictionary, bar: int, insert: bool, strict := false) -> Variant:
	var result := {}
	for id: String in by_track:
		var positions: Variant = by_track[id]
		if not positions is Dictionary:
			if strict: return null
			result[id] = positions
			continue
		var shifted := {}
		for key: String in positions:
			var address: Variant = JSON.parse_string(key)
			var target := key
			if _valid_address(address):
				if not insert and int(address[0]) == bar: continue
				if int(address[0]) >= bar:
					# JSON parsing turns integers into floats.
					for field: int in [0, 1, 2, 3, 6]: address[field] = int(address[field])
					address[0] += 1 if insert else -1
					target = JSON.stringify(address)
			elif strict:
				return null
			if strict and shifted.has(target): return null
			shifted[target] = positions[key]
		result[id] = shifted
	return result


static func _valid_address(value: Variant) -> bool:
	if not value is Array or value.size() != 8: return false
	for field: int in [0, 1, 2, 3, 6]:
		if not Revision._integer(value[field]): return false
	return int(value[0]) >= 0 and value[4] is String and value[5] is String and value[7] is String


static func remap_parts(data: Dictionary, original_ids: Variant, next_ids: Dictionary, measures := {}) -> Dictionary:
	var result := data.duplicate()
	if measures.get("after") != null: result["notation_occurrences"] = measures.after
	for field: String in ["track_translations", "notation_occurrences"]:
		var values: Variant = result.get(field)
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


static func publish(temporary: String, score: String, original_ids: Variant, next_ids: Dictionary, measures := {}) -> String:
	var path := Backing.metadata_path(score)
	if path.is_empty() and measures.get("before") != null: return CHANGED
	if path.is_empty() or (measures.is_empty() and original_ids.size() == next_ids.size()
			and next_ids.keys().all(func(id: String) -> bool: return next_ids[id] == id)):
		return "" if DirAccess.rename_absolute(temporary, score) == OK else WRITE_ERROR
	var before := _read(path)
	var metadata: Variant = JSON.parse_string(before.get_string_from_utf8())
	if not metadata is Dictionary: return "editor.metadata.read_error"
	if not measures.is_empty() and metadata.get("notation_occurrences") != measures.before: return CHANGED
	var adapted := remap_parts(metadata, original_ids, next_ids, measures)
	if adapted == metadata:
		return "" if DirAccess.rename_absolute(temporary, score) == OK else WRITE_ERROR
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()): return WRITE_ERROR
	var after := SongMetadata.encode(adapted).to_utf8_buffer()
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
