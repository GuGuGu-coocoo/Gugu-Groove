extends RefCounted
## Repeat marks belong to the whole score. Keys are zero-based written measure indices.

const MAX_BARS := 16384
const DEFAULTS := {"start": false, "end": false, "ending": 0}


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


static func changes(previous: Dictionary, following: Dictionary) -> Array[Dictionary]:
	var edits: Array[Dictionary] = []
	var indices := previous.duplicate()
	indices.merge(following)
	for index: int in indices:
		var prior: Dictionary = previous.get(index, {})
		var next: Dictionary = following.get(index, {})
		for field: String in DEFAULTS:
			var before: Variant = prior.get(field, DEFAULTS[field])
			var after: Variant = next.get(field, DEFAULTS[field])
			if before != after:
				edits.append({"bar": index, "field": field, "before": before, "after": after})
	return edits


static func apply_changes(marks: Dictionary, edits: Array[Dictionary], redo: bool) -> void:
	# Draft history is per track. Preserve fields changed later on another track.
	for edit in edits:
		var mark: Dictionary = marks.get(edit.bar, {}).duplicate()
		var expected: Variant = edit.before if redo else edit.after
		if mark.get(edit.field, DEFAULTS[edit.field]) != expected: continue
		var value: Variant = edit.after if redo else edit.before
		if value: mark[edit.field] = value
		else: mark.erase(edit.field)
		if mark.get("start", false) or mark.get("end", false) or mark.get("ending", 0): marks[edit.bar] = mark
		else: marks.erase(edit.bar)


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
