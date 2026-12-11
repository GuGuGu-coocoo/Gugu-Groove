extends RefCounted
## Plans byte-local tie/slur edits on written noteheads without rebuilding their notation.

const EPSILON := 0.000001


static func plan(notes: Array, timing: Dictionary, kind: String, first: int, last: int) -> Dictionary:
	var origin: Dictionary = notes[first]
	var start: Dictionary = timing.get(origin._start, {})
	if start.is_empty(): return {}
	if kind == "tie" and last == -1:
		for i in notes.size():
			var candidate: Dictionary = notes[i]
			if candidate.midi != origin.midi: continue
			var at: Dictionary = timing.get(candidate._start, {})
			if _same_lane(start, at) and absf(float(at.onset) - float(start.end)) < EPSILON:
				if last != -1: return {} # Two unison destinations in the same voice.
				last = i
	if last not in range(notes.size()): return {}
	var target: Dictionary = notes[last]
	var finish: Dictionary = timing.get(target._start, {})
	if not _same_lane(start, finish) or float(finish.onset) <= float(start.onset) + EPSILON: return {}
	var patches: Array
	if kind == "tie":
		if origin.midi != target.midi or absf(float(start.end) - float(finish.onset)) >= EPSILON: return {}
		patches = _tie(origin, target)
	else:
		patches = _slur(notes, timing, first, last)
	return {} if patches.is_empty() else {"patches": patches, "last": last}


static func _same_lane(a: Dictionary, b: Dictionary) -> bool:
	return not b.is_empty() and a.voice == b.voice and a.staff == b.staff


static func _tie(origin: Dictionary, target: Dictionary) -> Array:
	var starts := _tie_marks(origin, "start")
	var stops := _tie_marks(target, "stop")
	if starts.is_empty() != stops.is_empty(): return []
	if not starts.is_empty(): return _remove(starts + stops)
	var patches := []
	for endpoint in [origin, target]:
		var type := "start" if endpoint.index == origin.index else "stop"
		var after_duration: int = endpoint._after_duration
		for mark: Dictionary in endpoint.get("_line_marks", []):
			if mark.tag == "tie" and mark.type == "stop" and type == "start":
				after_duration = maxi(after_duration, mark.to)
		var prefix: String = endpoint._prefix
		var sound := '<%stie type="%s"/>' % [prefix, type]
		var display := _notation(endpoint, "tied", type, 0)
		if display.from == after_duration:
			display.text = sound + str(display.text)
		else:
			patches.append({"from": after_duration, "to": after_duration, "text": sound})
		patches.append(display)
	return patches


static func _tie_marks(note: Dictionary, type: String) -> Array:
	return note.get("_line_marks", []).filter(func(mark: Dictionary) -> bool:
		return mark.tag in ["tie", "tied"] and mark.type == type)


static func _slur(notes: Array, timing: Dictionary, first: int, last: int) -> Array:
	var left: float = timing[notes[first]._start].onset
	var right: float = timing[notes[last]._start].onset
	var marks := []
	for head: Dictionary in notes:
		if head.part_id != notes[first].part_id: continue
		for mark: Dictionary in head.get("_line_marks", []):
			if mark.tag != "slur": continue
			# Notes without measurable duration (e.g. grace notes) can still
			# carry slurs. Reserve their number but never remove those marks.
			var at: Dictionary = timing.get(head._start, {})
			marks.append({"head": head.index, "at": float(at.get("onset", -1.0)), "mark": mark})
	marks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.at != b.at: return a.at < b.at
		if a.head == b.head and a.mark.type != b.mark.type: return a.mark.type == "stop"
		return a.mark.from < b.mark.from)
	var active := {}
	var reserved := {}
	var exact := []
	for entry: Dictionary in marks:
		var mark: Dictionary = entry.mark
		var number: int = mark.number
		match str(mark.type):
			"start":
				if active.has(number) or float(entry.at) < 0: reserved[number] = true
				active[number] = {"head": entry.head, "at": entry.at, "marks": [mark]}
			"continue":
				if active.has(number): active[number].marks.append(mark)
				else: reserved[number] = true
			"stop":
				if not active.has(number):
					reserved[number] = true
					continue
				var opening: Dictionary = active[number]
				active.erase(number)
				if float(opening.at) <= right and float(entry.at) >= left: reserved[number] = true
				if opening.head == first and entry.head == last:
					exact.append(opening.marks + [mark])
			_: reserved[number] = true
	if exact.size() > 1: return []
	if exact.size() == 1: return _remove(exact[0])
	for number in range(1, 17):
		if not reserved.has(number) and not active.has(number):
			return [_notation(notes[first], "slur", "start", number), _notation(notes[last], "slur", "stop", number)]
	return []


static func _notation(note: Dictionary, element: String, type: String, number: int) -> Dictionary:
	var prefix: String = note._prefix
	var attributes := ' type="%s"' % type
	if number: attributes += ' number="%d"' % number
	var tag := '<%s%s%s/>' % [prefix, element, attributes]
	var at: int = note.get("_notation_end", note._position_notations)
	if not note.has("_notation_end"):
		tag = "<%snotations>%s</%snotations>" % [prefix, tag, prefix]
	elif type == "stop":
		for mark: Dictionary in note.get("_line_marks", []):
			if mark.tag == element and mark.type == "start": at = mini(at, mark.from)
	return {"from": at, "to": at, "text": tag}


static func _remove(marks: Array) -> Array:
	var patches := []
	for mark: Dictionary in marks:
		patches.append({"from": mark.from, "to": mark.to, "text": ""})
	return patches
