extends RefCounted
## Read GPIF navigation for both the repeat dialog and structural edits.

const Repeats := preload("res://scripts/score_editor_repeats.gd")


static func read(xml: PackedByteArray, masters: Dictionary, structural := false) -> Dictionary:
	if masters.is_empty() or masters.size() > Repeats.MAX_BARS: return {}
	var bars: Array[Dictionary] = []
	var marks := {}
	for ordinal in masters.size():
		var source: Dictionary = masters[ordinal]
		var bar := _read_bar(xml.slice(source.begin, source.end), source.begin, structural)
		if bar.is_empty(): return {}
		bars.append(bar)
		if not bar.mark.is_empty(): marks[ordinal] = bar.mark
	return {"bars": bars, "marks": marks}


## Start boundaries belong to the next surviving bar. End boundaries belong
## to the previous one. A one-bar repeat vanishes with the bar itself.
static func measure_plan(layout: Dictionary, xml: PackedByteArray, selected: int, insert: bool) -> Dictionary:
	if layout.is_empty() or selected < 0 or selected >= layout.bars.size(): return {}
	var bars: Array = layout.bars
	var current: Dictionary = bars[selected]
	var routed: bool = not layout.marks.is_empty() or bars.any(func(bar: Dictionary) -> bool: return not bar.directions.is_empty())
	var plan := {"check_route": routed, "edits": []}
	if insert: return plan
	var previous: Dictionary = bars[selected - 1] if selected > 0 else {}
	var following: Dictionary = bars[selected + 1] if selected + 1 < bars.size() else {}
	_carry_label(current, following, "Section", xml, plan)
	_carry_label(current, previous, "DoubleBar", xml, plan)
	var opens := bool(current.mark.get("start", false))
	var closes := bool(current.mark.get("end", false))
	if opens != closes:
		_move_repeat(plan, xml, current, previous if closes else following, closes)
	if current.has("ending") and not closes and not following.is_empty():
		if following.has("ending") or following.mark.get("start", false):
			# The removed ending had no other bar. Never overwrite the next ending.
			plan.check_route = false
		else:
			_carry_label(current, following, "ending", xml, plan)
	if not current.directions.is_empty():
		_move_directions(plan, bars, selected, previous, following)
	return plan


static func _carry_label(current: Dictionary, neighbor: Dictionary, key: String, xml: PackedByteArray, plan: Dictionary) -> void:
	if not current.has(key) or neighbor.is_empty() or neighbor.has(key): return
	var span: Vector2i = current[key]
	plan.edits.append({"from": neighbor.anchor, "to": neighbor.anchor, "bytes": xml.slice(span.x, span.y)})


static func _move_repeat(plan: Dictionary, xml: PackedByteArray, current: Dictionary, neighbor: Dictionary, closes: bool) -> void:
	if neighbor.is_empty() or neighbor.mark.get("end" if closes else "start", false):
		# Two boundaries of the same type cannot share a GPIF master bar.
		# The surviving bar owns its count. Only the deleted boundary is lost.
		plan.check_route = false
		return
	if not neighbor.has("repeat"):
		_carry_label(current, neighbor, "repeat", xml, plan)
	else:
		var joined: Dictionary = neighbor.mark.merged(current.mark)
		var passes: int = current.passes if closes else neighbor.passes
		plan.edits.append(_patch(neighbor.repeat, _repeat_element(joined, passes)))
	if not neighbor.directions.is_empty():
		# Playback evaluates a jump before a repeat closing at the same beat.
		plan.check_route = false


