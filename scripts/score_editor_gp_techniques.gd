extends RefCounted
## Edits independent, representable marks within a single written GPIF note.

const Techniques := preload("res://scripts/score_editor_techniques.gd")
const SLIDE_FLAGS := {"slide_in_from_below": 16, "slide_in_from_above": 32, "slide_out_up": 8, "slide_out_down": 4}
const BEND_FIELDS := ["BendOriginOffset", "BendOriginValue", "BendMiddleOffset1", "BendMiddleOffset2",
	"BendMiddleValue", "BendDestinationOffset", "BendDestinationValue"]
const HARMONIC_TYPES := ["Natural", "Artificial", "Pinch", "Tap", "Semi", "Feedback"]
const LINKED_SLIDES := {"shift_slide": 1, "legato_slide": 2}


static func read(source: PackedByteArray, record: Dictionary) -> Dictionary:
	var first := int(record.begin)
	var parser := XMLParser.new()
	if parser.open_buffer(source.slice(first, record.end)) != OK: return {}
	var state := {"marks": [], "spans": {}, "bends": {}, "harmonic": {}, "linked": false, "editable": true,
		"unavailable": [], "curve_editable": true}
	var stack: Array[Dictionary] = []
	var result := parser.read()
	while result == OK:
		var at := first + parser.get_node_offset()
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := parser.get_node_name()
				var property := parser.get_named_attribute_value_safe("name") if name == "Property" else ""
				var field := {"name": name, "property": property, "start": at, "text": "", "children": {}}
				if name == "Tie":
					field["origin"] = parser.get_named_attribute_value_safe("origin")
					field["destination"] = parser.get_named_attribute_value_safe("destination")
					field["simple_tie"] = parser.is_empty() and parser.get_attribute_count() == 2
				stack.append(field)
				if parser.is_empty(): _close(stack, state, _tag_end(source, at), at)
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if not stack.is_empty(): stack[-1].text += parser.get_node_data()
			XMLParser.NODE_ELEMENT_END:
				_close(stack, state, _tag_end(source, at), at)
		result = parser.read()
	if result != ERR_FILE_EOF or not state.has("properties_end"): return {}
	if state.spans.has("bend") or not state.bends.is_empty():
		var bend := _bend_key(state.bends)
		if bend.is_empty() and state.spans.has("bend_enable") and valid_curve(state.bends):
			state["custom_bend"] = true
		elif bend.is_empty():
			state.curve_editable = false
			state.unavailable.append_array(Techniques.BENDS)
		elif state.spans.has("bend"): state.marks.append(bend)
		else: state.editable = false
	var harmonic: Dictionary = state.harmonic
	state["harmonic_editable"] = harmonic.is_empty() or valid_harmonic(harmonic) or harmonic.get("HarmonicType") == "NoHarmonic"
	if harmonic.get("HarmonicType") == "NoHarmonic": harmonic.clear()
	if not harmonic.is_empty():
		var fret := float(harmonic.get("HarmonicFret", 0.0))
		if harmonic.get("HarmonicType") == "Natural" and fret == int(fret) and int(fret) in Techniques.HARMONIC_FRETS:
			state.marks.append("natural_harmonic")
		else:
			state["protected_harmonic"] = true
	state.marks.sort()
	if not Techniques.valid_set(state.marks): state.editable = false
	return state


static func _close(stack: Array[Dictionary], state: Dictionary, end: int, close_at: int) -> void:
	var field: Dictionary = stack.pop_back()
	if stack.is_empty():
		state["note_end"] = close_at
		return
	var parent: Dictionary = stack[-1]
	var name: String = field.name
	var text := str(field.text).strip_edges()
	var span := Vector2i(int(field.start), end)
	if parent.name == "Property": parent.children[name] = text
	if parent.name == "Note":
		match name:
			"Properties": state["properties_end"] = close_at
			"LetRing": _mark(state, "let_ring", span)
			"Vibrato":
				if text == "Slight": _mark(state, "vibrato", span)
				else: state.unavailable.append("vibrato")
			"Tie":
				state.linked = true
				state["tie"] = true
				state["link_out"] = field.get("origin", "") != "false"
				state["link_in"] = field.get("destination", "") != "false"
				if field.get("simple_tie", false) and field.get("origin") in ["true", "false"] \
						and field.get("destination") in ["true", "false"]:
					_add_span(state, "tie", span)
	if parent.name != "Properties" or name != "Property": return
	var key: String = field.property
	match key:
		"PalmMuted":
			if field.children.has("Enable"): _mark(state, "palm_mute", span)
			else: state.editable = false
		"Slide":
			var value: String = field.children.get("Flags", "")
			if state.spans.has("slide") or not value.is_valid_int() or int(value) <= 0:
				state.linked = true
				state["link_out"] = true
				state.editable = false
			else:
				state.spans["slide"] = [span]
				state["slide_flags"] = int(value)
				if (int(value) & ~60) != 0:
					state.linked = true
					state["link_out"] = (int(value) & 3) != 0
					if int(value) & 3: state.unavailable.append_array(Techniques.SLIDE_OUTS.keys())
				for technique: String in SLIDE_FLAGS:
					if int(value) & int(SLIDE_FLAGS[technique]): state.marks.append(technique)
		"HopoOrigin", "HopoDestination":
			state.linked = true
			state["link_out" if key == "HopoOrigin" else "link_in"] = true
			if key == "HopoOrigin": state.unavailable.append_array(Techniques.SLIDE_OUTS.keys())
			if field.children.has("Enable"): _add_span(state, key, span)
		"HarmonicType", "HarmonicFret":
			if state.harmonic.has(key): state.editable = false
			else:
				var value: String = field.children.get("HType" if key == "HarmonicType" else "HFret", "")
				if value.is_empty() or (key == "HarmonicFret" and not value.is_valid_float()): state.editable = false
				else:
					if key == "HarmonicType":
						for native: String in HARMONIC_TYPES + ["NoHarmonic"]:
							if native.to_lower() == value.to_lower():
								value = native
								break
					state.harmonic[key] = value
				_add_span(state, "harmonic", span)
		"LeftHandTapped", "Muted":
			state.editable = false
		"Bended":
			if state.spans.has("bend_enable") or not field.children.has("Enable"): state.editable = false
			state.spans["bend_enable"] = [span]
			_add_span(state, "bend", span)
		_:
			if key in BEND_FIELDS:
				var value: String = field.children.get("Float", "")
				if not value.is_valid_float() or state.bends.has(key): state.editable = false
				else: state.bends[key] = float(value)
				_add_span(state, "bend", span)


