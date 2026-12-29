extends RefCounted
## Per-part attribution for score revisions. Each format already knows which
## written notes changed. Original part counts also locate deletions after a
## save and reopen without retaining a copy of the entire original score.

const Revision := preload("res://scripts/score_editor_musicxml_revision.gd")
const AudioTimeline := preload("res://scripts/score_audio_timeline.gd")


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
	if ledger is Dictionary and AudioTimeline.valid(ledger.get("audio_timeline")): result["audio_timeline"] = ledger.audio_timeline
	if _valid(ledger) and not ledger.get("unknown", false): result["origins"] = ledger.get("origins", {})
	return result


static func open(raw: Variant, rows: Array, inserts: Dictionary, removed: int, keys := {}) -> Dictionary:
	if _valid(raw):
		var ledger := {"baseline": raw.baseline, "origins": raw.get("origins", {}), "unknown": bool(raw.get("unknown", false))}
		if AudioTimeline.valid(raw.get("audio_timeline")): ledger["audio_timeline"] = raw.audio_timeline
		var reference: Variant = raw.get("reference")
		if Revision.valid_reference(reference): ledger["reference"] = reference
		return ledger
	var counts := _counts(rows, keys)
	for index: int in inserts:
		var key: String = keys.get(rows[index].part_id, rows[index].part_id)
		counts[key] -= 1
	# Legacy receipts recorded only an aggregate number of missing source
	# notes. No surviving part can prove they belonged to another part.
	return {"baseline": counts, "origins": {}, "unknown": removed > 0}


## The imported identity and duration survive a change of record ID. Each
## writer keeps its own sparse note differences against this same reference.
static func begin(document: Dictionary) -> void:
	var ledger: Dictionary = document._track_record_ledger
	if ledger.has("reference"): return
	var reference := {"bpm": float(document.bpm)}
	if not ledger.origins.is_empty(): reference["origins"] = ledger.origins.duplicate()
	if document.has("_length_beats"): reference["beats"] = document._length_beats
	ledger["reference"] = reference


static func duration_changed(document: Dictionary, changed_structure: bool) -> bool:
	var reference: Dictionary = document.get("_track_record_ledger", {}).get("reference", {})
	if reference.is_empty(): return changed_structure
	if not is_equal_approx(float(document.bpm), float(reference.bpm)): return true
	if reference.has("beats"): return not is_equal_approx(float(document._length_beats), float(reference.beats))
	return changed_structure or bool(reference.get("structure_changed", false))


static func compare_timeline(document: Dictionary, original: float, current: float) -> bool:
	# The backing describes the latest file after reopening. Pin its original
	# duration on the first structural edit so restoring a repeat can undo it.
	var ledger: Dictionary = document._track_record_ledger.duplicate(true)
	var reference: Dictionary = ledger.reference
	if not reference.has("seconds"): reference["seconds"] = original
	reference["structure_changed"] = not is_equal_approx(float(reference.seconds), current)
	document["_track_record_ledger"] = ledger
	return reference.structure_changed


static func for_save(document: Dictionary, changed: Dictionary, old_id: String, rolled: bool, duration_changed: bool, keys := {}) -> Dictionary:
	var ledger: Dictionary = document._track_record_ledger.duplicate(true)
	var reference: Dictionary = ledger.reference
	if not reference.has("id"): reference["id"] = old_id
	if duration_changed and is_equal_approx(float(document.bpm), float(reference.bpm)) \
			and not reference.has("beats"):
		reference["structure_changed"] = true
	if not rolled:
		ledger["origins"] = reference.get("origins", {})
		return ledger
	var counts := _counts(document.notes, keys)
	var touched := {}
	for index: int in changed:
		var part: String = document.notes[index].part_id
		touched[keys.get(part, part)] = true
	var origins := {}
	if not duration_changed and not ledger.unknown:
		for key: String in counts:
			if not touched.has(key) and counts[key] == ledger.baseline.get(key, -1):
				origins[key] = reference.get("origins", {}).get(key, reference.id)
	ledger["origins"] = origins
	return ledger


static func record_id(ledger: Dictionary, inherit: bool, content_hash: String) -> String:
	var initial: String = ledger.reference.id
	if inherit: return initial
	return "score:" + ("gugu-groove-revision\n" + initial + "\n" + content_hash).sha256_text()


static func added_rows(revision: Dictionary) -> Dictionary:
	var added := {}
	for index: int in revision:
		if revision[index].is_empty(): added[index] = true
	return added
