extends RefCounted
## Remap supported GPIF written-bar indices and preserve score/system metadata.

const TRACK_LYRIC := ["GPIF", "Tracks", "Track", "Lyrics", "Line"]
const SCORE_LAYOUT := ["GPIF", "Score", "ScoreSystemsLayout"]
const TRACK_LAYOUT := ["GPIF", "Tracks", "Track", "SystemsLayout"]


static func patches(xml: PackedByteArray, count: int, selected: int, insert: bool) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return {}
	var stack: Array[Dictionary] = []
	var route: Array[String] = []
	var edits: Array[Dictionary] = []
	var automations := {}
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			var offset := parser.get_node_offset()
			if not stack.is_empty(): stack[-1].children += 1
			if selected == 0 and name == "Anacrusis" and route == ["GPIF", "MasterTrack"] and parser.is_empty():
				edits.append({"from": offset, "to": _tag_end(xml, offset), "bytes": PackedByteArray()})
			if not parser.is_empty():
				stack.append({"name": name, "start": offset, "from": _tag_end(xml, offset), "text": "", "children": 0})
				route.append(name)
		elif type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and not stack.is_empty():
			stack[-1].text += parser.get_node_data() if type == XMLParser.NODE_TEXT else parser.get_node_name()
			if type == XMLParser.NODE_CDATA: stack[-1]["opaque"] = true
		elif type in [XMLParser.NODE_COMMENT, XMLParser.NODE_UNKNOWN] and not stack.is_empty():
			stack[-1]["opaque"] = true
		elif type == XMLParser.NODE_ELEMENT_END:
			if stack.is_empty() or route[-1] != parser.get_node_name(): return {}
			var node: Dictionary = stack.pop_back()
			node["to"] = parser.get_node_offset()
			var patch: Variant = {}
			if selected == 0 and route == ["GPIF", "MasterTrack", "Anacrusis"]:
				patch = {"from": node.start, "to": _tag_end(xml, node.to), "bytes": PackedByteArray()}
			elif route == SCORE_LAYOUT or route == TRACK_LAYOUT:
				patch = _layout(node, count, selected, insert)
			elif route == TRACK_LYRIC:
				patch = _lyric(node, count, selected, insert)
			elif node.name == "Automation" and "Automations" in route:
				node["end"] = _tag_end(xml, node.to)
				var group: int = stack[-1].start
				if not automations.has(group): automations[group] = []
				automations[group].append(node)
			elif node.name in ["BarIndex", "MeasureIndex", "StartBar", "EndBar"] and not "Automation" in route and not "MasterBars" in route:
				var number := _index(node, count)
				if number >= selected:
					var shifted := number + (1 if insert else -1)
					if not insert and number == selected and node.name != "EndBar": shifted += 1
					patch = _patch(node, str(clampi(shifted, 0, count - (0 if insert else 2))))
			if patch == null: return {}
			if not patch.is_empty(): edits.append(patch)
			route.pop_back()
			if not stack.is_empty() and node.name in ["Type", "Bar", "Offset", "Text", "Position", "BarIndex"]:
				if not stack[-1].has("fields"): stack[-1].fields = {}
				if stack[-1].fields.has(node.name): stack[-1].fields[node.name] = {}
				else: stack[-1].fields[node.name] = node
			elif not stack.is_empty() and node.name == "Value" and node.get("fields", {}).has("BarIndex"):
				stack[-1]["sync_bar"] = node.fields.BarIndex
		result = parser.read()
	for group: Array in automations.values():
		_rebase_automations(group, count, selected, insert, edits)
	return {"edits": edits} if result == ERR_FILE_EOF and stack.is_empty() else {}


