extends RefCounted
## The same grouping drives the live staff and the first MusicXML beam level.

static func group_length(numerator: int, denominator: int, beats: int) -> float:
	var beat := 4.0 / float(denominator)
	if numerator > 3 and numerator % 3 == 0 and denominator >= 8: beat *= 3
	return beat * beats


static func xml_marks(bar: Array, length: float, quarter_units: int) -> void:
	var onsets := PackedFloat64Array()
	var breaks := PackedByteArray()
	var units := 0
	for event: Dictionary in bar:
		var eighth: bool = event.units == quarter_units / 2 and not event.voices.is_empty() \
			and not event.has("triplet_index") and not event.has("tuplet_stack") and event.get("rhythm_head") != "slash"
		onsets.append(float(units) / quarter_units if eighth else -1.0)
		breaks.append(int(event.get("beam_break", false)))
		units += int(event.units)
	for group: Vector2i in _groups(onsets, breaks, length):
		if group.x == group.y:
			bar[group.x]["isolated_eighth"] = true
			continue
		for i in range(group.x, group.y + 1):
			bar[i]["eighth_beam"] = "begin" if i == group.x else ("end" if i == group.y else "continue")


static func apply_to_paper(bar: Dictionary, length: float) -> void:
	var onsets := PackedFloat64Array()
	var breaks := PackedByteArray()
	for event: Dictionary in bar.events:
		var eighth: bool = is_equal_approx(float(event.duration_beats), 0.5) and event.notes.any(
			func(head: Dictionary) -> bool: return head.get("written_stem", "") != "none")
		onsets.append(float(event.beat) if eighth else -1.0)
		breaks.append(int(event.get("beam_break", false)))
	for group: Vector2i in _groups(onsets, breaks, length):
		for i in range(group.x, group.y + 1):
			for head: Dictionary in bar.events[i].notes: head.written_rhythm_beam = group.x


## A rest or longer note ends the previous beam even inside the same beat group.
static func _groups(onsets: PackedFloat64Array, breaks: PackedByteArray, length: float) -> Array[Vector2i]:
	var groups: Array[Vector2i] = []
	var first := 0
	while first < onsets.size():
		if onsets[first] < 0:
			first += 1
			continue
		var boundary := (floorf((onsets[first] + 0.000001) / length) + 1.0) * length
		var end := first
		while end + 1 < onsets.size() and onsets[end + 1] < boundary - 0.000001 and is_equal_approx(onsets[end + 1], onsets[end] + 0.5):
			end += 1
		if end > first:
			var group_start := first
			for i in range(first + 1, end + 1):
				if breaks[i]:
					groups.append(Vector2i(group_start, i - 1))
					group_start = i
			groups.append(Vector2i(group_start, end))
		first = end + 1
	return groups
