extends RefCounted
## Shared read-only catalogue and record metadata. Importing a chart must not load the editor.

const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const TrackRevision := preload("res://scripts/score_track_revision.gd")
const EXTENSIONS := ["gp3", "gp4", "gp5", "gpx"]
const METADATA_FIELD := "legacy_gp_history"
const MAX_NOTE_ROWS := 150000
const MAX_METADATA_BYTES := 1024 * 1024


static func _track_index(track_id: String) -> int:
	if not track_id.begins_with("gp-track-"): return -1
	var value := track_id.substr(9)
	return value.to_int() if value.is_valid_int() else -1


static func read_record_identity(path: String) -> Dictionary:
	if path.get_extension().to_lower() not in EXTENSIONS: return {}
	var receipt := _receipt(path)
	var identity := TrackRevision.identity(receipt)
	if not identity.is_empty(): identity["track_keys"] = receipt.get("track_keys", {})
	return identity


static func _valid_track_keys(keys: Variant) -> bool:
	if not keys is Dictionary: return false
	var seen := {}
	var identity := RegEx.create_from_string("^(?:gp-track-[0-9]{1,3}|legacy-track:[0-9a-f]{64})$")
	for id: String in keys:
		var key: Variant = keys[id]
		if _track_index(id) < 0 or not key is String or identity.search(key) == null or seen.has(key): return false
		seen[key] = true
	return true


static func _receipt(path: String, sha256 := "", notes := MAX_NOTE_ROWS, expected_total := -1) -> Dictionary:
	var bytes := _read_file(path + ".json", MAX_METADATA_BYTES)
	if bytes.is_empty(): return {}
	var disk: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not disk is Dictionary: return {}
	var metadata: Variant = disk.get(METADATA_FIELD)
	if not metadata is Dictionary or metadata.get("format") != 1 or not metadata.get("revisions") is Array: return {}
	if sha256.is_empty(): sha256 = FileAccess.get_sha256(path)
	if sha256.is_empty(): return {}
	for row: Variant in metadata.revisions:
		if not row is Dictionary or row.get("sha256") != sha256 or not Revision.valid_id(str(row.get("id", ""))) \
				or not Revision._integer(row.get("total")) or not row.get("pitches") is Array: continue
		var total := int(row.total)
		var rhythms: Variant = row.get("rhythms", [])
		if total < 0 or total > MAX_NOTE_ROWS or (expected_total >= 0 and total != expected_total) \
				or not rhythms is Array: continue
		var seen := {}
		for item: Variant in row.pitches:
			if not item is Array or item.size() != 2 or not Revision._integer(item[0]) or not Revision._integer(item[1]):
				return {}
			var index := int(item[0])
			if index not in range(notes) or int(item[1]) not in range(128) or seen.has(index): return {}
			seen[index] = true
		var seen_rhythms := {}
		for item: Variant in rhythms:
			if not item is Array or item.size() != 2 or not Revision._integer(item[0]) or not (item[1] is int or item[1] is float):
				return {}
			var index := int(item[0])
			var beats := float(item[1])
			if index not in range(notes) or beats <= 0.0 or beats > 8.0 or not is_finite(beats) or seen_rhythms.has(index): return {}
			seen_rhythms[index] = true
		var changes: Variant = row.get("note_structure", {})
		var baseline: Variant = row.get("baseline_total", total)
		if not Revision._integer(baseline) or int(baseline) < 0 or int(baseline) > MAX_NOTE_ROWS or not changes is Dictionary: continue
		if not Revision.valid_history(row, seen.merged(seen_rhythms).size() + changes.size(), int(baseline)): continue
		if not _valid_stable_changes(changes): continue
		if not _valid_track_keys(row.get("track_keys", {})): continue
		return row
	return {}


static func _valid_stable_changes(changes: Dictionary) -> bool:
	var identities := RegEx.create_from_string("^(?:gp-track-[0-9]{1,3}|legacy-track:[0-9a-f]{64})(/[0-9]{1,4}){5}$")
	for key: String in changes:
		if identities.search(key) == null: return false
		var signature: Variant = changes[key]
		if not signature is Array: return false
		if signature.is_empty(): continue
		# Grace notes can occupy a written slot with zero display duration.
		if signature.size() not in [2, 3, 4] or not Revision._integer(signature[0]) or int(signature[0]) not in range(128) \
				or not (signature[1] is float or signature[1] is int) or not is_finite(signature[1]) \
				or float(signature[1]) < 0.0 or float(signature[1]) > 8.0:
			return false
		if signature.size() >= 3 and (not signature[2] is String or str(signature[2]).length() != 64): return false
		if signature.size() == 4 and (typeof(signature[3]) not in [TYPE_INT, TYPE_FLOAT] \
				or not is_finite(signature[3]) or float(signature[3]) < 0.0): return false
	return true


static func _read_file(path: String, limit: int) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	return PackedByteArray() if file == null or file.get_length() > limit else file.get_buffer(file.get_length())
