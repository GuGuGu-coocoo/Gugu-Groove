extends RefCounted
## Stores the same revision facts as MusicXML in one ancillary SMF chunk.
## Track payloads are independent, so the chunk can follow the last MTrk.

const Revision = preload("res://scripts/score_editor_musicxml_revision.gd")
const TrackLayout := preload("res://scripts/score_editor_midi_tracks.gd")
const TrackRevision := preload("res://scripts/score_track_revision.gd")
const CHUNK := "GGHR"
const LOCATOR_V1 := "GGV1"
const LOCATOR_V2 := "GGV2"
const LOCATOR_V3 := "GGV3"
const MAX_CHUNK_BYTES := 1024 * 1024
const MAX_MIDI_BYTES := 16 * 1024 * 1024
const HEADER_SIZE := 8
const LOCATOR_SIZE := 8
const HASH_SIZE := 32
const NOTE_ENTRY_V1 := 5
const NOTE_ENTRY_V2 := 21
const ADDED := 255


static func read_history_id(path: String) -> String:
	return str(read_record_identity(path).get("id", ""))


static func read_record_identity(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_MIDI_BYTES or file.get_length() < LOCATOR_SIZE: return {}
	file.seek(file.get_length() - LOCATOR_SIZE)
	if _payload_size(file.get_buffer(LOCATOR_SIZE)) < 0: return {}
	file.seek(0)
	var input := file.get_buffer(file.get_length())
	var receipt := split(input)
	if not receipt.found: return {}
	if not receipt.has("id"): return {"id": "score:" + Revision.digest(input)}
	var identity := TrackRevision.identity(receipt)
	identity["track_keys"] = TrackLayout.stored_keys(receipt.get("track_ledger"))
	return identity


static func split(input: PackedByteArray) -> Dictionary:
	var result := {"music": input, "found": false}
	if input.size() < HEADER_SIZE + LOCATOR_SIZE: return result
	var end := input.size() - LOCATOR_SIZE
	var length := _payload_size(input.slice(end))
	var start := end - length - HEADER_SIZE
	if length < 0 or start < 14 or input.slice(start, start + 4) != CHUNK.to_ascii_buffer() \
			or _read_be(input, start + 4, 4) != length + LOCATOR_SIZE: return result
	var original := input.slice(0, start)
	result = {"music": original, "found": true}
	var at := start + HEADER_SIZE
	if input.slice(at, at + HASH_SIZE).hex_encode() != Revision.digest(original): return result
	at += HASH_SIZE
	var id_size := int(input[at])
	at += 1
	if id_size == 0 or at + id_size + 4 > end: return result
	var id := input.slice(at, at + id_size).get_string_from_ascii()
	if not Revision.valid_id(id): return result
	at += id_size
	var total := _read_be(input, at, 4)
	at += 4
	var version := input.slice(end + 4).get_string_from_ascii()
	if version in [LOCATOR_V2, LOCATOR_V3]:
		if version == LOCATOR_V3:
			if at + 4 > end: return result
			var size := _read_be(input, at, 4)
			if size <= 0 or at + 4 + size > end: return result
			var ledger: Variant = JSON.parse_string(input.slice(at + 4, at + 4 + size).get_string_from_utf8())
			if not ledger is Dictionary: return result
			result["track_ledger"] = ledger
			at += 4 + size
		var changes := _read_structural(input, at, end, total, {"id": id, "track_ledger": result.get("track_ledger")})
		if changes.is_empty(): return result
		result.merge(changes)
		result["id"] = id
		return result
	var entries := end - at
	@warning_ignore("integer_division")
	if total < 1 or entries % NOTE_ENTRY_V1 != 0 or not Revision.inherits(entries / NOTE_ENTRY_V1, total): return result
	var pitches := {}
	while at < end:
		var index := _read_be(input, at, 4)
		var pitch := int(input[at + 4])
		if index >= total or pitch > 127 or pitches.has(index): return result
		pitches[index] = pitch
		at += NOTE_ENTRY_V1
	result.merge({"id": id, "total": total, "pitches": pitches})
	return result


static func _read_structural(input: PackedByteArray, at: int, end: int, total: int, metadata: Dictionary) -> Dictionary:
	if end - at < 8 or (end - at - 8) % NOTE_ENTRY_V2 != 0: return {}
	var baseline_total := _read_be(input, at, 4)
	var removed := _read_be(input, at + 4, 4)
	at += 8
	var added := 0
	var notes := {}
	while at < end:
		var index := _read_be(input, at, 4)
		var pitch := int(input[at + 4])
		var tick := _read_be(input, at + 5, 8)
		var end_tick := _read_be(input, at + 13, 8)
		if index >= total or notes.has(index): return {}
		if pitch == ADDED and tick == 0 and end_tick == 0:
			notes[index] = []
			added += 1
		elif pitch < 128 and tick >= 0 and end_tick > tick: notes[index] = [pitch, tick, end_tick]
		else: return {}
		at += NOTE_ENTRY_V2
	if total != baseline_total - removed + added: return {}
	if not (notes.is_empty() and removed == 0) and not Revision.valid_history(metadata, notes.size() + removed, baseline_total): return {}
	return {"total": total, "baseline_total": baseline_total, "removed": removed, "notes": notes}


static func attach(music: PackedByteArray, id: String, total: int, notes: Dictionary,
		baseline_total: int, removed: int, ledger := {}) -> PackedByteArray:
	var id_bytes := id.to_ascii_buffer()
	if id_bytes.size() > 255: return PackedByteArray()
	var payload := Revision.digest(music).hex_decode() + PackedByteArray([id_bytes.size()]) + id_bytes + _be32(total)
	if not ledger.is_empty():
		var bytes := JSON.stringify(ledger).to_utf8_buffer()
		payload.append_array(_be32(bytes.size()) + bytes)
	payload.append_array(_be32(baseline_total) + _be32(removed))
	var indices := notes.keys()
	indices.sort()
	for index: int in indices:
		var baseline: Array = notes[index]
		payload.append_array(_be32(index))
		if baseline.is_empty():
			payload.append(ADDED)
			payload.append_array(_be64(0) + _be64(0))
		else:
			payload.append(baseline[0])
			payload.append_array(_be64(baseline[1]) + _be64(baseline[2]))
	if payload.size() > MAX_CHUNK_BYTES: return PackedByteArray()
	var result := CHUNK.to_ascii_buffer() + _be32(payload.size() + LOCATOR_SIZE) + payload
	result.append_array(_be32(payload.size()) + (LOCATOR_V2 if ledger.is_empty() else LOCATOR_V3).to_ascii_buffer())
	return music + result


static func refresh(previous: PackedByteArray, updated: PackedByteArray) -> PackedByteArray:
	if previous.size() < LOCATOR_SIZE or _payload_size(previous.slice(-LOCATOR_SIZE)) < 0: return updated
	var receipt := split(previous)
	if not receipt.has("id"): return updated
	var written := split(updated)
	if not written.found: return updated
	if receipt.has("notes"):
		return attach(written.music, receipt.id, receipt.total, receipt.notes, receipt.baseline_total, receipt.removed, receipt.get("track_ledger", {}))
	return _attach_legacy(written.music, receipt.id, receipt.total, receipt.pitches)


static func _attach_legacy(music: PackedByteArray, id: String, total: int, pitches: Dictionary) -> PackedByteArray:
	var id_bytes := id.to_ascii_buffer()
	var payload := Revision.digest(music).hex_decode() + PackedByteArray([id_bytes.size()]) + id_bytes + _be32(total)
	var indices := pitches.keys()
	indices.sort()
	for index: int in indices: payload.append_array(_be32(index) + PackedByteArray([pitches[index]]))
	return music + CHUNK.to_ascii_buffer() + _be32(payload.size() + LOCATOR_SIZE) + payload \
		+ _be32(payload.size()) + LOCATOR_V1.to_ascii_buffer()


static func _payload_size(locator: PackedByteArray) -> int:
	if locator.size() != LOCATOR_SIZE or locator.slice(4).get_string_from_ascii() not in [LOCATOR_V1, LOCATOR_V2, LOCATOR_V3]: return -1
	var size := _read_be(locator, 0, 4)
	return size if size >= HASH_SIZE + 1 + 4 and size <= MAX_CHUNK_BYTES else -1


static func _be32(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 24) & 255, (value >> 16) & 255, (value >> 8) & 255, value & 255])


static func _be64(value: int) -> PackedByteArray:
	return _be32(value >> 32) + _be32(value & 0xffffffff)


static func _read_be(bytes: PackedByteArray, offset: int, count: int) -> int:
	var value := 0
	for index in count: value = (value << 8) | bytes[offset + index]
	return value
