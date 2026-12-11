extends RefCounted
## Rewrite only the two GPIF master-bar elements edited by the repeat dialog.

const Repeats := preload("res://scripts/score_editor_repeats.gd")


static func read(xml: PackedByteArray, masters: Dictionary, preserve_directions := false) -> Dictionary:
	if masters.is_empty() or masters.size() > Repeats.MAX_BARS: return {}
	var bars: Array[Dictionary] = []
	var marks := {}
	for ordinal in masters.size():
		var source: Dictionary = masters[ordinal]
		var bar := _read_bar(xml.slice(source.begin, source.end), source.begin, preserve_directions)
		if bar.is_empty(): return {}
		bars.append(bar)
		if not bar.mark.is_empty(): marks[ordinal] = bar.mark
	return {"bars": bars, "marks": marks}


static func patches(layout: Dictionary, proposed: Dictionary) -> Variant:
	if layout.is_empty() or not Repeats.valid(proposed) or Repeats.count(proposed) > layout.bars.size(): return null
	var edits: Array[Dictionary] = []
	for ordinal in layout.bars.size():
		var bar: Dictionary = layout.bars[ordinal]
		var mark: Dictionary = proposed.get(ordinal, {})
		var added := ""
		if mark.get("start", false) != bar.mark.get("start", false) or mark.get("end", false) != bar.mark.get("end", false):
			var replacement := _repeat_element(mark)
			if bar.has("repeat"):
				edits.append(_patch(bar.repeat, replacement))
			else: added += replacement
		if mark.get("ending", 0) != bar.mark.get("ending", 0):
			var ending := int(mark.get("ending", 0))
			var replacement := "<AlternateEndings>%d</AlternateEndings>" % ending if ending > 0 else ""
			if bar.has("ending"):
				edits.append(_patch(bar.ending, replacement))
			else: added += replacement
		if not added.is_empty(): edits.append(_patch(Vector2i(bar.anchor, bar.anchor), added))
	return edits


static func normalize(marks: Dictionary) -> Dictionary:
	var result := {}
	for ordinal: int in marks:
		var mark: Dictionary = marks[ordinal]
		var active := {}
		for field: String in ["start", "end", "ending"]:
			if mark.get(field, false): active[field] = mark[field]
		if not active.is_empty(): result[ordinal] = active
	return result


static func _read_bar(bytes: PackedByteArray, origin: int, preserve_directions: bool) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(bytes) != OK: return {}
	var stack: Array[String] = []
	var bar := {"mark": {}, "anchor": -1}
	var ending_start := -1
	var ending := ""
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		var offset := parser.get_node_offset()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			if stack.is_empty() and name != "MasterBar": return {}
			if stack == ["MasterBar", "AlternateEndings"]: return {}
			if stack == ["MasterBar"]:
				match name:
					"Directions":
						if not parser.is_empty():
							if not preserve_directions: return {}
							bar["directions"] = true
					"Bars": bar.anchor = origin + offset
					"Repeat":
						if bar.has("repeat") or not parser.is_empty(): return {}
						var marks := _repeat_attributes(parser)
						if marks.has("unsupported"): return {}
						bar.mark.merge(marks)
						var end := bytes.find(62, offset)
						if end < 0: return {}
						bar.repeat = Vector2i(origin + offset, origin + end + 1)
					"AlternateEndings":
						if bar.has("ending") or parser.is_empty() or parser.get_attribute_count() > 0: return {}
						ending_start = offset
			if not parser.is_empty(): stack.append(name)
		elif type == XMLParser.NODE_TEXT and stack == ["MasterBar", "AlternateEndings"]:
			ending += parser.get_node_data()
		elif type in [XMLParser.NODE_COMMENT, XMLParser.NODE_UNKNOWN, XMLParser.NODE_CDATA] \
				and stack == ["MasterBar", "AlternateEndings"]:
			return {}
		elif type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty() or stack.pop_back() != parser.get_node_name(): return {}
			if ending_start >= 0 and stack == ["MasterBar"] and parser.get_node_name() == "AlternateEndings":
				ending = ending.strip_edges()
				if ending not in ["1", "2"]: return {}
				var end := bytes.find(62, offset)
				if end < 0: return {}
				bar.mark["ending"] = int(ending)
				bar.ending = Vector2i(origin + ending_start, origin + end + 1)
				ending_start = -1
		result = parser.read()
	return bar if result == ERR_FILE_EOF and stack.is_empty() and int(bar.anchor) >= 0 else {}


static func _repeat_attributes(parser: XMLParser) -> Dictionary:
	var start := false
	var end := false
	var count := ""
	for i in parser.get_attribute_count():
		var value := parser.get_attribute_value(i).to_lower()
		match parser.get_attribute_name(i):
			"start":
				if value not in ["false", "true"]: return {"unsupported": true}
				start = value == "true"
			"end":
				if value not in ["false", "true"]: return {"unsupported": true}
				end = value == "true"
			"count": count = value
			_: return {"unsupported": true}
	# GP8 writes count="0" on a start-only marker because it has no
	# backward repeat count yet. Keep that spelling when the marker survives.
	if (end and count != "2") or (not end and count not in ["", "0"]): return {"unsupported": true}
	var marks := {}
	if start: marks.start = true
	if end: marks.end = true
	return marks


static func _repeat_element(mark: Dictionary) -> String:
	var start := bool(mark.get("start", false))
	var end := bool(mark.get("end", false))
	if not start and not end: return ""
	return '<Repeat start="%s" end="%s"%s/>' % [str(start), str(end), ' count="2"' if end else '']


static func _patch(span: Vector2i, contents: String) -> Dictionary:
	return {"from": span.x, "to": span.y, "bytes": contents.to_utf8_buffer()}
