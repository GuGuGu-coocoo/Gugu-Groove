extends RefCounted
## Per-part attribution for score revisions. Each format already knows which
## written notes changed. Original part counts also locate deletions after a
## save and reopen without retaining a copy of the entire original score.

const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")


static func _counts(rows: Array, keys: Dictionary) -> Dictionary:
	var counts := {}
	for row: Dictionary in rows:
		var id: String = keys.get(row.part_id, row.part_id)
		counts[id] = int(counts.get(id, 0)) + 1
	return counts


static func _valid(raw: Variant) -> bool:
	if not raw is Dictionary or not raw.get("baseline") is Dictionary or not raw.get("origins", {}) is Dictionary: return false
	for count: Variant in raw.baseline.values():
		if not (count is float or count is int) or count < 0 or count != int(count): return false
	for key: String in raw.get("origins", {}):
		if not raw.baseline.has(key) or not raw.origins[key] is String or not Revision.valid_id(raw.origins[key]): return false
	return true


static func identity(receipt: Dictionary) -> Dictionary:
	if not receipt.has("id"): return {}
	var ledger: Variant = receipt.get("track_ledger")
	var result := {"id": receipt.id}
	if _valid(ledger) and not ledger.get("unknown", false): result["origins"] = ledger.get("origins", {})
	return result


static func open(raw: Variant, rows: Array, inserts: Dictionary, removed: int, keys := {}) -> Dictionary:
	if _valid(raw):
		return {"baseline": raw.baseline, "origins": raw.get("origins", {}), "unknown": bool(raw.get("unknown", false))}
	var counts := _counts(rows, keys)
	for index: int in inserts:
		var key: String = keys.get(rows[index].part_id, rows[index].part_id)
		counts[key] -= 1
	# Legacy receipts recorded only an aggregate number of missing source
	# notes. No surviving part can prove they belonged to another part.
	return {"baseline": counts, "origins": {}, "unknown": removed > 0}


static func for_save(document: Dictionary, changed: Dictionary, old_id: String, rolled: bool, duration_changed: bool, keys := {}) -> Dictionary:
	var ledger: Dictionary = document._track_record_ledger
	if not rolled: return ledger
	var counts := _counts(document.notes, keys)
	var touched := {}
	for index: int in changed:
		var part: String = document.notes[index].part_id
		touched[keys.get(part, part)] = true
	var origins := {}
	if not duration_changed and not ledger.unknown:
		for key: String in counts:
			if not touched.has(key) and counts[key] == ledger.baseline.get(key, -1):
				origins[key] = ledger.origins.get(key, old_id)
	return {"baseline": counts, "origins": origins, "unknown": false}


static func added_rows(revision: Dictionary) -> Dictionary:
	var added := {}
	for index: int in revision:
		if revision[index].is_empty(): added[index] = true
	return added
