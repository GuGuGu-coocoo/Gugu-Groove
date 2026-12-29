extends RefCounted
## A verified XML footer records which notes differ from the version credited
## to this history identity, including staged pitch and rhythm changes.

const PREFIX := "\n<?gugu-groove-record "
const SUFFIX := "?>\n"
const MAX_FOOTER_BYTES := 1024 * 1024
const CollectionCatalog := preload("res://scripts/collection_catalog.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")


static func find_footer(xml: PackedByteArray) -> int:
	var end := xml.size() - SUFFIX.length()
	if end < PREFIX.length() or xml.slice(end) != SUFFIX.to_ascii_buffer(): return -1
	var lower := maxi(0, xml.size() - MAX_FOOTER_BYTES)
	for offset in range(end - 1, lower - 1, -1):
		if xml[offset] != 10: continue
		return offset if xml.slice(offset, offset + PREFIX.length()) == PREFIX.to_ascii_buffer() else -1
	return -1


static func split(xml: PackedByteArray) -> Dictionary:
	var start := find_footer(xml)
	if start < 0: return {"xml": xml, "found": false}
	var clean := xml.slice(0, start)
	var result := {"xml": clean, "found": true}
	var encoded := xml.slice(start + PREFIX.length(), xml.size() - SUFFIX.length()).get_string_from_ascii()
	if encoded.is_empty() or encoded.length() % 4 != 0 or not RegEx.create_from_string("^[A-Za-z0-9+/]+={0,2}$").search(encoded):
		return result
	var metadata: Variant = JSON.parse_string(Marshalls.base64_to_utf8(encoded))
	if not metadata is Dictionary or metadata.get("sha256") != digest(clean): return result
	var id: String = str(metadata.get("id", ""))
	var total: Variant = metadata.get("notes")
	var pairs: Variant = metadata.get("pitches")
	var rhythms: Variant = metadata.get("rhythms", [])
	var inserts: Variant = metadata.get("inserts", [])
	var bindings: Variant = metadata.get("bindings", [])
	var moves: Variant = metadata.get("moves", [])
	var techniques: Variant = metadata.get("techniques", [])
	var deleted: Variant = metadata.get("deleted", 0)
	if (not valid_id(id) or not _integer(total) or total < 0 or not pairs is Array or not rhythms is Array
			or not inserts is Array or not bindings is Array or not moves is Array or not techniques is Array
			or not _integer(deleted) or deleted < 0 or deleted > total):
		return result
	var current: int = int(total) + inserts.size() - int(deleted)
	var added := {}
	for raw_index: Variant in inserts:
		if not _integer(raw_index) or int(raw_index) not in range(current) or added.has(int(raw_index)): return result
		added[int(raw_index)] = true
	var pitches := {}
	for pair: Variant in pairs:
		if not pair is Array or pair.size() != 2 or not _integer(pair[0]) or not _integer(pair[1]): return result
		var index := int(pair[0])
		var midi := int(pair[1])
		if index not in range(current) or midi not in range(128) or pitches.has(index) or added.has(index): return result
		pitches[index] = midi
	var durations := {}
	for pair: Variant in rhythms:
		if not pair is Array or pair.size() != 2 or not _integer(pair[0]): return result
		var index := int(pair[0])
		var beats: Variant = pair[1]
		if index not in range(current) or durations.has(index) or added.has(index) or not _valid_beats(beats): return result
		durations[index] = float(beats)
	var fingerings := {}
	for pair: Variant in bindings:
		if not pair is Array or pair.size() != 2 or not _integer(pair[0]) or not pair[1] is String: return result
		var index := int(pair[0])
		if index not in range(current) or fingerings.has(index) or added.has(index): return result
		var value: String = pair[1]
		if not value.is_empty() and not RegEx.create_from_string("^[0-9]{1,2}/[0-9]{1,2}$").search(value): return result
		fingerings[index] = value
	var positions := {}
	for pair: Variant in moves:
		if not pair is Array or pair.size() != 2 or not _integer(pair[0]): return result
		var index := int(pair[0])
		var beat: Variant = pair[1]
		if index not in range(current) or positions.has(index) or added.has(index) or not _valid_beats(beat, true): return result
		positions[index] = float(beat)
	var marks := {}
	for pair: Variant in techniques:
		if not pair is Array or pair.size() != 2 or not _integer(pair[0]) or not pair[1] is Array: return result
		var index := int(pair[0])
		if index not in range(current) or marks.has(index) or added.has(index) or not Techniques.valid_set(pair[1]): return result
		marks[index] = pair[1]
	if not valid_history(metadata, change_count({"pitches": pitches, "rhythms": durations, "inserts": added,
			"bindings": fingerings, "moves": positions, "techniques": marks, "deleted": deleted}), int(total)): return result
	result.merge({"track_ledger": metadata.get("track_ledger", {}), "id": id, "total": int(total), "current": current, "pitches": pitches,
		"rhythms": durations, "inserts": added, "bindings": fingerings, "moves": positions,
		"techniques": marks, "deleted": int(deleted)})
	return result


