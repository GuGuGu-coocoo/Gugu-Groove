extends RefCounted
## Read the editable name of a single MusicXML harmony and locate only its name-bearing children.

const Symbol := preload("res://scripts/score_editor_chord_symbol.gd")
const NAME_FIELDS := ["root", "kind", "bass", "degree"]
const CHILDREN := {"root": ["root-step", "root-alter"], "bass": ["bass-step", "bass-alter"],
	"degree": ["degree-value", "degree-alter", "degree-type"]}


static func read(xml: PackedByteArray, slot: Dictionary) -> Dictionary:
	if slot.is_empty(): return {}
	var result := slot.merged({"name": "", "fields": [], "has_frame": false})
	if slot.from == slot.to: return result
	var mark := xml.slice(slot.from, slot.to)
	var parser := XMLParser.new()
	if parser.open_buffer(mark) != OK or mark.get_string_from_utf8().contains("<!--"): return {}
	var tags: Array[String] = []
	var values := {}
	var starts := {}
	var kind_text := ""
	var hidden_degree := false
	while parser.read() == OK:
		var type := parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var full := parser.get_node_name()
			var tag := full.get_slice(":", full.get_slice_count(":") - 1)
			var parent: String = "" if tags.is_empty() else tags.back()
			if parent == "harmony":
				if tag not in NAME_FIELDS and tag not in ["frame", "offset", "staff", "footnote", "level"]: return {}
				if tag == "frame": result.has_frame = true
				if tag in NAME_FIELDS:
					if starts.has(tag) or parser.is_empty(): return {}
					starts[tag] = int(slot.from) + parser.get_node_offset()
			if parent in CHILDREN and tag not in CHILDREN[parent]: return {}
			if tag in NAME_FIELDS or parent in CHILDREN:
				if tag == "kind":
					kind_text = parser.get_named_attribute_value_safe("text")
					if parser.get_attribute_count() > int(parser.has_attribute("text")): return {}
				elif tag == "degree":
					var visibility := parser.get_named_attribute_value_safe("print-object")
					if visibility not in ["", "yes", "no"] or parser.get_attribute_count() > int(parser.has_attribute("print-object")): return {}
					hidden_degree = visibility == "no"
				elif parser.get_attribute_count() != 0: return {}
			if not parser.is_empty(): tags.append(tag)
		elif type == XMLParser.NODE_ELEMENT_END:
			if tags.is_empty(): return {}
			var tag: String = tags.pop_back()
			if tag in NAME_FIELDS and tags == ["harmony"]:
				var end := mark.find(62, parser.get_node_offset())
				if end < 0: return {}
				result.fields.append(Vector2i(starts[tag], int(slot.from) + end + 1))
		elif type in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and not tags.is_empty():
			var tag: String = tags.back()
			values[tag] = str(values.get(tag, "")) + parser.get_node_data()
	var root := _pitch(values, "root")
	var bass := _pitch(values, "bass")
	var kind := str(values.get("kind", "")).strip_edges()
	if kind == "none" and not root.is_empty() and not starts.has("degree"):
		result.name = kind_text
		result.root = root
		return result
	var quality: Variant = kind_text if not kind_text.is_empty() else Symbol.KINDS.find_key(kind)
	if starts.has("degree"):
		quality = _degree_suffix(values, kind, kind_text, hidden_degree)
		if quality == "": return {}
	if root.is_empty() or not quality is String or (starts.has("bass") and bass.is_empty()): return {}
	result.name = root + str(quality) + ("/" + bass if not bass.is_empty() else "")
	result.root = root
	return result


## Only replace an alteration we can express completely. Preserve unusual
## custom text, additional degrees and styled symbols by declining the edit.
static func _degree_suffix(values: Dictionary, kind: String, label: String, hidden: bool) -> String:
	var number := str(values.get("degree-value", "")).strip_edges()
	var change := str(values.get("degree-alter", "")).strip_edges()
	var operation := str(values.get("degree-type", "")).strip_edges()
	if not number.is_valid_int() or not change.is_valid_float(): return ""
	for suffix: String in Symbol.DEGREES:
		var spec: Array = Symbol.DEGREES[suffix]
		if spec[0] != kind or spec[1] != int(number) or spec[2] != float(change) or spec[3] != operation: continue
		if Symbol.quality_key(label) == suffix: return label
		if not hidden and (label.is_empty() or Symbol.KINDS.get(Symbol.quality_key(label)) == kind): return suffix
	return ""


static func patches(slot: Dictionary, symbol: String) -> Array:
	if symbol.is_empty() and not slot.has_frame:
		return [{"from": slot.from, "to": slot.to, "text": ""}]
	var prefix := str(slot.prefix)
	var xml := Symbol.musicxml(slot.root if symbol.is_empty() else symbol, prefix)
	if xml.is_empty(): return []
	# MusicXML requires a root and kind even when only the fretboard frame
	# remains. Keep the source frame, placement and timing untouched.
	if symbol.is_empty(): xml = xml.replace(">%s</%skind>" % ["major", prefix], ">none</%skind>" % prefix)
	if slot.fields.is_empty() and int(slot.get("staff", 1)) > 1:
		xml = xml.insert(xml.rfind("</"), "<%sstaff>%d</%sstaff>" % [prefix, slot.staff, prefix])
	if slot.fields.is_empty(): return [{"from": slot.from, "to": slot.to, "text": xml}]
	var name_xml := xml.trim_prefix("<%sharmony>" % prefix).trim_suffix("</%sharmony>" % prefix)
	var changes := []
	for span: Vector2i in slot.fields:
		changes.append({"from": span.x, "to": span.y, "text": name_xml if changes.is_empty() else ""})
	return changes


static func _pitch(values: Dictionary, field: String) -> String:
	var step := str(values.get(field + "-step", "")).strip_edges()
	var alter := str(values.get(field + "-alter", "0")).strip_edges()
	if step.length() != 1 or step not in "CDEFGAB" or not alter.is_valid_float(): return ""
	match float(alter):
		-1.0: return step + "♭"
		0.0: return step
		1.0: return step + "♯"
	return ""
