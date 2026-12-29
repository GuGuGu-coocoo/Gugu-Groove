@tool
extends RefCounted
## Read-only notation adapter. All curves and links come from written source data.

const LABEL_SIZE := 10
const TAB_SPACE := 11.0
const BEND_WIDTH := 37.0
const BEND_HEIGHT := 22.0
const LOWER_LABEL_SPACE := 13.0
const INK := Color("#272421")
const HARMONICS := {1: "N.H.", 2: "A.H.", 3: "P.H.", 4: "T.H.", 5: "S.H.", 6: "Fdbk."}
const RANGE_LABELS := {"palm_mute": "P.M.", "let_ring": "let ring"}
const EMPTY_FLAGS := []

var _font: Font
var _entries := {}
var _sources := {}
var _links: Array[Dictionary] = []
var _items: Array[Dictionary] = []
var _layouts := {}
var _bar_times: Array[float] = []
var _column_times: Array[float] = []
var _bars: Array = []
var _strings := 6
var _whammy_columns := {}


func configure(track: Dictionary, bars: Array, font: Font) -> void:
	_font = font
	_bars = bars
	_strings = int(track.get("string_count", 6))
	_entries.clear()
	_sources.clear()
	_links.clear()
	_items.clear()
	_layouts.clear()
	_bar_times.clear()
	_column_times.clear()
	_whammy_columns.clear()
	var played: Array = track.get("notes", [])
	var event_columns := PackedInt32Array()
	var time := 0.0
	var column := -1
	for bar_index in bars.size():
		_bar_times.append(time)
		var previous := Vector2i(-1, -1)
		for event: Dictionary in bars[bar_index].events:
			var beat := float(event.beat)
			var position := Vector2i(roundi(beat * 960), -int(event.get("grace_before", 0)))
			var event_time := time + beat
			if position != previous:
				column += 1
				_column_times.append(event_time)
				previous = position
			event_columns.append(column)
			for note: Dictionary in event.notes:
				var index := int(note.note_index)
				var data: Dictionary = played[index] if index >= 0 and index < played.size() else note
				var entry := {"index": index, "note": note, "data": data, "bar": bar_index,
					"column": column, "time": event_time, "width": Vector2.ZERO}
				_entries[index] = entry
				if data.has("source_note_id"):
					var source_id: int = data.source_note_id
					if not _sources.has(source_id): _sources[source_id] = []
					_sources[source_id].append(index)
		time += float(bars[bar_index].length_beats)
	_bar_times.append(time)
	var ranges := {}
	for index: int in _entries:
		var entry: Dictionary = _entries[index]
		var flags: Array = entry.data.get("techniques", EMPTY_FLAGS)
		if "palm_mute" in flags: ranges["palm_mute"] = true
		if "let_ring" in flags: ranges["let_ring"] = true
		_build_note(entry, flags)
	if ranges.is_empty(): return
	var printed_brackets: Array[Vector2] = []
	for span: Dictionary in track.get("score_spans", []):
		if span.kind != "bracket": continue
		printed_brackets.append(Vector2(
			_bar_times[int(span.start.bar)] + float(span.start.beat),
			_bar_times[int(span.end.bar)] + float(span.end.beat)))
	for flag: String in RANGE_LABELS:
		if ranges.has(flag): _build_range(flag, event_columns, printed_brackets)


func fret_label(note: Dictionary) -> String:
	if not bool(note.get("pitch_required", true)): return "×"
	var label := str(int(note.fret))
	var data: Dictionary = _entries.get(int(note.note_index), {}).get("data", note)
	if int(data.get("harmonic_type", 0)) > 0: label = "<%s>" % label
	return "(%s)" % label if bool(note.get("tie_in", false)) else label


func ink(note: Dictionary) -> Vector2:
	return _entries.get(int(note.note_index), {}).get("width", Vector2.ZERO)


func clearance(start: int, end: int) -> float:
	return float(_layout(start, end).height)


func _width(entry: Dictionary, left: float, right: float) -> void:
	var width: Vector2 = entry.width
	entry.width = Vector2(maxf(width.x, left), maxf(width.y, right))


