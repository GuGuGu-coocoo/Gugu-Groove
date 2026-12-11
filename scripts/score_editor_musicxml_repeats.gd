extends RefCounted
## Patches ordinary repeat barlines on existing score-partwise documents.

const Repeats := preload("res://scripts/score_editor_repeats.gd")


static func read(xml: PackedByteArray) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return {}
	var names: Array[String] = []
	var parts: Array[Array] = []
	var measure := {}
	var edge := {}
	while parser.read() == OK:
		if parser.get_node_type() == XMLParser.NODE_ELEMENT:
			var qualified := parser.get_node_name()
			var name := qualified.get_slice(":", qualified.get_slice_count(":") - 1)
			var parent := names[-1] if not names.is_empty() else ""
			if name == "part" and parent == "score-partwise": parts.append([])
			if name == "measure" and parent == "part":
				if parser.is_empty(): return {}
				measure = {"open": _tag_end(xml, parser.get_node_offset()), "edges": {}, "prefix": qualified.trim_suffix(name)}
				parts[-1].append(measure)
			if name == "barline" and parent == "measure":
				var location := parser.get_named_attribute_value_safe("location")
				if location.is_empty(): location = "right"
				edge = {"start": parser.get_node_offset(), "location": location, "managed": false,
					"foreign": parser.get_attribute_count() > int(parser.has_attribute("location"))}
				if measure.edges.has(location): return {}
				measure.edges[location] = edge
				if parser.is_empty(): edge["end"] = _tag_end(xml, edge.start)
			if parent == "barline":
				match name:
					"repeat":
						var direction := parser.get_named_attribute_value_safe("direction")
						var times := parser.get_named_attribute_value_safe("times")
						if (direction == "forward" and edge.location != "left") or (direction == "backward" and edge.location != "right") \
							or direction not in ["forward", "backward"] or times not in ["", "2"] or parser.has_attribute("winged"): return {}
						edge["repeat"] = direction
						edge.managed = true
					"ending":
						var number := parser.get_named_attribute_value_safe("number")
						var kind := parser.get_named_attribute_value_safe("type")
						if number not in ["1", "2"] or kind not in ["start", "stop"] or parser.get_attribute_count() != 2: return {}
						if (kind == "start" and edge.location != "left") or (kind == "stop" and edge.location != "right"): return {}
						edge["ending"] = {"number": int(number), "kind": kind}
						edge.managed = true
					"bar-style":
						edge["style_at"] = _tag_end(xml, parser.get_node_offset())
						edge.foreign = parser.get_attribute_count() != 0 or edge.foreign
					_: edge.foreign = true
			if not parser.is_empty(): names.append(name)
		elif parser.get_node_type() == XMLParser.NODE_ELEMENT_END:
			if names.is_empty(): return {}
			match names.pop_back():
				"bar-style":
					if not edge.is_empty() and edge.has("style_at") and not names.is_empty() and names[-1] == "barline":
						var style := xml.slice(edge.style_at, parser.get_node_offset()).get_string_from_utf8().strip_edges()
						edge.foreign = edge.foreign or style not in ["heavy-light", "light-heavy"]
				"barline":
					if not edge.is_empty():
						edge["end"] = _tag_end(xml, parser.get_node_offset())
						edge = {}
				"measure":
					if not measure.is_empty():
						measure["close"] = parser.get_node_offset()
						measure = {}
	if parts.is_empty() or parts[0].is_empty(): return {}
	var printed := {}
	for part: Array in parts:
		if part.size() != parts[0].size(): return {}
		var route: Variant = _read_part(part)
		if route == null: return {}
		if route.is_empty(): continue
		if not printed.is_empty() and printed != route: return {}
		printed = route
	return {"parts": parts, "marks": printed}


static func _read_part(part: Array) -> Variant:
	var marks := {}
	var ending := 0
	for index in part.size():
		var left: Dictionary = part[index].edges.get("left", {})
		var right: Dictionary = part[index].edges.get("right", {})
		if left.get("ending", {}).get("kind", "") == "start":
			if ending > 0: return null
			ending = int(left.ending.number)
		var mark := {}
		if left.get("repeat", "") == "forward": mark.start = true
		if right.get("repeat", "") == "backward": mark.end = true
		if ending > 0: mark.ending = ending
		if not mark.is_empty(): marks[index] = mark
		if right.has("ending"):
			if int(right.ending.number) != ending: return null
			ending = 0
	return marks if ending == 0 else null


static func patches(layout: Dictionary, marks: Dictionary) -> Variant:
	if layout.is_empty() or not Repeats.valid(marks): return null
	if Repeats.count(marks) > layout.parts[0].size(): return null
	var result: Array[Dictionary] = []
	for part: Array in layout.parts:
		var old: Dictionary = _read_part(part)
		for index in part.size():
			var measure: Dictionary = part[index]
			for left: bool in [true, false]:
				var new_xml := Repeats.xml_barline(marks, index, left)
				if new_xml == Repeats.xml_barline(old, index, left): continue
				var side := "left" if left else "right"
				var previous: Dictionary = measure.edges.get(side, {})
				if not previous.is_empty() and (not previous.managed or previous.foreign): return null
				var at: int = measure.open if left else measure.close
				if not new_xml.is_empty() and not measure.prefix.is_empty():
					new_xml = new_xml.replace("<", "<" + str(measure.prefix)).replace("<%s/" % measure.prefix, "</%s" % measure.prefix)
				result.append({"from": previous.get("start", at), "to": previous.get("end", at), "text": new_xml})
	return result


static func _tag_end(xml: PackedByteArray, begin: int) -> int:
	var quote := 0
	for offset in range(begin, xml.size()):
		var byte := xml[offset]
		if quote != 0:
			if quote == byte: quote = 0
		elif byte == 34 or byte == 39: quote = byte
		elif byte == 62: return offset + 1
	return xml.size()
