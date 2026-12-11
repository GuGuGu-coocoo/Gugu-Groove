extends RefCounted
## A rhythm mark changes the printed attack. The notes behind it keep their pitches and strings.

const STYLES := ["", "slash", "slash_stem", "diamond"]


static func notation(style: String, primary: bool, duration_beats: float) -> Dictionary:
	if style.is_empty(): return {}
	if not primary: return {"written_notehead": "none", "written_stem": "none"}
	var stemless := style == "slash" or (style == "diamond" and duration_beats >= 4.0)
	var result := {"written_notehead": "diamond" if style == "diamond" else "slash",
		"written_stem": "none" if stemless else "up"}
	if style == "diamond": result.written_staff_middle = true
	return result


static func xml_fields(mark: Dictionary, prefix := "") -> String:
	if mark.is_empty(): return ""
	return "<%sstem>%s</%sstem><%snotehead>%s</%snotehead>" % [
		prefix, mark.written_stem, prefix, prefix, mark.written_notehead, prefix]


static func members(rows: Array, index: int) -> Array:
	if index < 0 or index >= rows.size(): return []
	var start: int = rows[index]._onset_marks.start
	var first := index
	while first > 0 and rows[first - 1]._onset_marks.start == start: first -= 1
	var end := index + 1
	while end < rows.size() and rows[end]._onset_marks.start == start: end += 1
	return rows.slice(first, end)


static func read(chord: Array) -> String:
	if chord.is_empty() or chord[0].get("_chord", false): return "unsupported"
	var first: Dictionary = chord[0]
	if chord.size() != int(first._onset_marks.members): return "unsupported"
	var head := str(first.get("written_notehead", ""))
	if head not in ["", "normal", "slash", "diamond"]: return "unsupported"
	var rhythm := head in ["slash", "diamond"]
	for i in chord.size():
		var row: Dictionary = chord[i]
		if row.get("_complex_head", false): return "unsupported"
		# An isolated harmonic diamond or a custom combination of heads is not a rhythm chord.
		if head == "diamond" and row.get("_harmonic", false): return "unsupported"
		if i > 0:
			var other := str(row.get("written_notehead", ""))
			if (rhythm and other != "none") or (not rhythm and other not in ["", "normal"]): return "unsupported"
	if not rhythm: return ""
	if head == "diamond": return "diamond"
	return "slash" if first.get("written_stem", "none") == "none" else "slash_stem"

## Only the visible diamond needs a fixed vertical engraving position in mixed notation.
static func middle_position_patch(xml: PackedByteArray, start: int, end: int, diamond: bool) -> Dictionary:
	var tag := xml.slice(start, end).get_string_from_utf8()
	var attr := RegEx.create_from_string("""[[:space:]]+([^[:space:]=<>/]+)[[:space:]]*=[[:space:]]*(?:"([^"]*)"|'([^']*)')""")
	for match_attr: RegExMatch in attr.search_all(tag):
		if match_attr.get_string(1) != "default-y": continue
		var value := match_attr.get_string(2) if match_attr.get_start(2) >= 0 else match_attr.get_string(3)
		if not diamond and (not value.is_valid_float() or not is_equal_approx(float(value), -20.0)): return {}
		var begin := start + tag.left(match_attr.get_start()).to_utf8_buffer().size()
		return {"from": begin, "to": begin + match_attr.get_string().to_utf8_buffer().size(),
			"text": ' default-y="-20"' if diamond else ""}
	if diamond: return {"from": end - 1, "to": end - 1, "text": ' default-y="-20"'}
	return {}
