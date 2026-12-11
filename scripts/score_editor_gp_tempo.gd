extends RefCounted
## Reads the global tempo map while retaining each original GPIF value's byte range.

# GPIF stores BPM against a beat unit rather than always against a quarter note.
const UNIT_SCALE := [0.0, 0.5, 1.0, 1.5, 2.0, 3.0]
const FIELDS := ["Type", "Bar", "Position", "Value", "Linear", "Visible"]


static func read(xml: PackedByteArray, master: Dictionary, bar_count: int, embedded_backing: bool) -> Dictionary:
	var unavailable := {"bpm": 120.0, "tempo_editable": false, "_tempo_fields": [], "_tempo_edits": []}
	if embedded_backing: return unavailable
	var track := xml.slice(master.begin, master.end)
	var automations: Array = _automations(track).get("rows", [])
	if automations.is_empty(): return unavailable
	var value_pattern := RegEx.create_from_string("^[[:space:]]*([+]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+))(?:[[:space:]]*[ ][[:space:]]*([1-5]))?[[:space:]]*$")
	var result: Array[Dictionary] = []
	var last_positions := {}
	var opening := 0.0
	for entry: Dictionary in automations:
		var type: String = entry.get("Type", {}).get("text", "")
		if "<" in type or "&" in type: return unavailable
		# These markers tie the written timing to a fixed recording.
		if type == "SyncPoint":
			unavailable["_fixed_timing"] = true
			return unavailable
		if type != "Tempo": continue
		var bar_text: String = entry.get("Bar", {}).get("text", "")
		var position_text: String = entry.get("Position", {}).get("text", "0")
		var field: Dictionary = entry.get("Value", {})
		if not bar_text.is_valid_int() or not position_text.is_valid_float() or field.is_empty():
			return unavailable
		var bar := int(bar_text)
		var position := float(position_text)
		var match_value := value_pattern.search(field.raw)
		if bar < 0 or bar >= bar_count or not is_finite(position) or position < 0.0 or position > 1.0 or match_value == null:
			return unavailable
		var number := float(match_value.get_string(1))
		var reference := int(match_value.get_string(2)) if match_value.get_start(2) >= 0 else 1
		var unit: float = UNIT_SCALE[reference]
		var bpm := number * unit
		if not is_finite(bpm) or bpm <= 0.0: return unavailable
		if last_positions.has(bar):
			var last: Array = last_positions[bar]
			if position < last[0] or (position == last[0] and not is_equal_approx(bpm, last[1])): return unavailable
		elif bar == 0:
			if position != 0.0: return unavailable
			opening = bpm
		last_positions[bar] = [position, bpm]
		var raw: String = field.raw
		var start := int(master.begin) + int(field.from) + raw.substr(0, match_value.get_start(1)).to_utf8_buffer().size()
		result.append({"from": start, "to": start + match_value.get_string(1).length(), "value": number, "unit": unit,
			"bar": bar, "position": position, "node_from": int(master.begin) + int(entry._from),
			"node_to": int(master.begin) + int(entry._to), "removable": _can_remove(entry)})
	if opening <= 0.0: return unavailable
	return {"bpm": opening, "_base_bpm": opening, "tempo_editable": true, "_tempo_fields": result, "_tempo_edits": []}


static func measure(xml: PackedByteArray, master: Dictionary, count: int, bar: int) -> Dictionary:
	if bar < 1 or bar >= count: return {}
	var model := read(xml, master, count, false)
	if not model.tempo_editable: return {}
	var tempo := float(model.bpm)
	var selected := {}
	var next := -1
	var previous_bar := -1
	for row: Dictionary in model._tempo_fields:
		if int(row.bar) < previous_bar: return {}
		previous_bar = int(row.bar)
		var starts_here := int(row.bar) == bar and is_zero_approx(float(row.position))
		if starts_here and not selected.is_empty(): return {}
		if starts_here: selected = row
		elif int(row.bar) < bar: tempo = float(row.value) * float(row.unit)
		elif next < 0: next = int(row.node_from)
	if next < 0:
		var anchor := int(_automations(xml.slice(master.begin, master.end)).get("anchor", -1))
		if anchor < 0: return {}
		next = int(master.begin) + anchor
	return {"inherited": tempo, "selected": selected, "insert": next, "bar": bar}


