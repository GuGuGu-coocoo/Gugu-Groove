extends RefCounted
## Convert consecutive, equally written attacks in one MusicXML lane into a
## tuplet. Move only the chosen attacks. Rebalance the following silence so
## that directions, other voices and the rest of the part keep their timing.
const Rhythm = preload("res://scripts/score_editor_musicxml_rhythm.gd")
const Tuplets = preload("res://scripts/score_editor_tuplets.gd")


static func selection(reader: Rhythm, notes: Array, first: int, last: int) -> Dictionary:
	if first < 0 or last >= notes.size() or last <= first or last - first + 1 > Tuplets.MAX_NUMBER: return {}
	var origin: Dictionary = reader._notes.get(notes[first]._start, {})
	if origin.is_empty(): return {}
	var bar: Dictionary = origin.bar
	var index := int(origin.index)
	var events: Array = bar.notes
	var lead: Dictionary = events[index]
	var prior := {}
	for offset in range(last - first + 1):
		if index + offset >= events.size(): return {}
		var event: Dictionary = events[index + offset]
		if event.start != notes[first + offset]._start or not event.simple or event.chord or not event.get("pitched", false):
			return {}
		if not event.has("duration") or not event.has("written_type") or not Rhythm._same_lane(lead, event): return {}
		if offset == 0 and not _ordinary_duration(lead): return {}
		if not prior.is_empty() and (event.sibling != prior.sibling + 1 or event.position != prior.position + prior.duration
				or event.duration != lead.duration or event.written_type != lead.written_type or event.dots.size() != lead.dots.size()):
			return {}
		prior = event
	var count := last - first + 1
	if index + count < events.size() and events[index + count].chord: return {}
	return {"available": true, "count": count, "index": index, "bar": bar}


static func plan(reader: Rhythm, notes: Array, first: int, last: int, actual: int, normal: int) -> Dictionary:
	var selected := selection(reader, notes, first, last)
	if selected.is_empty() or actual != selected.count or not Tuplets.ratio_valid(actual, normal): return {}
	var bar: Dictionary = selected.bar
	var index := int(selected.index)
	var events: Array = bar.notes
	var lead: Dictionary = events[index]
	var final: Dictionary = events[index + actual - 1]
	var old_units := int(lead.duration)
	var scale := 1
	while (old_units * normal * scale) % actual != 0: scale += 1
	# MusicXML backup/forward movements cannot span a mid-measure division change.
	if scale > 1 and (not bar.get("voice_resets", []).is_empty() or bar.get("forward_moves", false)): return {}
	var divisions := int(lead.divisions)
	if divisions > 0x7fffffff / scale: return {}
	@warning_ignore("integer_division")
	var new_units := old_units * normal * scale / actual
	var delta := (actual - normal) * old_units
	var patches: Array[Dictionary] = []
	var inserted := {}
	var prefix := str(lead.prefix)
	var number := _unused_bracket(reader._xml.slice(bar.header_at, bar.closing))
	if number < 0: return {}
	if scale > 1:
		inserted[lead.start] = _divisions(prefix, divisions * scale)
		inserted[final.end] = _divisions(prefix, divisions)
	var time := Rhythm._element(prefix, "time-modification", Rhythm._element(prefix, "actual-notes", str(actual))
		+ Rhythm._element(prefix, "normal-notes", str(normal)))
	for offset in actual:
		var event: Dictionary = events[index + offset]
		var note: Dictionary = notes[first + offset]
		var span: Vector2i = event.duration_span
		patches.append(Rhythm._patch(span.x, span.y, str(new_units)))
		var at := int(note.get("_before_accidental", note._position_notations))
		inserted[at] = str(inserted.get(at, "")) + time
		if offset != 0 and offset != actual - 1: continue
		var mark := '<%stuplet type="%s" number="%d" bracket="yes"/>' % [prefix, "start" if offset == 0 else "stop", number]
		var anchor := int(event.get("notation_end", note._position_notations))
		if not event.has("notation_end"): mark = Rhythm._element(prefix, "notations", mark)
		inserted[anchor] = str(inserted.get(anchor, "")) + mark
	if delta > 0:
		var rest := Rhythm._rests(delta, divisions, prefix, lead)
		if rest.is_empty(): return {}
		inserted[final.end] = str(inserted.get(final.end, "")) + rest
	else:
		var rests := Rhythm._rest_run(events, index + actual, -delta)
		if rests.is_empty() or rests[0].sibling != final.sibling + 1 or not Rhythm._same_lane(lead, rests[0]): return {}
		var remaining := Rhythm._rest_units(rests) + delta
		if remaining < 0: return {}
		var tail := Rhythm._rests(remaining, divisions, prefix, lead)
		if remaining > 0 and tail.is_empty(): return {}
		for rest in rests:
			if not _plain_rest_source(reader._xml.slice(rest.start, rest.end)): return {}
			patches.append(Rhythm._patch(rest.start, rest.end, tail if rest == rests[0] else ""))
	for at: int in inserted: patches.append(Rhythm._patch(at, at, inserted[at]))
	return {"patches": patches, "beats": float(new_units) / (divisions * scale)}


static func _ordinary_duration(lead: Dictionary) -> bool:
	var duration := float(lead.duration) / int(lead.divisions)
	var dots := int(lead.dots.size())
	if dots > 3: return false
	var plain := duration / (2.0 - pow(0.5, dots))
	return Rhythm.TYPES.get(plain, "") == lead.written_type and Rhythm._dot("", plain).is_empty()


## Preserve the numbering of any other simultaneous bracket in the measure.
static func _unused_bracket(contents: PackedByteArray) -> int:
	var used := {}
	var parser := XMLParser.new()
	# The measure body can have several top-level entries.
	var wrapper := "<bar>".to_ascii_buffer()
	wrapper.append_array(contents)
	wrapper.append_array("</bar>".to_ascii_buffer())
	if parser.open_buffer(wrapper) != OK: return -1
	while parser.read() == OK:
		if parser.get_node_type() != XMLParser.NODE_ELEMENT: continue
		var name := parser.get_node_name()
		if name.get_slice(":", name.get_slice_count(":") - 1) == "tuplet":
			used[int(parser.get_named_attribute_value("number")) if parser.has_attribute("number") else 1] = true
	for number in range(1, 17):
		if not used.has(number): return number
	return -1


static func _divisions(prefix: String, divisions: int) -> String:
	return Rhythm._element(prefix, "attributes", Rhythm._element(prefix, "divisions", str(divisions)))


## A visually annotated rest may be valid rhythmically. Preserve it verbatim.
static func _plain_rest_source(bytes: PackedByteArray) -> bool:
	var parser := XMLParser.new()
	if parser.open_buffer(bytes) != OK: return false
	while parser.read() == OK:
		if parser.get_node_type() != XMLParser.NODE_ELEMENT: continue
		if parser.get_attribute_count() == 0: continue
		var full_name := parser.get_node_name()
		if full_name.get_slice(":", full_name.get_slice_count(":") - 1) != "rest" \
				or parser.get_attribute_count() != 1 or not parser.has_attribute("measure"): return false
	return true
