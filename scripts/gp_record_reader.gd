extends RefCounted
## Shared read-only catalogue and record metadata. Importing a chart must not load the editor.

const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")
const GPIF := "Content/score.gpif"
const TrackRevision := preload("res://scripts/score_track_revision.gd")
const HISTORY_MEMBER := "Content/GuguGrooveRecord.json"
const TRACK_ID_MEMBER := "Content/GuguGrooveTracks.json"
const MAX_SOURCE := 32 * 1024 * 1024
const MAX_CONTENT := 64 * 1024 * 1024
const MAX_ENTRIES := 256
const MAX_NOTES := 150000


static func read_audio_timeline(path: String) -> Dictionary:
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return {}
	var result := {}
	if reader.file_exists(AudioTimeline.MEMBER):
		var names := reader.get_files()
		var sizes := _zip_entry_sizes(ProjectSettings.globalize_path(path))
		var index := names.find(AudioTimeline.MEMBER)
		var score := names.find("Content/score.gpif")
		if index >= 0 and score >= 0 and sizes.size() == names.size() and sizes[index] <= AudioTimeline.MAX_BYTES and sizes[score] <= 16777216:
			result = AudioTimeline.decode(reader.read_file(AudioTimeline.MEMBER), reader.read_file(names[score]))
	reader.close()
	return result


static func read_track_record_keys(path: String) -> Dictionary:
	if path.get_extension().to_lower() != "gp": return {}
	var absolute := ProjectSettings.globalize_path(path)
	var sizes := _zip_entry_sizes(absolute)
	if sizes.is_empty(): return {}
	var reader := ZIPReader.new()
	if reader.open(absolute) != OK: return {}
	var names := reader.get_files()
	var track_index := names.find(TRACK_ID_MEMBER)
	var xml_index := names.find(GPIF)
	if (names.size() != sizes.size() or track_index < 0 or xml_index < 0 or names.rfind(GPIF) != xml_index
			or names.rfind(TRACK_ID_MEMBER) != track_index or sizes[track_index] > Revision.MAX_FOOTER_BYTES):
		reader.close()
		return {}
	var xml := reader.read_file(GPIF, true)
	var bytes := reader.read_file(TRACK_ID_MEMBER, true)
	reader.close()
	if xml.size() != sizes[xml_index] or bytes.size() != sizes[track_index]: return {}
	return _decode_track_keys(bytes, xml)


static func _decode_track_keys(bytes: PackedByteArray, xml: PackedByteArray) -> Dictionary:
	if bytes.is_empty() or bytes.size() > Revision.MAX_FOOTER_BYTES: return {}
	var metadata: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if (not metadata is Dictionary or metadata.get("sha256") != Revision.digest(xml)
			or not metadata.get("keys") is Dictionary or metadata.keys.size() > 256): return {}
	var pattern := RegEx.create_from_string("^(gp-track-[0-9]+|gp-editor-track:[0-9a-f]{64})$")
	var keys: Dictionary = metadata.keys
	var used := {}
	for slot in keys.size():
		var value: Variant = keys.get("gp-track-%d" % slot)
		if not value is String or not pattern.search(value) or used.has(value): return {}
		used[value] = true
	return keys


static func read_record_identity(path: String) -> Dictionary:
	if path.get_extension().to_lower() != "gp": return {}
	var absolute := ProjectSettings.globalize_path(path)
	var sizes := _zip_entry_sizes(absolute)
	if sizes.is_empty(): return {}
	var reader := ZIPReader.new()
	if reader.open(absolute) != OK: return {}
	var names := reader.get_files()
	var manifest_index := names.find(HISTORY_MEMBER)
	if manifest_index < 0:
		reader.close()
		return {}
	var xml_index := names.find(GPIF)
	var revision := {}
	if names.size() == sizes.size() and xml_index >= 0 and names.rfind(GPIF) == xml_index and names.rfind(HISTORY_MEMBER) == manifest_index and sizes[manifest_index] <= Revision.MAX_FOOTER_BYTES:
		var xml := reader.read_file(GPIF, true)
		var manifest := reader.read_file(HISTORY_MEMBER, true)
		if xml.size() == sizes[xml_index] and manifest.size() == sizes[manifest_index]:
			revision = _decode_history(manifest, xml)
	reader.close()
	if revision.has("id"): return TrackRevision.identity(revision)
	# Invalid metadata cannot restore an identity from an earlier score.
	var source := _read_source(absolute)
	return {"id": "score:" + Revision.digest(source)} if not source.is_empty() else {}


