extends RefCounted
## Repeat marks belong to the whole score. Keys are zero-based written measure indices.

const MAX_BARS := 16384


static func valid(marks: Variant) -> bool:
	if not marks is Dictionary: return false
	for index: Variant in marks:
		if not index is int or index < 0 or index >= MAX_BARS: return false
		var mark: Variant = marks[index]
		if not mark is Dictionary or not mark.get("start", false) is bool or not mark.get("end", false) is bool: return false
		if mark.get("ending", 0) not in [0, 1, 2]: return false
	return true


static func count(marks: Dictionary) -> int:
	return 0 if marks.is_empty() else int(marks.keys().max()) + 1


static func apply_to_paper(marks: Dictionary, bars: Array) -> Array[Dictionary]:
	var spans: Array[Dictionary] = []
	var previous := 0
	for index in bars.size():
		var bar: Dictionary = bars[index]
		var mark: Dictionary = marks.get(index, {})
		var ending := int(mark.get("ending", 0))
		bar["repeat_start"] = mark.get("start", false)
		bar["repeat_count"] = 2 if mark.get("end", false) else 0
		bar["alternate_endings"] = ending
		if ending:
			if previous != ending:
				spans.append({"kind": "ending", "staff": -1, "voice": -1,
					"start": {"bar": index, "beat": 0.0}, "text": "%d." % ending, "closed": true})
			spans[-1]["end"] = {"bar": index, "beat": bar.length_beats}
		previous = ending
	return spans


static func xml_barline(marks: Dictionary, index: int, left: bool) -> String:
	var mark: Dictionary = marks.get(index, {})
	var ending := int(mark.get("ending", 0))
	var edge := "start" if left else "end"
	var has_repeat := bool(mark.get(edge, false))
	var neighbor: Dictionary = marks.get(index + (-1 if left else 1), {})
	var bracket := ending != 0 and ending != int(neighbor.get("ending", 0))
	if not has_repeat and not bracket: return ""
	var xml := '<barline location="%s">' % ("left" if left else "right")
	if has_repeat: xml += "<bar-style>%s</bar-style>" % ("heavy-light" if left else "light-heavy")
	if bracket: xml += '<ending number="%d" type="%s"/>' % [ending, "start" if left else "stop"]
	if has_repeat: xml += '<repeat direction="forward"/>' if left else '<repeat direction="backward" times="2"/>'
	return xml + "</barline>"