static func attach(xml: PackedByteArray, id: String, total: int, changes: Dictionary, ledger := {}) -> PackedByteArray:
	var metadata := {"id": id, "notes": total, "pitches": _pairs(changes.pitches), "sha256": digest(xml)}
	if not ledger.is_empty(): metadata["track_ledger"] = ledger
	if not changes.rhythms.is_empty(): metadata["rhythms"] = _pairs(changes.rhythms)
	if not changes.bindings.is_empty(): metadata["bindings"] = _pairs(changes.bindings)
	if not changes.moves.is_empty(): metadata["moves"] = _pairs(changes.moves)
	if not changes.get("techniques", {}).is_empty(): metadata["techniques"] = _pairs(changes.techniques)
	if int(changes.deleted) > 0: metadata["deleted"] = changes.deleted
	var added: Dictionary = changes.inserts
	if not added.is_empty():
		var indices := added.keys()
		indices.sort()
		metadata["inserts"] = indices
	var footer := (PREFIX + Marshalls.utf8_to_base64(JSON.stringify(metadata)) + SUFFIX).to_ascii_buffer()
	return xml + footer if footer.size() <= MAX_FOOTER_BYTES else PackedByteArray()


static func _pairs(changes: Dictionary) -> Array[Array]:
	var pairs: Array[Array] = []
	var indices := changes.keys()
	indices.sort()
	for index: int in indices: pairs.append([index, changes[index]])
	return pairs


static func change_count(revision: Dictionary) -> int:
	var changed := {}
	for key: String in ["pitches", "rhythms", "inserts", "bindings", "moves", "techniques"]:
		changed.merge(revision.get(key, {}))
	return changed.size() + int(revision.deleted)


static func valid_reference(reference: Variant) -> bool:
	if not reference is Dictionary or not reference.get("id") is String or not valid_id(reference.id): return false
	if not _valid_beats(reference.get("bpm"), true): return false
	var origins: Variant = reference.get("origins", {})
	if not origins is Dictionary: return false
	for id: Variant in origins.values():
		if not id is String or not valid_id(id): return false
	for field in ["beats", "seconds"]:
		if reference.has(field) and not _valid_beats(reference[field], true): return false
	return reference.get("structure_changed", false) is bool


static func valid_history(metadata: Dictionary, changed: int, total: int) -> bool:
	if inherits(changed, total): return true
	# A larger difference is valid only for a separate performance record.
	var ledger: Variant = metadata.get("track_ledger")
	if not ledger is Dictionary or not ledger.get("baseline") is Dictionary: return false
	var reference: Variant = ledger.get("reference")
	return valid_reference(reference) and reference.id != metadata.id


static func inherits(changed: int, total: int) -> bool:
	# Integer comparison keeps exactly 5% on the inheriting side.
	return changed * 20 <= total


static func digest(bytes: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish().hex_encode()


static func valid_id(id: String) -> bool:
	if id.begins_with("score:"):
		return RegEx.create_from_string("^score:[0-9a-f]{64}$").search(id) != null
	return id.begins_with(CollectionCatalog.ID_PREFIX) and not CollectionCatalog.history_entry(id).is_empty()


static func _integer(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(int(value)) == float(value)


static func _valid_beats(value: Variant, allow_zero := false) -> bool:
	if not (value is int or value is float) or not is_finite(float(value)): return false
	return float(value) >= 0.0 if allow_zero else float(value) > 0.0
