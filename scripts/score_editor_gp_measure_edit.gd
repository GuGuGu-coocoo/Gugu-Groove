extends RefCounted
## Remap supported GPIF written-bar indices and preserve score/system metadata.

const MASTER_AUTOMATION := ["GPIF", "MasterTrack", "Automations", "Automation"]
const TRACK_AUTOMATION := ["GPIF", "Tracks", "Track", "Automations", "Automation"]
const TRACK_LYRIC := ["GPIF", "Tracks", "Track", "Lyrics", "Line"]
const SCORE_LAYOUT := ["GPIF", "Score", "ScoreSystemsLayout"]
const TRACK_LAYOUT := ["GPIF", "Tracks", "Track", "SystemsLayout"]


static func patches(xml: PackedByteArray, count: int, selected: int, insert: bool) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open_buffer(xml) != OK: return {}
	var stack: Array[Dictionary] = []
	var route: Array[String] = []
	var edits: Array[Dictionary] = []
	var result := parser.read()
	while result == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name := parser.get_node_name()
			var offset := parser.get_node_offset()
			if not stack.is_empty(): stack[-1].children += 1
			if not parser.is_empty():
				stack.append({"name": name, "from": _tag_end(xml, offset), "text": "", "children": 0})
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
			if (node.name in ["BarIndex", "BarOccurrence", "MeasureIndex", "StartBar", "EndBar", "LineBreaks"]
					and (not str(node.text).strip_edges().is_empty() or int(node.children) > 0)):
				return {}
			var patch: Variant = {}
			if route == SCORE_LAYOUT or route == TRACK_LAYOUT:
				patch = _layout(node, count, selected, insert)
			elif route == TRACK_LYRIC:
				patch = _lyric(node, count, selected, insert)
			elif node.name == "Automation" and "Automations" in route:
				patch = _automation(node, route, count, selected, insert)
			if patch == null: return {}
			if not patch.is_empty(): edits.append(patch)
			route.pop_back()
			if not stack.is_empty() and node.name in ["Type", "Bar", "Offset", "Text"]:
				if not stack[-1].has("fields"): stack[-1].fields = {}
				if stack[-1].fields.has(node.name): stack[-1].fields[node.name] = {}
				else: stack[-1].fields[node.name] = node
		result = parser.read()
	return {"edits": edits} if result == ERR_FILE_EOF and stack.is_empty() else {}


static func _automation(node: Dictionary, route: Array[String], count: int, selected: int, insert: bool) -> Variant:
	var fields: Dictionary = node.get("fields", {})
	if not fields.has("Bar"):
		# Ordinary GPIF automation without a Bar starts at the first bar.
		return {} if route == MASTER_AUTOMATION or route == TRACK_AUTOMATION else null
	var field: Dictionary = fields.Bar
	var number := _index(field, count)
	if number < 0: return null
	if number < selected: return {}
	if not insert and number == selected: return null
	var kind := str(fields.get("Type", {}).get("text", "")).strip_edges()
	if not ((route == MASTER_AUTOMATION and kind == "Tempo")
			or (route == TRACK_AUTOMATION and kind in ["Sound", "SustainPedal"])): return null
	return _patch(field, str(number + (1 if insert else -1)))


static func _lyric(node: Dictionary, count: int, selected: int, insert: bool) -> Variant:
	var fields: Dictionary = node.get("fields", {})
	if str(fields.get("Text", {}).get("text", "")).strip_edges().is_empty(): return {}
	var field: Dictionary = fields.get("Offset", {})
	var number := _index(field, count) if not field.is_empty() else 0
	if number < 0 or (not insert and number <= selected): return null
	if number < selected: return {}
	return _patch(field, str(number + (1 if insert else -1)))


static func _layout(node: Dictionary, count: int, selected: int, insert: bool) -> Variant:
	var output := PackedStringArray()
	var start := 0
	var changed := false
	var text := str(node.text).strip_edges()
	if text.is_empty(): return {}
	if int(node.children) > 0 or node.get("opaque", false): return null
	for token: String in text.replace("\n", " ").replace("\r", " ").replace("\t", " ").split(" ", false):
		if not token.is_valid_int(): return null
		var bars := token.to_int()
		if bars <= 0 or start + bars > count: return null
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
	return value.to_int() if value.is_valid_int() and value.to_int() in range(count) else -1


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