## A target sits at the start of its bar except Fine, which stops playback
## after the bar. Keep independent signs together inside ONE Directions tag.
static func _move_directions(plan: Dictionary, bars: Array, selected: int, previous: Dictionary, following: Dictionary) -> void:
	var signs: Array = bars[selected].directions
	var incoming := [[], []]
	var lost: Array[String] = []
	for sign: Dictionary in signs:
		var at_end: bool = sign.tag == "Jump" or sign.name == "Fine"
		var receiver := previous if at_end else following
		if receiver.is_empty() or _competing_jump(sign, receiver):
			plan.check_route = false
			lost.append(sign.name)
			continue
		if receiver.directions.any(func(other: Dictionary) -> bool: return other.name == sign.name):
			plan.check_route = false
			continue
		if not receiver.directions.is_empty() or not receiver.mark.is_empty():
			plan.check_route = false
		incoming[int(at_end)].append(sign)
	# Don't leave a D.S. pointing at a removed Segno or a D.C. al Fine
	# replaying the whole song because the only Fine disappeared.
	var orphaned := {}
	for name: String in lost:
		var exists := false
		for bar: Dictionary in bars:
			if bar.anchor == bars[selected].anchor: continue
			if bar.directions.any(func(s: Dictionary) -> bool: return s.name == name):
				exists = true
				break
		if not exists: orphaned[name] = true
	if not orphaned.is_empty():
		for bar: Dictionary in bars:
			if bar.anchor == bars[selected].anchor: continue
			for sign: Dictionary in bar.directions:
				if _orphaned_jump(sign, orphaned):
					plan.edits.append(_patch(sign.span, ""))
	for side in 2:
		var payload := ""
		for sign: Dictionary in incoming[side]:
			if not _orphaned_jump(sign, orphaned): payload += sign.xml
		if payload.is_empty(): continue
		var receiver := previous if side == 1 else following
		if receiver.has("directions_end"):
			var offset: int = receiver.directions_end
			plan.edits.append(_patch(Vector2i(offset, offset), payload))
		else:
			var region: Vector2i = receiver.get("directions_empty", Vector2i(receiver.anchor, receiver.anchor))
			plan.edits.append(_patch(region, "<Directions>" + payload + "</Directions>"))


static func _competing_jump(sign: Dictionary, receiver: Dictionary) -> bool:
	if sign.tag != "Jump": return false
	# To Coda only fires on the return pass, not on the initial D.C. / D.S.
	if sign.name in ["DaCoda", "DaDoubleCoda"]: return false
	for other: Dictionary in receiver.directions:
		if other.tag == "Jump" and other.name not in ["DaCoda", "DaDoubleCoda"]: return true
	return false


static func _orphaned_jump(sign: Dictionary, orphaned: Dictionary) -> bool:
	if sign.tag != "Jump": return false
	var name: String = sign.name
	var home := name.get_slice("Al", 0).trim_prefix("Da")
	if orphaned.has(home): return true
	var destination := name.get_slice("Al", 1)
	return orphaned.has(destination) or orphaned.has("Da" + destination)


## The expanded visits include rests. Compare them after removing the edited
## measure from the longer route and translating indices back to the shorter one.
static func same_route(before: Array, after: Array, selected: int, insert: bool) -> bool:
	if before.is_empty() or after.is_empty(): return false
	var shorter := before if insert else after
	var longer := after if insert else before
	var cursor := 0
	for value: Variant in longer:
		var index := int(value)
		if index == selected: continue
		if cursor >= shorter.size() or int(shorter[cursor]) != (index - 1 if index > selected else index): return false
		cursor += 1
	return cursor == shorter.size()


static func patches(layout: Dictionary, proposed: Dictionary) -> Variant:
	if layout.is_empty() or not Repeats.valid(proposed) or Repeats.count(proposed) > layout.bars.size(): return null
	var edits: Array[Dictionary] = []
	for ordinal in layout.bars.size():
		var bar: Dictionary = layout.bars[ordinal]
		var mark: Dictionary = proposed.get(ordinal, {})
		var added := ""
		if mark.get("start", false) != bar.mark.get("start", false) or mark.get("end", false) != bar.mark.get("end", false):
			var replacement := _repeat_element(mark, bar.passes)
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