static func measure_patch(context: Dictionary, value: float) -> Variant:
	if context.is_empty(): return null
	var current: Dictionary = context.selected
	if is_zero_approx(value):
		if current.is_empty(): return {}
		if not current.removable: return null
		return {"from": current.node_from, "to": current.node_to, "bytes": PackedByteArray()}
	if not is_finite(value) or value < 30.0 or value > 999.0: return null
	if not current.is_empty():
		if is_equal_approx(value, float(current.value) * float(current.unit)): return {}
		var encoded := String.num(value / float(current.unit), 9).trim_suffix(".0")
		return {"from": current.from, "to": current.to, "bytes": encoded.to_ascii_buffer()}
	var xml := ("<Automation><Type>Tempo</Type><Linear>false</Linear><Bar>%d</Bar><Position>0</Position>"
		+ "<Visible>true</Visible><Value>%s 2</Value></Automation>") % [context.bar, String.num(value, 9).trim_suffix(".0")]
	return {"from": context.insert, "to": context.insert, "bytes": xml.to_ascii_buffer()}


static func _can_remove(entry: Dictionary) -> bool:
	return (entry.get("_simple", false) and entry.get("Linear", {}).get("text", "false") == "false"
		and entry.get("Visible", {}).get("text", "true") in ["true", "false"])


static func _automations(track: PackedByteArray) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(track) != OK: return {}
	var rows: Array[Dictionary] = []
	var stack: Array[String] = []
	var current := {}
	var body_start := -1
	var anchor := -1
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			var scope := stack == ["MasterTrack", "Automations", "Automation"]
			var is_field := scope and name in FIELDS
			if scope and (not is_field or parser.get_attribute_count() > 0): current["_simple"] = false
			if parser.is_empty():
				if is_field:
					if current.has(name): return {}
					current[name] = {"from": -1, "raw": "", "text": ""}
			else:
				stack.append(name)
				if is_field:
					var tag_end := track.find(62, parser.get_node_offset())
					body_start = tag_end + 1 if tag_end >= 0 else -1
				elif stack == ["MasterTrack", "Automations", "Automation"]:
					current = {"_from": parser.get_node_offset(), "_simple": parser.get_attribute_count() == 0}
		elif type in [XMLParser.NODE_COMMENT, XMLParser.NODE_UNKNOWN, XMLParser.NODE_CDATA] and stack.size() >= 3 \
				and stack[1] == "Automations" and stack[2] == "Automation":
			current["_simple"] = false
		elif type == XMLParser.NODE_ELEMENT_END:
			var name := parser.get_node_name()
			if stack.is_empty() or stack.pop_back() != name: return {}
			if stack.size() == 3 and stack[1] == "Automations" and stack[2] == "Automation" and name in FIELDS:
				var end := parser.get_node_offset()
				if body_start < 0 or body_start > end or current.has(name): return {}
				var raw := track.slice(body_start, end).get_string_from_utf8()
				current[name] = {"from": body_start, "raw": raw, "text": raw.strip_edges()}
			elif stack.size() == 2 and stack[1] == "Automations" and name == "Automation":
				var close := track.find(62, parser.get_node_offset())
				if close < 0: return {}
				current["_to"] = close + 1
				rows.append(current)
			elif stack == ["MasterTrack"] and name == "Automations":
				if anchor >= 0: return {}
				anchor = parser.get_node_offset()
		result = parser.read()
	return {"rows": rows, "anchor": anchor} if result == ERR_FILE_EOF and stack.is_empty() else {}