static func _mark(state: Dictionary, mark: String, span: Vector2i) -> void:
	state.marks.append(mark)
	_add_span(state, mark, span)


static func _add_span(state: Dictionary, mark: String, span: Vector2i) -> void:
	if not state.spans.has(mark): state.spans[mark] = []
	state.spans[mark].append(span)


static func _bend_key(parts: Dictionary) -> String:
	if parts.size() != BEND_FIELDS.size() or not is_equal_approx(float(parts.BendOriginOffset), 0.0) or not is_equal_approx(float(parts.BendDestinationOffset), 100.0) 			or not is_equal_approx(float(parts.BendMiddleOffset1), 50.0) or not is_equal_approx(float(parts.BendMiddleOffset2), 50.0):
		return ""
	var start := float(parts.BendOriginValue)
	var peak := float(parts.BendMiddleValue)
	var finish := float(parts.BendDestinationValue)
	for key: String in Techniques.BENDS:
		var curve := Techniques.bend_points(key)
		var expected_start := float(curve[0].semitones) * 50
		var expected_finish := float(curve[-1].semitones) * 50
		var expected_mid := float(curve[1].semitones) * 50 if curve.size() == 3 else (expected_start + expected_finish) / 2
		if is_equal_approx(start, expected_start) and is_equal_approx(peak, expected_mid) and is_equal_approx(finish, expected_finish):
			return key
	return ""


