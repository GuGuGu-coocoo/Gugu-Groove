extends RefCounted
## Copies written events together with the notation lines wholly inside the selection.

const Lines := preload("res://scripts/score_editor_notation_lines.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const Tuplets := preload("res://scripts/score_editor_tuplets.gd")
const Writer := preload("res://scripts/score_editor_create.gd")
const TONE_MAPS := ["positions", "techniques", "fingers", "accidentals"]
const TONE_FLAGS := ["circle_strings", "courtesy"]


static func links_next(rows: Array[Dictionary], boundary: int) -> bool:
	if boundary <= 0 or boundary >= rows.size(): return false
	var first := rows[boundary - 1]
	for value: Variant in first.get("techniques", {}).values():
		if not Techniques.connection(value).is_empty(): return true
	var destination := int(rows[boundary].get("notation_id", -1))
	for target: Vector2i in first.get("written_lines", {}).get("tie", {}).values():
		if target.x == destination: return true
	return false


static func copy(rows: Array[Dictionary], bounds: Vector2i) -> Array[Dictionary]:
	var phrase: Array[Dictionary] = []
	for index in range(bounds.x, bounds.y + 1):
		var event := rows[index].duplicate(true)
		event.erase("notation_id")
		event.erase("written_lines")
		phrase.append(event)
	remove_departing_connections(phrase[-1])
	for line: Dictionary in Lines.resolved(rows):
		var first: Vector2i = line.first
		var last: Vector2i = line.last
		if first.x < bounds.x or last.x > bounds.y: continue
		Lines.toggle(phrase, line.kind, Vector2i(first.x - bounds.x, first.y), Vector2i(last.x - bounds.x, last.y))
	return phrase


static func remove_departing_connections(event: Dictionary, only_pitch := -1) -> void:
	var markings: Dictionary = event.get("techniques", {})
	for pitch: int in markings.keys():
		if only_pitch >= 0 and pitch != only_pitch: continue
		var connection := Techniques.connection(markings[pitch])
		if connection.is_empty(): continue
		var remaining := Techniques.toggle(markings[pitch], connection)
		if remaining.is_empty(): markings.erase(pitch)
		else: markings[pitch] = remaining
	if markings.is_empty(): event.erase("techniques")


## Edit the copied phrase, never the live document. A hammer/slide is stored
## only on its origin, so identify its destination on the original string.
static func detach_head(rows: Array[Dictionary], index: int, pitch: int, instrument: String, tuning: Array) -> void:
	var head := Vector2i(index, pitch)
	var event := rows[index]
	if event.has("notation_id") or event.has("written_lines"):
		for line: Dictionary in Lines.resolved(rows):
			if line.first == head or line.last == head:
				Lines.toggle(rows, line.kind, line.first, line.last)
	remove_departing_connections(event, pitch)
	if index < 1 or not rows[index - 1].has("techniques"): return
	var previous := rows[index - 1]
	var at := Lines.pitches(event).find(pitch)
	var positions := Writer.draft_fingering(Lines.pitches(event), instrument, tuning, event.get("positions", {}))
	if at not in range(positions.size()): return
	var origins := Lines.pitches(previous)
	var assigned := Writer.draft_fingering(origins, instrument, tuning, previous.get("positions", {}))
	for i in assigned.size():
		if assigned[i].x == positions[at].x: remove_departing_connections(previous, origins[i])


## Inserting time between two beats breaks ties and same-string techniques.
## A phrase slur can span the new beat and keeps both original endpoints.
static func split_boundary(rows: Array[Dictionary], index: int) -> void:
	if not links_next(rows, index): return
	var origin := rows[index - 1].duplicate(true)
	remove_departing_connections(origin)
	var written: Dictionary = origin.get("written_lines", {})
	written.erase("tie")
	if written.is_empty(): origin.erase("written_lines")
	rows[index - 1] = origin


## Drop only lines with a missing endpoint. Slurs spanning the whole cut survive.
static func detach_range(rows: Array[Dictionary], first: int, end: int) -> void:
	if first >= end: return
	if first > 0: remove_departing_connections(rows[first - 1])
	for line: Dictionary in Lines.resolved(rows):
		if (first <= line.first.x and line.first.x < end) or (first <= line.last.x and line.last.x < end):
			Lines.toggle(rows, line.kind, line.first, line.last)


## Keep time, harmony, grouping and other chord members at the original beat.
## Per-head marks travel with the lifted tone. Call detach_head before lifting.
static func take_tone(row: Dictionary, pitch: int) -> Dictionary:
	var remaining := Lines.pitches(row).duplicate()
	remaining.erase(pitch)
	var tone := {"midi": pitch, "beats": row.beats}
	Tuplets.copy_rhythm(row, tone)
	for field in TONE_MAPS:
		if not row.get(field, {}).has(pitch): continue
		tone[field] = {pitch: row[field][pitch]}
		row[field].erase(pitch)
		if row[field].is_empty(): row.erase(field)
	for field in TONE_FLAGS:
		if pitch not in row.get(field, []): continue
		tone[field] = [pitch]
		row[field].erase(pitch)
		if row[field].is_empty(): row.erase(field)
	row.midi = -1 if remaining.is_empty() else remaining[0]
	if remaining.size() > 1: row.pitches = remaining
	else:
		row.erase("pitches")
		row.erase("strum")
	if remaining.is_empty(): row.erase("notation_id")
	return tone


static func add_tone(row: Dictionary, tone: Dictionary) -> bool:
	var pitches := Lines.pitches(row).duplicate()
	if tone.midi in pitches or not is_equal_approx(tone.beats, row.beats): return false
	pitches.append(tone.midi)
	row.pitches = pitches
	for field in TONE_MAPS:
		if not tone.has(field): continue
		if not row.has(field): row[field] = {}
		row[field].merge(tone[field])
	for field in TONE_FLAGS:
		if not tone.has(field): continue
		if not row.has(field): row[field] = []
		row[field].append(tone.midi)
	return true


static func for_insertion(phrase: Array[Dictionary], track: Array[Dictionary]) -> Array[Dictionary]:
	var offset := 0
	for event: Dictionary in track:
		offset = maxi(offset, int(event.get("notation_id", 0)))
		for links: Dictionary in event.get("written_lines", {}).values():
			for address: Vector2i in links.values(): offset = maxi(offset, address.x)
	var result := phrase.duplicate(true)
	for event: Dictionary in result:
		if event.has("notation_id"): event.notation_id = int(event.notation_id) + offset
		for links: Dictionary in event.get("written_lines", {}).values():
			for pitch: int in links:
				var address: Vector2i = links[pitch]
				links[pitch] = Vector2i(address.x + offset, address.y)
	return result


static func can_repeat(rows: Array[Dictionary], bounds: Vector2i) -> bool:
	if bounds.x < 0 or bounds.y < bounds.x or bounds.y >= rows.size(): return false
	for boundary: int in [bounds.x, bounds.y + 1]:
		if Tuplets.crosses(rows, boundary) or _splits_triplet(rows, boundary): return false
	return true


## The quick triplet tool groups consecutive equal values in threes at export.
## Leave an unfinished group editable so a single note can be repeated to fill it.
static func _splits_triplet(rows: Array[Dictionary], at: int) -> bool:
	if at <= 0 or at >= rows.size() or rows[at].has("tuplet_stack"): return false
	var beats := float(rows[at].beats)
	if not Writer.TRIPLET_TYPES.has(roundi(beats * Writer.UNITS_PER_QUARTER)): return false
	var start := at
	while start > 0 and not rows[start - 1].has("tuplet_stack") and rows[start - 1].beats == beats:
		start -= 1
	var offset := (at - start) % 3
	if offset == 0: return false
	var last := at + 2 - offset
	return last < rows.size() and not rows[last].has("tuplet_stack") and rows[last].beats == beats


## Duplicate without altering the clipboard or reusing a previous notation ID.
static func repeat_selection(rows: Array[Dictionary], bounds: Vector2i) -> Array[Dictionary]:
	if not can_repeat(rows, bounds): return []
	return insert_phrase(rows, bounds.y + 1, copy(rows, bounds))


static func insert_phrase(rows: Array[Dictionary], start: int, phrase: Array[Dictionary]) -> Array[Dictionary]:
	if start < 0 or start > rows.size() or phrase.is_empty(): return []
	if Tuplets.crosses(rows, start) or _splits_triplet(rows, start): return []
	var inserted := for_insertion(phrase, rows)
	Tuplets.remap_for_insertion(inserted, rows)
	var result := rows.duplicate()
	split_boundary(result, start)
	return result.slice(0, start) + inserted + result.slice(start)


static func transpose(rows: Array[Dictionary], bounds: Vector2i, semitones: int, max_fret: int,
		instrument: String, tuning: Array) -> Array[Dictionary]:
	var result := rows.duplicate(true)
	var moved_ids := {}
	for index in range(bounds.x, bounds.y + 1):
		var event := _transpose_event(rows[index], semitones, max_fret)
		if event.has("positions") and Writer.draft_fingering(Lines.pitches(event), instrument, tuning, event.positions).is_empty():
			# If a newly open string is occupied, refinger this selected chord.
			event.erase("positions")
		result[index] = event
		if event.has("notation_id"): moved_ids[event.notation_id] = true
	split_boundary(result, bounds.x)
	split_boundary(result, bounds.y + 1)
	for index in range(bounds.x, bounds.y):
		if not result[index].has("techniques"): continue
		_check_transposed_links(rows, result, index, semitones, instrument, tuning)
	for index in rows.size():
		var shift := semitones if index >= bounds.x and index <= bounds.y else 0
		var written: Dictionary = result[index].get("written_lines", {})
		for kind: String in written:
			var mapped := {}
			for pitch: int in written[kind]:
				var address: Vector2i = written[kind][pitch]
				var end_shift := semitones if moved_ids.has(address.x) else 0
				if shift != end_shift: continue
				mapped[pitch + shift] = Vector2i(address.x, address.y + end_shift)
			written[kind] = mapped
		for kind: String in written.keys():
			if written[kind].is_empty(): written.erase(kind)
		if written.is_empty(): result[index].erase("written_lines")
	return result


## Never retarget a hammer to a different member of the next chord just
## because the original member has moved to another string.
static func _check_transposed_links(before: Array[Dictionary], after: Array[Dictionary], index: int,
		delta: int, instrument: String, tuning: Array) -> void:
	var positions := func(event: Dictionary) -> Array[Vector2i]:
		return Writer.draft_fingering(Lines.pitches(event), instrument, tuning, event.get("positions", {}))
	var old: Array = positions.call(before[index])
	var old_next: Array = positions.call(before[index + 1])
	var current: Array = positions.call(after[index])
	var following: Array = positions.call(after[index + 1])
	for i in old.size():
		var pitch := int(Lines.pitches(before[index])[i]) + delta
		var link := Techniques.connection(after[index].get("techniques", {}).get(pitch))
		if link.is_empty(): continue
		var j := old_next.find_custom(func(fret: Vector2i) -> bool: return fret.x == old[i].x)
		if i >= current.size() or j not in range(following.size()) or not Techniques.accepts_connection(link, current[i], following[j]):
			remove_departing_connections(after[index], pitch)


static func _transpose_event(event: Dictionary, semitones: int, max_fret: int) -> Dictionary:
	var result := event.duplicate(true)
	if int(event.midi) < 0: return result
	result.midi = int(event.midi) + semitones
	if event.has("pitches"):
		result.pitches = event.pitches.map(func(pitch: int) -> int: return pitch + semitones)
	for field: String in ["fingers", "techniques"]:
		var values: Dictionary = event.get(field, {})
		if values.is_empty(): continue
		var mapped := {}
		for pitch: int in values: mapped[pitch + semitones] = result[field][pitch]
		result[field] = mapped
	for field: String in ["courtesy", "circle_strings"]:
		if event.has(field): result[field] = event[field].map(func(pitch: int) -> int: return pitch + semitones)
	var positions := {}
	for pitch: int in event.get("positions", {}):
		var position: Vector2i = event.positions[pitch]
		if not position.y + semitones in range(max_fret + 1): continue
		positions[pitch + semitones] = Vector2i(position.x, position.y + semitones)
	if not positions.is_empty(): result.positions = positions
	else: result.erase("positions")
	if posmod(semitones, 12) == 0 and event.has("accidentals"):
		var signs := {}
		for pitch: int in event.accidentals: signs[pitch + semitones] = event.accidentals[pitch]
		result.accidentals = signs
	else:
		result.erase("accidentals")
	return result