## An automation remains active until its successor. When its bar vanishes,
## carry only the final value to the next downbeat unless that beat sets its
## own value. A sync point is an address in a recording, never a lasting state.
static func _rebase_automations(group: Array, count: int, selected: int, insert: bool, edits: Array[Dictionary]) -> void:
	var carry := {}
	if not insert and selected + 1 < count:
		var overrides := {}
		for row: Dictionary in group:
			var fields: Dictionary = row.get("fields", {})
			var index := _index(fields.get("Bar", {}), count)
			var kind := str(fields.get("Type", {}).get("text", "")).strip_edges()
			var position := float(fields.get("Position", {}).get("text", "0"))
			if index == selected and kind != "SyncPoint" and not kind.is_empty():
				if not carry.has(kind) or position >= carry[kind].position:
					carry[kind] = {"offset": row.start, "position": position}
			elif index == selected + 1 and is_zero_approx(position):
				overrides[kind] = true
		for kind: String in overrides: carry.erase(kind)
	for row: Dictionary in group:
		var fields: Dictionary = row.get("fields", {})
		var field: Dictionary = fields.get("Bar", {})
		var number := _index(row.get("sync_bar", field), count)
		if number < selected: continue
		var kind := str(fields.get("Type", {}).get("text", "")).strip_edges()
		var position: Dictionary = fields.get("Position", {})
		if not insert and number == selected:
			if not carry.has(kind) or carry[kind].offset != row.start:
				edits.append({"from": row.start, "to": row.end, "bytes": PackedByteArray()})
			elif not position.is_empty() and not is_zero_approx(float(position.text)):
				edits.append(_patch(position, "0"))
			continue
		# The opening tempo and default instrument must apply to a new first bar.
		if insert and number == 0 and kind != "SyncPoint" and is_zero_approx(float(position.get("text", "0"))): continue
		var next := str(number + (1 if insert else -1))
		if not field.is_empty(): edits.append(_patch(field, next))
		if row.has("sync_bar"): edits.append(_patch(row.sync_bar, next))


static func _lyric(node: Dictionary, count: int, selected: int, insert: bool) -> Variant:
	var fields: Dictionary = node.get("fields", {})
	if str(fields.get("Text", {}).get("text", "")).strip_edges().is_empty(): return {}
	var field: Dictionary = fields.get("Offset", {})
	var number := _index(field, count) if not field.is_empty() else 0
	if number < selected or field.is_empty(): return {}
	if not insert and number == selected: return _patch(field, str(mini(number, count - 2)))
	return _patch(field, str(number + (1 if insert else -1)))


static func _layout(node: Dictionary, count: int, selected: int, insert: bool) -> Variant:
	var output := PackedStringArray()
	var start := 0
	var changed := false
	var text := str(node.text).strip_edges()
	if text.is_empty(): return {}
	if int(node.children) > 0 or node.get("opaque", false): return {}
	for token: String in text.replace("\n", " ").replace("\r", " ").replace("\t", " ").split(" ", false):
		if not token.is_valid_int(): return {}
		var bars := token.to_int()
		if bars <= 0 or start + bars > count: return {}
		var next := start + bars
		if selected >= start and selected < next:
			bars += 1 if insert else -1
			changed = true
		if bars > 0: output.append(str(bars))
		start = next
	return _patch(node, " ".join(output)) if changed else {}


static func _index(node: Dictionary, count: int) -> int:
	if node.is_empty() or int(node.children) > 0 or node.get("opaque", false): return -1
	var value := str(node.text).strip_edges()
	return value.to_int() if value.is_valid_int() and value.to_int() >= 0 and value.to_int() < count else -1


static func _patch(node: Dictionary, value: String) -> Dictionary:
	return {"from": node.from, "to": node.to, "bytes": value.to_utf8_buffer()}


static func _tag_end(xml: PackedByteArray, at: int) -> int:
	var quote := 0
	for i in range(at + 1, xml.size()):
		var byte: int = xml[i]
		if quote:
			if byte == quote: quote = 0
		elif byte in [34, 39]: quote = byte
		elif byte == 62: return i + 1
	return -1