func _target(entry: Dictionary, source_id: Variant) -> int:
	if source_id == null: return -1
	for index: int in _sources.get(int(source_id), []):
		if int(_entries[index].column) > int(entry.column): return index
	return -1


func _item(entry: Dictionary, kind: String, height: float, text := "") -> Dictionary:
	var item := {"kind": kind, "from": int(entry.index), "to": int(entry.index),
		"start": int(entry.bar), "end": int(entry.bar), "first": float(entry.column),
		"last": float(entry.column), "height": height, "text": text}
	_items.append(item)
	return item


func _build_note(entry: Dictionary, flags: Array) -> void:
	var data: Dictionary = entry.data
	var target := _target(entry, data.get("hammer_destination_id"))
	if target >= 0:
		var label := "H" if int(_entries[target].note.fret) >= int(entry.note.fret) else "P"
		_links.append({"from": int(entry.index), "to": target, "kind": "hammer", "text": label})
		_width(entry, 4, 18)
	var slide := int(data.get("slide_out_type", 0))
	target = _target(entry, data.get("slide_target_id"))
	if slide in [1, 2] and target >= 0:
		_links.append({"from": int(entry.index), "to": target,
			"kind": "legato_slide" if slide == 2 else "slide", "text": ""})
		_width(entry, 4, 18)
	if int(data.get("slide_in_type", 0)) > 0: _width(entry, 18, 4)
	if slide >= 3: _width(entry, 4, 23)
	var points: Array = data.get("bend_points", [])
	if not points.is_empty():
		var lower_label := LOWER_LABEL_SPACE if points.any(func(point: Dictionary): return float(point.semitones) < 0) else 0.0
		var bend := _item(entry, "bend", BEND_HEIGHT + 14 + lower_label)
		bend.points = points
		_width(entry, 5, BEND_WIDTH + 18)
	var whammy: Array = data.get("whammy_points", [])
	if not whammy.is_empty() and not _whammy_columns.has(int(entry.column)):
		_whammy_columns[int(entry.column)] = true
		var lower_label := LOWER_LABEL_SPACE if whammy.any(func(point: Dictionary): return float(point.semitones) < 0) else 0.0
		var item := _item(entry, "whammy", BEND_HEIGHT + 25 + lower_label)
		item.points = whammy
		_width(entry, 5, BEND_WIDTH + 18)
	if int(data.get("vibrato_type", 0)) > 0:
		_item(entry, "vibrato", 9)
		_width(entry, 5, 27)
	var labels: Array[String] = []
	var harmonic := int(data.get("harmonic_type", 0))
	if HARMONICS.has(harmonic): labels.append(HARMONICS[harmonic])
	if "tap" in flags: labels.append("T")
	if "slap" in flags: labels.append("S")
	if "pop" in flags: labels.append("P")
	# Ornament playback is already expanded. A source hint appears only once.
	if "trill" in flags or "tremolo" in flags:
		if not data.has("source_note_id") or int(_sources[int(data.source_note_id)][0]) == int(entry.index):
			if "trill" in flags: labels.append("tr.")
			if "tremolo" in flags: labels.append("trem.")
	if not labels.is_empty():
		var text := " ".join(labels)
		_item(entry, "text", 13, text)
		var half := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x / 2
		_width(entry, maxf(0, half - 4), half + 4)