static func _decode_history(bytes: PackedByteArray, xml: PackedByteArray) -> Dictionary:
	if bytes.is_empty() or bytes.size() > Revision.MAX_FOOTER_BYTES: return {}
	var metadata: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not metadata is Dictionary or metadata.get("sha256") != Revision.digest(xml): return {}
	var id := str(metadata.get("id", ""))
	var total: Variant = metadata.get("notes")
	if not Revision.valid_id(id) or not Revision._integer(total) or int(total) < 0 or int(total) > MAX_NOTES: return {}
	if metadata.has("changed"):
		var structure := _decode_structure_history(metadata, int(total))
		if not structure.is_empty(): structure.merge({"id": id, "total": int(total), "track_ledger": metadata.get("track_ledger", {})})
		return structure
	var pairs: Variant = metadata.get("pitches")
	if not pairs is Array or not Revision.inherits(pairs.size(), int(total)):
		return {}
	var pitches := {}
	for pair: Variant in pairs:
		if not pair is Array or pair.size() != 2 or not Revision._integer(pair[0]) or not Revision._integer(pair[1]): return {}
		var index := int(pair[0])
		var midi := int(pair[1])
		if index < 0 or index >= int(total) or midi < 0 or midi > 127 or pitches.has(index): return {}
		pitches[index] = midi
	return {"id": id, "total": int(total), "pitches": pitches}


static func _decode_structure_history(metadata: Dictionary, total: int) -> Dictionary:
	var count: Variant = metadata.get("baseline")
	var removed: Variant = metadata.get("removed")
	var changes: Variant = metadata.changed
	if not Revision._integer(count) or int(count) < 0 or int(count) > MAX_NOTES or not Revision._integer(removed) \
			or int(removed) < 0 or not changes is Array or not Revision.valid_history(metadata, changes.size() + int(removed), int(count)):
		return {}
	var result := {}
	var added := 0
	for pair: Variant in changes:
		if not pair is Array or pair.size() != 2 or not Revision._integer(pair[0]) or not pair[1] is Array: return {}
		var index := int(pair[0])
		if index not in range(total) or result.has(index): return {}
		var note: Array = pair[1]
		if note.is_empty(): added += 1
		elif note.size() not in [2, 3, 4, 5, 6] or not Revision._integer(note[0]) or int(note[0]) not in range(128) \
				or not (note[1] is float or note[1] is int) or not is_finite(float(note[1])) or float(note[1]) < 0.0:
			return {}
		elif note.size() >= 3 and (not Revision._integer(note[2]) or int(note[2]) < -1): return {}
		elif note.size() >= 4 and (not note[3] is Array or not Techniques.valid_set(note[3])): return {}
		elif note.size() >= 5 and not _valid_written_timing(note[4]): return {}
		elif note.size() == 6 and (not note[5] is String or (not note[5].is_empty() and not Revision.valid_id("score:" + note[5]))):
			return {}
		result[index] = note
	if total != int(count) - int(removed) + added: return {}
	return {"changed": result, "baseline_total": int(count), "removed": int(removed)}


static func _valid_written_timing(timing: Variant) -> bool:
	if not timing is Array or timing.size() != 3: return false
	return timing.all(func(tick: Variant) -> bool: return Revision._integer(tick) and int(tick) >= -1)


static func _read_source(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_SOURCE: return PackedByteArray()
	return file.get_buffer(file.get_length())


static func _zip_entry_sizes(path: String) -> PackedInt64Array:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 22 or file.get_length() > MAX_SOURCE: return []
	var tail_offset := maxi(0, file.get_length() - 65557)
	file.seek(tail_offset)
	var tail := file.get_buffer(file.get_length() - tail_offset)
	var end := tail.size() - 22
	while end >= 0:
		if tail.decode_u32(end) == 0x06054b50 and end + 22 + tail.decode_u16(end + 20) == tail.size(): break
		end -= 1
	if end < 0 or tail.decode_u32(end + 4) != 0: return []
	var count := tail.decode_u16(end + 10)
	if count < 1 or count > MAX_ENTRIES or count != tail.decode_u16(end + 8): return []
	var offset := tail.decode_u32(end + 16)
	var central_end := offset + tail.decode_u32(end + 12)
	if central_end > tail_offset + end: return []
	file.seek(offset)
	var sizes := PackedInt64Array()
	var total := 0
	for index in count:
		if file.get_position() + 46 > central_end: return []
		var header := file.get_buffer(46)
		if header.decode_u32(0) != 0x02014b50 or header.decode_u16(8) & 1 or header.decode_u16(10) not in [0, 8]: return []
		var uncompressed := header.decode_u32(24)
		var next := file.get_position() + header.decode_u16(28) + header.decode_u16(30) + header.decode_u16(32)
		total += uncompressed
		if next > central_end or total > MAX_CONTENT: return []
		file.seek(next)
		sizes.append(uncompressed)
	return sizes