static func _read_bar(bytes: PackedByteArray, origin: int, structural: bool) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(bytes) != OK: return {}
	var stack: Array[String] = []
	var bar := {"mark": {}, "anchor": -1, "directions": [], "passes": 2}
	var label_start := -1
	var repeat_start := -1
	var sign_start := -1
	var sign_name := ""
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
			if stack == ["MasterBar", "Directions"] and name in ["Target", "Jump"] and not parser.is_empty():
				sign_start = offset
				sign_name = ""
			if stack == ["MasterBar"]:
				match name:
					"Directions", "Section", "DoubleBar":
						if parser.is_empty():
							var end := bytes.find(62, offset)
							if end < 0: return {}
							var field := "directions_empty" if name == "Directions" else name
							bar[field] = Vector2i(origin + offset, origin + end + 1)
						else: label_start = offset
					"Bars": bar.anchor = origin + offset
					"Repeat":
						if bar.has("repeat"): return {}
						var marks := _repeat_attributes(parser)
						if marks.get("end", false): bar.passes = int(parser.get_named_attribute_value_safe("count"))
						if marks.has("unsupported"): return {}
						bar.mark.merge(marks)
						if parser.is_empty():
							var end := bytes.find(62, offset)
							if end < 0: return {}
							bar.repeat = Vector2i(origin + offset, origin + end + 1)
						else: repeat_start = offset
					"AlternateEndings":
						if bar.has("ending") or parser.is_empty() or parser.get_attribute_count() > 0: return {}
						ending_start = offset
			if not parser.is_empty(): stack.append(name)
		elif sign_start >= 0 and type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA]:
			sign_name += parser.get_node_data() if type == XMLParser.NODE_TEXT else parser.get_node_name()
		elif type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and stack == ["MasterBar", "AlternateEndings"]:
			ending += parser.get_node_data() if type == XMLParser.NODE_TEXT else parser.get_node_name()
		elif type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty() or stack.pop_back() != parser.get_node_name(): return {}
			var tag := parser.get_node_name()
			if sign_start >= 0 and stack == ["MasterBar", "Directions"] and tag in ["Target", "Jump"]:
				var end := bytes.find(62, offset)
				if end < 0: return {}
				bar.directions.append({"tag": tag, "name": sign_name.strip_edges(),
					"span": Vector2i(origin + sign_start, origin + end + 1),
					"xml": bytes.slice(sign_start, end + 1).get_string_from_utf8()})
				sign_start = -1
			if label_start >= 0 and stack == ["MasterBar"] and tag in ["Directions", "Section", "DoubleBar"]:
				if tag == "Directions":
					bar.directions_end = origin + offset
				else:
					var end := bytes.find(62, offset)
					if end < 0: return {}
					bar[tag] = Vector2i(origin + label_start, origin + end + 1)
				label_start = -1
			if repeat_start >= 0 and stack == ["MasterBar"] and tag == "Repeat":
				var end := bytes.find(62, offset)
				if end < 0: return {}
				bar.repeat = Vector2i(origin + repeat_start, origin + end + 1)
				repeat_start = -1
			if ending_start >= 0 and stack == ["MasterBar"] and tag == "AlternateEndings":
				ending = ending.strip_edges().replace("\n", " ").replace("\t", " ").replace("\r", " ")
				if ending not in ["1", "2"]:
					if ending.is_empty(): return {}
					for number: String in ending.split(" ", false):
						if not number.is_valid_int() or int(number) not in range(1, 9): return {}
				var end := bytes.find(62, offset)
				if end < 0: return {}
				if ending in ["1", "2"]: bar.mark["ending"] = int(ending)
				elif structural: bar.mark["ending"] = ending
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
	# Only an end consumes count. Some writers also put it on starts.
	if end and (not count.is_valid_int() or int(count) < 2): return {"unsupported": true}
	var marks := {}
	if start: marks.start = true
	if end: marks.end = true
	return marks


static func _repeat_element(mark: Dictionary, passes := 2) -> String:
	var start := bool(mark.get("start", false))
	var end := bool(mark.get("end", false))
	if not start and not end: return ""
	return '<Repeat start="%s" end="%s"%s/>' % [str(start), str(end), ' count="%d"' % passes if end else '']


static func _patch(span: Vector2i, contents: String) -> Dictionary:
	return {"from": span.x, "to": span.y, "bytes": contents.to_utf8_buffer()}