static func plan(state: Dictionary, next: Array, fret: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	var properties := ""
	var tags := ""
	var before_bend := _current_bend(state.marks)
	var after_bend := _current_bend(next)
	if before_bend != after_bend:
		_remove(changes, state, "bend")
		if not after_bend.is_empty(): properties += _bend(after_bend)
	var before_slide := _slide_mask(state.marks)
	var after_slide := _slide_mask(next)
	if before_slide != after_slide:
		_remove(changes, state, "slide")
		var flags := (int(state.get("slide_flags", 0)) & ~60) | after_slide
		if flags != 0: properties += _property("Slide", "<Flags>%d</Flags>" % flags)
	var had_harmonic: bool = "natural_harmonic" in state.marks
	var wants_harmonic := "natural_harmonic" in next
	if had_harmonic != wants_harmonic:
		_remove(changes, state, "harmonic")
		if wants_harmonic:
			properties += _property("HarmonicType", "<HType>Natural</HType>")
			properties += _property("HarmonicFret", "<HFret>%d</HFret>" % fret)
	for mark: String in ["palm_mute", "let_ring", "vibrato"]:
		if mark in state.marks and mark not in next: _remove(changes, state, mark)
		if mark in state.marks or mark not in next: continue
		match mark:
			"palm_mute": properties += _property("PalmMuted", "<Enable/>")
			"let_ring": tags += "<LetRing/>"
			"vibrato": tags += "<Vibrato>Slight</Vibrato>"
	if not properties.is_empty(): changes.append(_insertion(state.properties_end, properties))
	if not tags.is_empty(): changes.append(_insertion(state.note_end, tags))
	return changes


static func valid_curve(curve: Dictionary) -> bool:
	if curve.size() != BEND_FIELDS.size(): return false
	for field: String in BEND_FIELDS:
		var value: Variant = curve.get(field)
		if (not (value is int or value is float) or not is_finite(value)
				or "Offset" in field and (value < 0 or value > 100)
				or field.ends_with("Value") and absf(value) > 1200):
			return false
	return (float(curve.BendOriginOffset) <= float(curve.BendMiddleOffset1)
		and float(curve.BendMiddleOffset1) <= float(curve.BendMiddleOffset2)
		and float(curve.BendMiddleOffset2) <= float(curve.BendDestinationOffset))


static func curve_plan(state: Dictionary, curve: Dictionary) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	_remove(changes, state, "bend")
	if not curve.is_empty():
		var properties := _property("Bended", "<Enable/>")
		for field: String in BEND_FIELDS:
			properties += _property(field, "<Float>%s</Float>" % str(float(curve[field])))
		changes.append(_insertion(state.properties_end, properties))
	return changes


static func valid_harmonic(specification: Dictionary) -> bool:
	if specification.size() != 2 or not str(specification.get("HarmonicType", "")) in HARMONIC_TYPES: return false
	var raw: Variant = specification.get("HarmonicFret")
	if not (raw is int or raw is float or raw is String and raw.is_valid_float()): return false
	var position := float(raw)
	return is_finite(position) and position > 0.0 and position <= 36.0


static func harmonic_plan(state: Dictionary, specification: Dictionary) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	_remove(changes, state, "harmonic")
	if not specification.is_empty():
		var properties := _property("HarmonicType", "<HType>%s</HType>" % specification.HarmonicType)
		properties += _property("HarmonicFret", "<HFret>%s</HFret>" % str(float(specification.HarmonicFret)))
		changes.append(_insertion(state.properties_end, properties))
	return changes


static func connection_plan(state: Dictionary, technique: String, original: String, origin: bool) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	var name := "HopoOrigin" if origin else "HopoDestination"
	var was_hopo := original in ["hammer_on", "pull_off"]
	var wants_hopo := technique in ["hammer_on", "pull_off"]
	var properties := ""
	if was_hopo and not wants_hopo: _remove(changes, state, name)
	if wants_hopo and not was_hopo and not state.spans.has(name): properties += _property(name, "<Enable/>")
	if origin and (original in LINKED_SLIDES or technique in LINKED_SLIDES):
		var flags: int = state.get("slide_flags", 0)
		flags = (flags & ~3) | int(LINKED_SLIDES.get(technique, 0))
		_remove(changes, state, "slide")
		if flags > 0: properties += _property("Slide", "<Flags>%d</Flags>" % flags)
	if not properties.is_empty(): changes.append(_insertion(state.properties_end, properties))
	return changes


static func detach_clipboard_edges(state: Dictionary, incoming: bool, outgoing: bool) -> Variant:
	if state.is_empty(): return null
	var changes: Array[Dictionary] = []
	if state.get("tie", false):
		var spans: Array = state.spans.get("tie", [])
		if spans.size() != 1: return null
		var begin: bool = state.get("link_out", false) and not outgoing
		var end: bool = state.get("link_in", false) and not incoming
		var span: Vector2i = spans[0]
		var xml := '<Tie origin="%s" destination="%s"/>' % [str(begin), str(end)] if begin or end else ""
		changes.append({"from": span.x, "to": span.y, "bytes": xml.to_utf8_buffer()})
	if incoming: _remove(changes, state, "HopoDestination")
	if outgoing:
		_remove(changes, state, "HopoOrigin")
		var slide: int = state.get("slide_flags", 0)
		if slide & 3:
			_remove(changes, state, "slide")
			if slide & ~3:
				changes.append(_insertion(state.properties_end, _property("Slide", "<Flags>%d</Flags>" % (slide & ~3))))
	return null if changes.is_empty() else changes


static func _current_bend(marks: Array) -> String:
	for mark: String in marks:
		if mark in Techniques.BENDS: return mark
	return ""


static func _slide_mask(marks: Array) -> int:
	var mask := 0
	for mark: String in marks: mask |= int(SLIDE_FLAGS.get(mark, 0))
	return mask


static func _bend(mark: String) -> String:
	var curve := Techniques.bend_points(mark)
	var first := float(curve[0].semitones) * 50
	var last := float(curve[-1].semitones) * 50
	var middle := float(curve[1].semitones) * 50 if curve.size() == 3 else (first + last) / 2
	var values := [0, first, 50, 50, middle, 100, last]
	var parts := _property("Bended", "<Enable/>")
	for index in BEND_FIELDS.size():
		parts += _property(BEND_FIELDS[index], "<Float>%s</Float>" % str(values[index]))
	return parts


static func _property(name: String, content: String) -> String:
	return '<Property name="%s">%s</Property>' % [name, content]


static func _remove(patches: Array[Dictionary], state: Dictionary, name: String) -> void:
	for span: Vector2i in state.spans.get(name, []):
		patches.append({"from": span.x, "to": span.y, "bytes": PackedByteArray()})


static func _insertion(at: int, text: String) -> Dictionary:
	return {"from": at, "to": at, "bytes": text.to_utf8_buffer()}


static func _tag_end(bytes: PackedByteArray, start: int) -> int:
	var quote := 0
	for at in range(start, bytes.size()):
		var byte := int(bytes[at])
		if quote != 0:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return at + 1
	return -1
