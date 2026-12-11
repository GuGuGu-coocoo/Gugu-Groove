extends RefCounted
## Copies written events together with the notation lines wholly inside the selection.

const Lines := preload("res://scripts/score_editor_notation_lines.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")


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


static func remove_departing_connections(event: Dictionary) -> void:
	var markings: Dictionary = event.get("techniques", {})
	for pitch: int in markings.keys():
		var connection := Techniques.connection(markings[pitch])
		if connection.is_empty(): continue
		var remaining := Techniques.toggle(markings[pitch], connection)
		if remaining.is_empty(): markings.erase(pitch)
		else: markings[pitch] = remaining
	if markings.is_empty(): event.erase("techniques")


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


static func transpose(rows: Array[Dictionary], bounds: Vector2i, semitones: int, max_fret: int) -> Array[Dictionary]:
	var result := rows.duplicate(true)
	var moved_ids := {}
	for index in range(bounds.x, bounds.y + 1):
		var event := _transpose_event(rows[index], semitones, max_fret)
		if event.is_empty(): return []
		result[index] = event
		if event.has("notation_id"): moved_ids[event.notation_id] = true
	for line: Dictionary in Lines.resolved(rows):
		if line.kind != "tie": continue
		var first: Vector2i = line.first
		var last: Vector2i = line.last
		if (first.x in range(bounds.x, bounds.y + 1)) != (last.x in range(bounds.x, bounds.y + 1)): return []
	for index in rows.size():
		var shift := semitones if index >= bounds.x and index <= bounds.y else 0
		var written: Dictionary = result[index].get("written_lines", {})
		for kind: String in written:
			var mapped := {}
			for pitch: int in written[kind]:
				var address: Vector2i = written[kind][pitch]
				var end_shift := semitones if moved_ids.has(address.x) else 0
				mapped[pitch + shift] = Vector2i(address.x, address.y + end_shift)
			written[kind] = mapped
	return result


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
		if not position.y + semitones in range(max_fret + 1): return {}
		positions[pitch + semitones] = Vector2i(position.x, position.y + semitones)
	if not positions.is_empty(): result.positions = positions
	if posmod(semitones, 12) == 0 and event.has("accidentals"):
		var signs := {}
		for pitch: int in event.accidentals: signs[pitch + semitones] = event.accidentals[pitch]
		result.accidentals = signs
	else:
		result.erase("accidentals")
	return result