func _build_range(flag: String, event_columns: PackedInt32Array, printed_brackets: Array[Vector2]) -> void:
	var active := {}
	var first := _items.size()
	var event_index := -1
	for bar_index in _bars.size():
		for event: Dictionary in _bars[bar_index].events:
			event_index += 1
			var voice := Vector2i(int(event.get("staff", 0)), int(event.voice))
			var marked := -1
			var beat := _bar_times[bar_index] + float(event.beat)
			var printed := flag == "let_ring" and printed_brackets.any(func(span: Vector2) -> bool:
				return span.x <= beat and beat < span.y)
			if not printed:
				for note: Dictionary in event.notes:
					var index := int(note.note_index)
					if flag in _entries[index].data.get("techniques", EMPTY_FLAGS):
						marked = index
						break
			if active.has(voice) and (marked < 0 or beat > float(active[voice].end_time) + 0.00001):
				active[voice].end_time = minf(float(active[voice].end_time), beat)
				active.erase(voice)
			if marked < 0: continue
			var end_time := beat + float(event.duration_beats)
			if not active.has(voice):
				var entry: Dictionary = _entries[marked]
				var item := _item(entry, "range", 13, RANGE_LABELS[flag])
				active[voice] = item
				item.end_time = end_time
				var width := _font.get_string_size(item.text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x
				_width(entry, 0, width + 8)
			var run: Dictionary = active[voice]
			run.to = marked
			run.last = float(event_columns[event_index]) + 0.8
			run.end_time = maxf(float(run.end_time), end_time)
	for index in range(first, _items.size()):
		var item: Dictionary = _items[index]
		item.end = _bar_at(float(item.end_time) - 0.00001)
		item.last = maxf(float(item.last), float(_column_times.bsearch(float(item.end_time))) - 0.2)


func _bar_at(time: float) -> int:
	return clampi(_bar_times.bsearch(time, false) - 1, 0, maxi(0, _bars.size() - 1))


func _layout(start: int, end: int) -> Dictionary:
	var key := Vector2i(start, end)
	if _layouts.has(key): return _layouts[key]
	var placed: Array[Dictionary] = []
	var lanes: Array[Dictionary] = []
	var link_space := 0.0
	for link: Dictionary in _links:
		if int(_entries[link.from].bar) < end and int(_entries[link.to].bar) >= start:
			link_space = 13.0
	for item: Dictionary in _items:
		if int(item.start) >= end or int(item.end) < start: continue
		var lane := 0
		while lane < lanes.size():
			var overlap := false
			for interval: Vector2 in lanes[lane].intervals:
				if float(item.first) <= interval.y + 0.1 and float(item.last) >= interval.x - 0.1:
					overlap = true
					break
			if not overlap: break
			lane += 1
		if lane == lanes.size(): lanes.append({"height": 0.0, "intervals": []})
		lanes[lane].height = maxf(float(lanes[lane].height), float(item.height))
		lanes[lane].intervals.append(Vector2(float(item.first), float(item.last)))
		placed.append({"item": item, "lane": lane})
	var height := link_space
	var offsets: Array[float] = []
	for lane: Dictionary in lanes:
		offsets.append(height)
		height += float(lane.height) + 3
	var layout := {"placed": placed, "offsets": offsets, "height": height}
	_layouts[key] = layout
	return layout


func draw_system(paper: Control, row: Dictionary, anchors: Dictionary, tab: float) -> void:
	var layout := _layout(int(row.start), int(row.end))
	for placed: Dictionary in layout.placed:
		var item: Dictionary = placed.item
		var y := tab - 9 - float(layout.offsets[placed.lane])
		if item.kind == "range":
			_draw_range(paper, row, anchors, item, y)
			continue
		if not anchors.has(item.from): continue
		var anchor: Dictionary = anchors[item.from]
		var x := float(anchor.x)
		match item.kind:
			"text":
				var width := _font.get_string_size(item.text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x
				paper._text(item.text, x - width / 2, y, LABEL_SIZE)
			"vibrato": _wave(paper, Vector2(x, y - 3), Vector2(x + 22, y - 3), 1.7)
			"bend", "whammy": _draw_bend(paper, item, x, y)
	for link: Dictionary in _links:
		_draw_link(paper, row, anchors, link, tab)
	for index: int in anchors:
		if not _entries.has(index): continue
		var entry: Dictionary = _entries[index]
		var anchor: Dictionary = anchors[index]
		var data: Dictionary = entry.data
		var inward := int(data.get("slide_in_type", 0))
		var outward := int(data.get("slide_out_type", 0))
		if inward > 0:
			var end := Vector2(float(anchor.left) - 2, float(anchor.y))
			var start := end + Vector2(-11, 5 if inward == 1 else -5)
			paper._line(start.x, start.y, end.x, end.y, 1.1)
		if outward >= 3:
			var start := Vector2(float(anchor.right) + 2, float(anchor.y))
			var end := start + Vector2(13, -5 if outward in [3, 6] else 5)
			if outward >= 5: _wave(paper, start, end, 1.4)
			else: paper._line(start.x, start.y, end.x, end.y, 1.1)
		if "staccato" in data.get("techniques", []):
			paper.drawing_surface.draw_circle(Vector2(float(anchor.x), float(anchor.staff_y) - 8), 1.4, INK, true, -1, true)


func _draw_link(paper: Control, row: Dictionary, anchors: Dictionary, link: Dictionary, tab: float) -> void:
	var origin: Dictionary = _entries[link.from]
	var target: Dictionary = _entries[link.to]
	if int(origin.bar) >= int(row.end) or int(target.bar) < int(row.start): return
	var a := Vector2(float(paper.MARGIN + paper.CLEF_WIDTH + 1), tab + (_strings - 1 - int(origin.note.string)) * TAB_SPACE)
	var b := Vector2(float(row.right) - 2, tab + (_strings - 1 - int(target.note.string)) * TAB_SPACE)
	if anchors.has(link.from): a = Vector2(float(anchors[link.from].right) + 2, float(anchors[link.from].y))
	if anchors.has(link.to): b = Vector2(float(anchors[link.to].left) - 2, float(anchors[link.to].y))
	if b.x <= a.x: return
	if link.kind != "hammer":
		var direction := -1.0 if int(target.note.fret) > int(origin.note.fret) else 1.0
		paper._line(a.x, a.y - 2 * direction, b.x, b.y + 2 * direction, 1.1)
	if link.kind in ["hammer", "legato_slide"]:
		_curve(paper, a + Vector2(0, -3), b + Vector2(0, -3), 6)
		if not str(link.text).is_empty():
			paper._text(link.text, (a.x + b.x) / 2 - 3, minf(a.y, b.y) - 9, LABEL_SIZE)


func _draw_range(paper: Control, row: Dictionary, anchors: Dictionary, item: Dictionary, y: float) -> void:
	var left := float(paper.MARGIN + paper.CLEF_WIDTH + 1)
	if anchors.has(item.from): left = float(anchors[item.from].x) - 3
	var right := _time_x(paper, row, anchors, float(item.end_time))
	var width := _font.get_string_size(item.text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x
	paper._text(item.text, left, y, LABEL_SIZE)
	var x := left + width + 4
	while x < right - 1:
		paper._line(x, y - 3, minf(x + 3, right), y - 3, 0.9)
		x += 6
	if float(item.end_time) <= _bar_times[int(row.end)] + 0.00001 and right > left + width:
		paper._line(right, y - 3, right, y + 1, 0.9)


func _time_x(paper: Control, row: Dictionary, anchors: Dictionary, time: float) -> float:
	if time >= _bar_times[int(row.end)]: return float(row.right) - 3
	var bar_index := _bar_at(time)
	var left := float(paper.MARGIN + paper.CLEF_WIDTH)
	for index in range(int(row.start), bar_index): left += float(row.widths[index - int(row.start)])
	var right := left + float(row.widths[bar_index - int(row.start)]) - 5
	var before := Vector2(_bar_times[bar_index], left + 5)
	var after := Vector2(_bar_times[bar_index + 1], right)
	for index: int in anchors:
		var entry: Dictionary = _entries[index]
		if int(entry.bar) != bar_index: continue
		var t := float(entry.time)
		if t <= time and t >= before.x: before = Vector2(t, float(anchors[index].right) + 3)
		if t >= time and t < after.x: after = Vector2(t, float(anchors[index].left) - 3)
	if is_equal_approx(before.x, after.x): return after.y
	return lerpf(before.y, after.y, clampf((time - before.x) / (after.x - before.x), 0, 1))


func _draw_bend(paper: Control, item: Dictionary, x: float, bottom: float) -> void:
	var points: Array = item.points
	var maximum := 0.0
	var minimum := 0.0
	for point: Dictionary in points:
		maximum = maxf(maximum, float(point.semitones))
		minimum = minf(minimum, float(point.semitones))
	# Negative amounts sit below their valley, outside the pitch curve.
	if minimum < 0: bottom -= LOWER_LABEL_SPACE
	var scale := BEND_HEIGHT / maxf(1.0, maximum - minimum)
	var zero := bottom - 3 + minimum * scale
	var vertices := PackedVector2Array()
	for point: Dictionary in points:
		vertices.append(Vector2(x + 5 + float(point.offset) / 60.0 * BEND_WIDTH,
			zero - float(point.semitones) * scale))
	# A raised first source point denotes a pre-bend, not a fresh sounded bend.
	if absf(float(points[0].semitones)) > 0.01:
		var start := Vector2(vertices[0].x, zero)
		paper._line(start.x, start.y, vertices[0].x, vertices[0].y, 1.0)
		_arrow(paper, start, vertices[0])
	for i in range(1, vertices.size()):
		paper._line(vertices[i - 1].x, vertices[i - 1].y, vertices[i].x, vertices[i].y, 1.0)
		if not is_equal_approx(vertices[i - 1].y, vertices[i].y): _arrow(paper, vertices[i - 1], vertices[i])
	for i in points.size():
		var amount := float(points[i].semitones)
		var before := float(points[i - 1].semitones) if i > 0 else amount
		var after := float(points[i + 1].semitones) if i + 1 < points.size() else amount
		if is_zero_approx(amount): continue
		if (i == 0 and not is_zero_approx(amount)) or (amount != before and (i + 1 == points.size() or signf(amount - before) != signf(after - amount))):
			var label_y := vertices[i].y + LABEL_SIZE + 2 if amount < 0 else vertices[i].y - 3
			paper._text(bend_amount(amount), vertices[i].x - 3, label_y, LABEL_SIZE)
	if item.kind == "whammy":
		paper._text("w/bar", x - 3, bottom - BEND_HEIGHT - 14, LABEL_SIZE)
	else:
		# Each simultaneous bend keeps its own string identity and annotation lane.
		var string := _strings - int(_entries[item.from].note.string)
		paper.drawing_surface.draw_circle(Vector2(x - 1, bottom - 5), 4.4, INK, false, 0.8, true)
		paper._text(str(string), x - 3.4, bottom - 2.4, 7)


static func bend_amount(semitones: float) -> String:
	var quarters := roundi(absf(semitones) * 2)
	if not is_equal_approx(absf(semitones) * 2, float(quarters)):
		return String.num(semitones / 2.0, 3).rstrip("0").rstrip(".")
	if quarters == 0: return "0"
	# Split the label into whole tones and the remaining quarter-tone fraction.
	@warning_ignore("integer_division")
	var whole := quarters / 4
	var fraction: String = ["", "¼", "½", "¾"][quarters % 4]
	return ("−" if semitones < 0 else "") + (str(whole) if whole > 0 else "") + fraction


func _arrow(paper: Control, start: Vector2, end: Vector2) -> void:
	var direction := (end - start).normalized()
	var normal := Vector2(-direction.y, direction.x)
	var a := end - direction * 3 + normal * 1.7
	var b := end - direction * 3 - normal * 1.7
	paper._line(a.x, a.y, end.x, end.y, 1.0)
	paper._line(b.x, b.y, end.x, end.y, 1.0)


func _curve(paper: Control, start: Vector2, end: Vector2, lift: float) -> void:
	var points := PackedVector2Array()
	for i in 17:
		var t := i / 16.0
		points.append(start.lerp(end, t) - Vector2(0, sin(t * PI) * lift))
	paper.drawing_surface.draw_polyline(points, INK, 1.0, true)


func _wave(paper: Control, start: Vector2, end: Vector2, amplitude: float) -> void:
	var count := maxi(4, ceili(start.distance_to(end) * 2))
	var points := PackedVector2Array()
	for i in count + 1:
		var t := float(i) / count
		points.append(start.lerp(end, t) + Vector2(0, sin(t * start.distance_to(end) * PI / 2.5) * amplitude))
	paper.drawing_surface.draw_polyline(points, INK, 1.0, true)
