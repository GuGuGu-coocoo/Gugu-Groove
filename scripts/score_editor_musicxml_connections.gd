extends RefCounted
## Edits one adjacent, same-string playing technique on an authored XML note.

const Rhythm := preload("res://scripts/score_editor_musicxml_rhythm.gd")
const Clipboard := preload("res://scripts/score_editor_musicxml_measure_clipboard.gd")
const Techniques := preload("res://scripts/score_editor_techniques.gd")
const Guitar := preload("res://scripts/score_editor_musicxml_technique_edit.gd")
const TAGS := {"hammer_on": "hammer-on", "pull_off": "pull-off", "shift_slide": "slide"}
const CONNECTORS := ["hammer-on", "pull-off", "slide", "glissando"]


static func context(document: Dictionary, xml: PackedByteArray, index: int) -> Dictionary:
	var origin: Dictionary = document.notes[index]
	var part: String = origin.part_id
	if not document.has("_guitar_link_index"): document._guitar_link_index = {}
	var cache: Dictionary = document._guitar_link_index
	if not cache.has(part): cache[part] = _part_index(xml, part)
	var source: Dictionary = cache[part]
	var own: Dictionary = source.timing.get(origin._start, {})
	# The last head of a sustained note can lead into a hammer, pull or slide.
	if own.is_empty(): return {}
	var origin_position := _position(origin)
	if origin_position.x < 1: return {}
	var next := -1
	for candidate: Dictionary in document.notes:
		if candidate.part_id != part: continue
		var time: Dictionary = source.timing.get(candidate._start, {})
		if time.is_empty() or time.voice != own.voice or time.staff != own.staff or not is_equal_approx(time.onset, own.end): continue
		if _position(candidate).x != origin_position.x: continue
		if next >= 0: return {}
		next = int(candidate.index)
	var active := ""
	var outgoing: Array = source.starts.get(origin._start, [])
	var original_marks: Array = []
	if not outgoing.is_empty():
		if outgoing.size() != 1 or next < 0: return {}
		var group: Dictionary = outgoing[0]
		var markers: Array = group.marks
		if not group.closed or markers.size() != 2 or markers[1].note_start != document.notes[next]._start: return {}
		if markers.any(func(mark: Dictionary) -> bool: return mark.identified): return {}
		active = "shift_slide" if markers[0].name == "glissando" else str(TAGS.find_key(markers[0].name))
		if active not in TAGS: return {}
		original_marks = markers
	if next < 0: return {}
	var target: Dictionary = document.notes[next]
	var target_position := _position(target)
	var survivors: Array = source.stops.get(target._start, [])
	if survivors.size() > int(not active.is_empty()) or source.incoming_ties.has(target._start): return {}
	var independent := Guitar.read(xml, origin)
	if Techniques.keys(independent.get("marks", [])).any(func(mark: String) -> bool: return Techniques._family(mark) == "outgoing"):
		return {}
	var options: Array[String] = []
	for key: String in TAGS:
		if Techniques.accepts_connection(key, origin_position, target_position): options.append(key)
	if not active.is_empty() and active not in options: options.append(active)
	return {"active": active, "options": options, "target": next, "markers": original_marks, "used": source.used}


static func patches(origin: Dictionary, target: Dictionary, current: Dictionary, technique: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for marker: Dictionary in current.markers:
		result.append(Rhythm._patch(marker.span.x, marker.span.y, ""))
	if technique.is_empty(): return result
	var tag: String = TAGS[technique]
	var numbers: Array = current.used.get(tag, [])
	var number := 1
	while number in numbers and number <= 16: number += 1
	if number > 16: return []
	var count := 0
	for note: Dictionary in [origin, target]:
		var prefix: String = note._prefix
		var direction := "start" if count == 0 else "stop"
		var element := '<%s%s type="%s" number="%d"/>' % [prefix, tag, direction, number]
		if technique in ["hammer_on", "pull_off"]:
			element = Rhythm._element(prefix, "technical", element)
		if not note.has("_notation_end"): element = Rhythm._element(prefix, "notations", element)
		var at := int(note.get("_notation_end", note._position_notations))
		result.append(Rhythm._patch(at, at, element))
		count += 1
	return result


static func _part_index(xml: PackedByteArray, part: String) -> Dictionary:
	var rhythm := Rhythm.new(xml)
	rhythm.scan()
	var bars: Array[Dictionary] = rhythm._measures.filter(func(bar: Dictionary) -> bool: return bar.part == part)
	var links := Clipboard.written_links(xml, bars)
	var result := {"timing": rhythm.notation_timing(part), "starts": {}, "stops": {}, "incoming_ties": {}, "used": {}}
	for group: Dictionary in links.get("groups", []):
		for mark: Dictionary in group.marks:
			if mark.name in ["tie", "tied"] and mark.kind in ["stop", "continue"]:
				result.incoming_ties[mark.note_start] = true
			if mark.name not in CONNECTORS: continue
			var side: Dictionary = result.starts if mark.kind == "start" else result.stops
			if not side.has(mark.note_start): side[mark.note_start] = []
			side[mark.note_start].append(group)
			if not result.used.has(mark.name): result.used[mark.name] = []
			result.used[mark.name].append(int(mark.number) if not mark.number.is_empty() else 1)
	return result


static func _position(note: Dictionary) -> Vector2i:
	var fields: Dictionary = note._elements
	if not fields.has("string") or not fields.has("fret"): return Vector2i(-1, -1)
	var string: String = fields.string.text
	var fret: String = fields.fret.text
	if not string.is_valid_int() or not fret.is_valid_int() or int(string) not in range(1, 13) or int(fret) not in range(37):
		return Vector2i(-1, -1)
	return Vector2i(int(string), int(fret))
