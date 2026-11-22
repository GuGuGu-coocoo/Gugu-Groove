@tool
extends RefCounted
## Source notation is measured once, then clipped independently to each system.
const MUSIC := preload("res://assets/notation/Bravura.otf")
const INK := Color("#272421")
const TEXT_SIZE := 12
const MUSIC_SIZE := 28
const LINE_HEIGHT := 17.0
const STAFF_SPACE := 8.0
const MAX_TEXT_WIDTH := 180.0
const SPAN_KINDS := ["hairpin", "slur", "ending", "lyric_extend", "bracket"]
const ACCENTS := {"accent": 0xE4A0, "marcato": 0xE4AC, "tenuto": 0xE4A4, "staccatissimo": 0xE4A6}
const FERMATAS := {"normal": 0xE4C0, "short": 0xE4C4, "long": 0xE4C6}
const TEMPO_NOTES := {1: 0xECA2, 2: 0xECA3, 4: 0xECA5, 8: 0xECA7, 16: 0xECA9, 32: 0xECAB, 64: 0xECAD}
const DYNAMIC_LETTERS := {"p": 0xE520, "m": 0xE521, "f": 0xE522, "r": 0xE523, "s": 0xE524, "z": 0xE525, "n": 0xE526}
const PRIORITY := {"slur": 0, "accent": 1, "fermata": 1, "chord": 2, "tempo": 3,
	"text": 3, "rehearsal": 4, "ending": 5, "jump": 6, "marker": 6, "dynamic": 0, "hairpin": 0,
	"lyric": 1, "lyric_extend": 1, "bracket": 2, "circled_string": 1}

var _font: Font
var _bars: Array = []
var _times: Array[float] = []
var _items: Array[Dictionary] = []
var _columns := {}
var _ink := {}
var _layouts := {}
var _opening := {}
var _opening_layout := {}
var _tempo_ratio := 1.0
var _has_inline_tempo := false


func configure(track: Dictionary, bars: Array, font: Font) -> void:
	_font = font
	_bars = bars
	_times.clear()
	_items.clear()
	_columns.clear()
	_ink.clear()
	_layouts.clear()
	_has_inline_tempo = false
	var time := 0.0
	for bar: Dictionary in bars:
		_times.append(time)
		time += float(bar.length_beats)
	_times.append(time)
	_tempo_ratio = float(track.get("bpm", 60)) / float(track.get("score_bpm", track.get("bpm", 60)))
	_opening = {"kind": "tempo", "bpm": float(track.get("bpm", 60)) / _tempo_ratio, "unit": 4, "dots": 0}
	_opening_layout = _tempo_layout(_opening)
	if bars.is_empty(): return
	for mark: Dictionary in track.get("score_marks", []):
		if mark.kind == "tempo" and int(mark.bar) == 0 and is_zero_approx(float(mark.beat)):
			_opening = mark
			continue
		if mark.kind == "tempo": _has_inline_tempo = true
		var item := _make_item(mark, mark, mark)
		_items.append(item)
		_add_column(mark, item.ink)
	for span: Dictionary in track.get("score_spans", []):
		if span.kind not in SPAN_KINDS: continue
		var item := _make_item(span, span.start, span.end)
		_items.append(item)
		_add_column(span.start, item.ink)
		_add_column(span.end, Vector2.ZERO)
	_opening_layout = _tempo_layout(_opening)
	_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var order_a := 2.5 if a.source.get("text", "") in ["↓", "↳"] else float(PRIORITY.get(a.source.kind, 3))
		var order_b := 2.5 if b.source.get("text", "") in ["↓", "↳"] else float(PRIORITY.get(b.source.kind, 3))
		if str(a.source.kind).begins_with("lyric") and str(b.source.kind).begins_with("lyric") and a.group != b.group:
			return str(a.group).naturalnocasecmp_to(str(b.group)) < 0
		return a.first < b.first if order_a == order_b else order_a < order_b)


## An opening-only metronome mark lies outside the systems' horizontal layout.
## Only a change of its height, or a tempo mark inside a bar, can move the notes.
func update_opening_tempo(track: Dictionary) -> bool:
	if _has_inline_tempo: return false
	var previous_height := opening_tempo_height()
	var bpm := float(track.get("bpm", 60))
	var source_bpm := float(track.get("score_bpm", bpm))
	_tempo_ratio = bpm / source_bpm
	if not _opening.has("bar"): _opening.bpm = source_bpm
	_opening_layout = _tempo_layout(_opening)
	return is_equal_approx(previous_height, opening_tempo_height())


func bar_columns(bar_index: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for column: Vector2i in _columns.get(bar_index, []): result.append(column)
	return result


func ink(bar_index: int, column: Vector2i) -> Vector2:
	return _ink.get(bar_index, {}).get(column, Vector2.ZERO)


func clearance(start: int, end: int) -> Vector2:
	var layout := _layout(start, end)
	return Vector2(layout.above, layout.below)


func middle_clearance(start: int, end: int) -> float:
	return float(_layout(start, end).middle_height)


func draw_opening_tempo(paper: Control, x: float, y: float) -> void:
	_draw_tempo(paper, _opening, x, y, _opening_layout)


func opening_tempo_width() -> float:
	return float(_opening_layout.width)


func opening_tempo_height() -> float:
	return float(_opening_layout.height)


func _column(point: Dictionary) -> Vector2i:
	return Vector2i(roundi(float(point.beat) * 960), -int(point.get("grace_before", 0)))


func _time(point: Dictionary) -> float:
	return _times[int(point.bar)] + float(point.beat)


func _add_column(point: Dictionary, footprint: Vector2) -> void:
	var bar := int(point.bar)
	var column := _column(point)
	if not _columns.has(bar):
		_columns[bar] = []
		_ink[bar] = {}
	if not _columns[bar].has(column): _columns[bar].append(column)
	var previous: Vector2 = _ink[bar].get(column, Vector2.ZERO)
	_ink[bar][column] = Vector2(maxf(previous.x, footprint.x), maxf(previous.y, footprint.y))


func _glyph_text(mark: Dictionary) -> String:
	var kind := str(mark.kind)
	var below := 1 if mark.get("placement", "above") == "below" else 0
	if kind == "accent": return String.chr(int(ACCENTS.get(mark.get("style", "accent"), 0xE4A0)) + below)
	if kind == "fermata": return String.chr(int(FERMATAS.get(mark.get("style", "normal"), 0xE4C0)) + below)
	var text := str(mark.get("text", ""))
	if kind == "marker":
		return {"Segno": String.chr(0xE047), "Coda": String.chr(0xE048)}.get(text, "")
	if kind != "dynamic": return ""
	var glyphs := ""
	for letter in text:
		if not DYNAMIC_LETTERS.has(letter): return ""
		glyphs += String.chr(DYNAMIC_LETTERS[letter])
	return glyphs


func _text_width(text: String, size := TEXT_SIZE) -> float:
	var width := 0.0
	for line in text.split("\n"):
		width = maxf(width, _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	return width


func _tempo_text(mark: Dictionary) -> String:
	return "= " + String.num(float(mark.bpm) * _tempo_ratio, 2).trim_suffix(".0")


func _text_lines(text: String) -> Array[String]:
	var lines: Array[String] = []
	if text.is_empty(): return lines
	var paragraph := TextParagraph.new()
	paragraph.width = MAX_TEXT_WIDTH
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.add_string(text, _font, TEXT_SIZE)
	for index in paragraph.get_line_count():
		var bounds := paragraph.get_line_range(index)
		lines.append(text.substr(bounds.x, bounds.y - bounds.x).strip_edges())
	return lines


func _tempo_layout(mark: Dictionary) -> Dictionary:
	var text := str(mark.get("text", ""))
	var number_width := 14 + 4 * int(mark.get("dots", 0)) + _text_width(_tempo_text(mark), 15)
	var prefix_width := _text_width(text) + (8 if not text.is_empty() else 0)
	var inline_text := not text.contains("\n") and prefix_width + number_width <= MAX_TEXT_WIDTH
	var lines := _text_lines(text)
	return {"lines": lines, "inline": inline_text, "prefix_width": prefix_width,
		"width": prefix_width + number_width if inline_text else maxf(number_width, _text_width("\n".join(lines))),
		"height": 28.0 if inline_text else 28.0 + lines.size() * LINE_HEIGHT}


func _make_item(source: Dictionary, begin: Dictionary, end: Dictionary) -> Dictionary:
	var kind := str(source.kind)
	var text := str(source.get("text", ""))
	var glyphs := _glyph_text(source)
	var lines := _text_lines(text)
	var width := _text_width("\n".join(lines))
	var height := LINE_HEIGHT * maxi(1, lines.size())
	var tempo_layout := {}
	if not glyphs.is_empty():
		width = MUSIC.get_string_size(glyphs, HORIZONTAL_ALIGNMENT_LEFT, -1, MUSIC_SIZE).x
		height = 22
	if kind == "tempo":
		tempo_layout = _tempo_layout(source)
		width = float(tempo_layout.width)
		height = float(tempo_layout.height)
	if kind == "rehearsal":
		width += 10
		height += 6
	if kind == "slur": height = 20
	if kind in ["hairpin", "lyric_extend"]: height = 16
	if kind == "ending": height = 21
	var align := str(source.get("align", "center" if kind in ["chord", "lyric", "dynamic", "accent", "fermata", "marker"] else "left"))
	var x_offset := float(source.get("offset_x", 0.0)) * STAFF_SPACE
	if align == "center": x_offset -= width / 2
	if align == "right": x_offset -= width
	var footprint := Vector2(maxf(0, -x_offset), maxf(0, x_offset + width) + 4)
	if source.has("measure_x"): footprint = Vector2.ZERO
	if kind in ["slur", "hairpin", "lyric_extend", "bracket"]: footprint = Vector2(4, 12)
	if kind == "lyric" and source.get("syllabic", "") in ["begin", "middle"]: footprint.y += 8
	var side := str(source.get("placement", ""))
	var lower := side.is_empty() and kind in ["lyric", "lyric_extend", "dynamic", "hairpin"]
	var middle := side == "below"
	var y_offset := -float(source.get("offset_y", 0.0)) * STAFF_SPACE
	var clearance_height := height + maxf(0, y_offset if middle or lower else -y_offset)
	var group := "lyric:%s" % str(source.get("verse", 1)) if kind.begins_with("lyric") else "expression"
	return {"source": source, "start": begin, "end": end, "first": _time(begin), "last": _time(end),
		"bar": int(begin.bar), "end_bar": int(end.bar), "width": width, "height": height,
		"glyphs": glyphs, "lines": lines, "tempo_layout": tempo_layout, "ink": footprint,
		"x_offset": x_offset, "y_offset": y_offset, "clearance_height": clearance_height,
		"lower": lower, "middle": middle, "group": group}


func _layout(start: int, end: int) -> Dictionary:
	var key := Vector2i(start, end)
	if _layouts.has(key): return _layouts[key]
	var top: Array[Dictionary] = []
	var middle: Array[Dictionary] = []
	var bottom: Array[Dictionary] = []
	var placed: Array[Dictionary] = []
	for item: Dictionary in _items:
		if int(item.bar) >= end or int(item.end_bar) < start: continue
		var lanes: Array[Dictionary] = middle if item.middle else (bottom if item.lower else top)
		var interval_start := float(item.first)
		var interval_end := float(item.last)
		if item.source.kind in ["hairpin", "lyric_extend", "ending", "bracket"] and interval_end > interval_start:
			interval_start += 0.0001
			interval_end -= 0.0001
		var lane := 0
		while lane < lanes.size():
			var occupied: bool = item.lower and lanes[lane].group != item.group
			for neighbor: Dictionary in lanes[lane].intervals:
				var interval: Vector2 = neighbor.time
				if interval_start > interval.y + 0.00001 or interval_end < interval.x - 0.00001: continue
				if item.source.kind in ["text", "circled_string"] and neighbor.item.source.kind in ["text", "circled_string"] and is_equal_approx(interval_start, interval.x):
					if item.x_offset + item.width + 2 <= neighbor.item.x_offset or neighbor.item.x_offset + neighbor.item.width + 2 <= item.x_offset: continue
					if item.y_offset + item.height + 2 <= neighbor.item.y_offset or neighbor.item.y_offset + neighbor.item.height + 2 <= item.y_offset: continue
				occupied = true
				break
			if not occupied: break
			lane += 1
		if lane == lanes.size(): lanes.append({"height": 0.0, "intervals": [], "group": item.group})
		lanes[lane].height = maxf(float(lanes[lane].height), float(item.clearance_height))
		lanes[lane].intervals.append({"time": Vector2(interval_start, interval_end), "item": item})
		placed.append({"item": item, "lane": lane})
	var top_offsets: Array[float] = []
	var middle_offsets: Array[float] = []
	var bottom_offsets: Array[float] = []
	var above := 0.0
	var middle_height := 0.0
	var below := 0.0
	for lane: Dictionary in top:
		top_offsets.append(above)
		above += float(lane.height) + 4
	for lane: Dictionary in middle:
		middle_offsets.append(middle_height)
		middle_height += float(lane.height) + 4
	for lane: Dictionary in bottom:
		bottom_offsets.append(below)
		below += float(lane.height) + 4
	if below > 0: below += 8
	var result := {"placed": placed, "top": top_offsets, "middle": middle_offsets, "bottom": bottom_offsets,
		"above": above, "below": below, "middle_height": middle_height}
	_layouts[key] = result
	return result


func draw_system(paper: Control, row: Dictionary, columns: Dictionary, anchors: Dictionary) -> void:
	var layout := _layout(int(row.start), int(row.end))
	for placed: Dictionary in layout.placed:
		var item: Dictionary = placed.item
		var source: Dictionary = item.source
		var offset: float = layout.middle[placed.lane] if item.middle else (layout.bottom[placed.lane] if item.lower else layout.top[placed.lane])
		var y := float(row.bottom) + 8 + offset + float(item.height) if item.lower else float(row.mark_top) - offset - 4
		if item.middle:
			y = float(row.get("mark_bottom", float(row.staff_bottom) + 28)) + offset + (4.0 if source.kind in ["slur", "accent", "fermata"] else float(item.height))
		y += float(item.y_offset)
		if source.kind in SPAN_KINDS:
			_draw_span(paper, row, columns, anchors, item, y)
			continue
		var left := _point_x(paper, row, columns, item.start) + 4 + float(item.x_offset)
		if source.has("measure_x"):
			left = _bar_left(paper, row, int(item.bar)) + float(source.measure_x) * STAFF_SPACE + float(item.x_offset)
		if source.kind == "tempo":
			_draw_tempo(paper, source, left, y, item.tempo_layout)
		elif not str(item.glyphs).is_empty():
			paper.draw_string(MUSIC, Vector2(left, y), item.glyphs, HORIZONTAL_ALIGNMENT_LEFT, -1, MUSIC_SIZE, INK)
		else:
			if source.kind == "rehearsal":
				paper.draw_rect(Rect2(left, y - float(item.height) + 4, float(item.width), float(item.height)), INK, false, 1)
				left += 5
			var line_y: float = y - LINE_HEIGHT * (item.lines.size() - 1)
			for line: String in item.lines:
				paper._text(line, left, line_y, TEXT_SIZE)
				line_y += LINE_HEIGHT
			if source.kind == "lyric" and source.get("syllabic", "") in ["begin", "middle"]:
				paper._text("–", left + _text_width(item.lines[-1]) + 3, y, TEXT_SIZE)


func _bar_left(paper: Control, row: Dictionary, bar: int) -> float:
	var left := float(paper.MARGIN + paper.CLEF_WIDTH)
	for index in range(int(row.start), bar): left += float(row.widths[index - int(row.start)])
	return left


func _point_x(paper: Control, row: Dictionary, columns: Dictionary, point: Dictionary) -> float:
	var bar := int(point.bar)
	if bar < int(row.start): return float(paper.MARGIN + paper.CLEF_WIDTH)
	if bar >= int(row.end): return float(row.right) - 3
	var positions: Dictionary = columns[bar]
	var column := _column(point)
	if positions.has(column): return float(positions[column])
	var left := _bar_left(paper, row, bar)
	return left + float(row.widths[bar - int(row.start)]) * float(point.beat) / float(_bars[bar].length_beats)


func _draw_span(paper: Control, row: Dictionary, columns: Dictionary, anchors: Dictionary, item: Dictionary, y: float) -> void:
	var source: Dictionary = item.source
	var left := _point_x(paper, row, columns, item.start) + 4
	var right := _point_x(paper, row, columns, item.end) + 4
	var starts := int(item.bar) >= int(row.start)
	var ends := int(item.end_bar) < int(row.end)
	if not starts: left = float(paper.MARGIN + paper.CLEF_WIDTH)
	if not ends: right = float(row.right) - 3
	if source.kind == "ending":
		if starts and is_zero_approx(float(item.start.beat)): left = _bar_left(paper, row, int(item.bar))
		if ends and is_equal_approx(float(item.end.beat), float(_bars[int(item.end_bar)].length_beats)):
			right = _bar_left(paper, row, int(item.end_bar)) + float(row.widths[int(item.end_bar) - int(row.start)])
		paper._line(left, y - 14, right, y - 14)
		if starts: paper._line(left, y - 14, left, y)
		if ends and bool(source.get("closed", true)): paper._line(right, y - 14, right, y)
		paper._text(str(source.get("text", "")), left + 5, y - 2, TEXT_SIZE)
	elif source.kind == "hairpin":
		if starts: left += _endpoint_width(item, item.start, "dynamic") + 3
		if ends: right -= _endpoint_width(item, item.end, "dynamic") + 3
		var duration := maxf(0.00001, float(item.last) - float(item.first))
		var first := clampf((_times[int(row.start)] - float(item.first)) / duration, 0, 1)
		var last := clampf((_times[int(row.end)] - float(item.first)) / duration, 0, 1)
		if str(source.get("direction", "crescendo")) == "diminuendo":
			first = 1 - first
			last = 1 - last
		var middle := y - 6
		paper._line(left, middle - first * 4, right, middle - last * 4)
		paper._line(left, middle + first * 4, right, middle + last * 4)
	elif source.kind == "lyric_extend":
		if starts: left += _endpoint_width(item, item.start, "lyric") + 3
		if ends: right -= _endpoint_width(item, item.end, "lyric") + 3
		if right > left: paper._line(left, y + 1, right, y + 1, 0.8)
	elif source.kind == "bracket":
		var height := 6.0
		y -= 7.0
		paper._line(left, y, right, y, 0.9)
		if starts and source.get("start_hook", "none") in ["up", "down"]:
			paper._line(left, y, left, y + (-height if source.start_hook == "up" else height), 0.9)
		if ends and source.get("end_hook", "none") in ["up", "down"]:
			paper._line(right, y, right, y + (-height if source.end_hook == "up" else height), 0.9)
	else:
		var direction := 1.0 if item.middle else -1.0
		var first := Vector2(left, y + direction * 8)
		var last := Vector2(right, y + direction * 8)
		if starts: first = _slur_anchor(item.start, source, anchors, Vector2(left, float(row.staff_top))) + Vector2(5, direction * 6)
		if ends: last = _slur_anchor(item.end, source, anchors, Vector2(right, float(row.staff_top))) + Vector2(-5, direction * 6)
		if not starts and ends: first.y = last.y
		if not ends and starts: last.y = first.y
		var span_width := last.x - first.x
		var outside := maxf(first.y, last.y) if item.middle else minf(first.y, last.y)
		var control_y := outside + direction * clampf(span_width * 0.2, 8, 16)
		# A long phrase keeps its reserved lane; short slurs follow their actual notes.
		if span_width > 180 and starts and ends: control_y = y + direction * 17
		for anchor: Dictionary in anchors.values():
			if int(anchor.get("staff", 0)) != int(source.get("staff", 0)) or int(anchor.get("voice", 0)) != int(source.get("voice", 0)): continue
			var obstacle_x := float(anchor.x)
			if anchor.has("stem_y") and bool(anchor.stem_up) != bool(item.middle): obstacle_x += 4 if bool(anchor.stem_up) else -4
			if obstacle_x <= first.x + 3 or obstacle_x >= last.x - 3: continue
			var obstacle_y := float(anchor.staff_y) + direction * 6
			if anchor.has("stem_y") and bool(anchor.stem_up) != bool(item.middle): obstacle_y = float(anchor.stem_y) + direction * 4
			var t := (obstacle_x - first.x) / span_width
			var remaining := 1.0 - t
			var required := (obstacle_y - first.y * remaining * remaining * remaining - last.y * t * t * t) / (3 * remaining * t)
			control_y = maxf(control_y, required) if item.middle else minf(control_y, required)
		var control_a := Vector2(lerpf(first.x, last.x, 1.0 / 3), control_y)
		var control_b := Vector2(lerpf(first.x, last.x, 2.0 / 3), control_y)
		var points := PackedVector2Array()
		for index in 25:
			var t := index / 24.0
			var remaining := 1.0 - t
			points.append(first * remaining * remaining * remaining + 3 * control_a * remaining * remaining * t
				+ 3 * control_b * remaining * t * t + last * t * t * t)
		paper.draw_polyline(points, INK, 1, true)


func _slur_anchor(point: Dictionary, span: Dictionary, anchors: Dictionary, fallback: Vector2) -> Vector2:
	if point.has("note_index") and anchors.has(int(point.note_index)):
		var anchor: Dictionary = anchors[int(point.note_index)]
		if int(anchor.bar) == int(point.bar) and anchor.column == _column(point):
			return Vector2(anchor.x, anchor.staff_y)
	var result := fallback
	var found := false
	for index: int in anchors:
		var anchor: Dictionary = anchors[index]
		if int(anchor.bar) != int(point.bar) or anchor.column != _column(point): continue
		if int(anchor.get("staff", 0)) != int(span.get("staff", 0)) or int(anchor.get("voice", 0)) != int(span.get("voice", 0)): continue
		if not found or float(anchor.staff_y) < result.y:
			result = Vector2(anchor.x, anchor.staff_y)
			found = true
	return result


func _endpoint_width(span: Dictionary, point: Dictionary, kind: String) -> float:
	var half_width := 0.0
	for item: Dictionary in _items:
		if item.source.kind != kind or int(item.bar) != int(point.bar) or _column(item.start) != _column(point): continue
		if int(item.source.get("staff", 0)) != int(span.source.get("staff", 0)): continue
		if kind == "lyric" and item.group != span.group: continue
		half_width = maxf(half_width, float(item.width) / 2)
	return half_width


func _draw_tempo(paper: Control, mark: Dictionary, x: float, y: float, layout: Dictionary) -> void:
	if bool(layout.inline):
		if not layout.lines.is_empty(): paper._text(layout.lines[0], x, y, TEXT_SIZE)
		x += float(layout.prefix_width)
	else:
		var line_y: float = y - 30 - LINE_HEIGHT * (layout.lines.size() - 1)
		for line: String in layout.lines:
			paper._text(line, x, line_y, TEXT_SIZE)
			line_y += LINE_HEIGHT
	var code := int(TEMPO_NOTES.get(int(mark.get("unit", 4)), 0xECA5))
	paper.draw_char(MUSIC, Vector2(x, y - 1), String.chr(code), 32, INK)
	var dots := int(mark.get("dots", 0))
	for dot in dots: paper.draw_circle(Vector2(x + 12 + dot * 4, y - 4), 1.3, INK, true, -1, true)
	paper._text(_tempo_text(mark), x + 14 + dots * 4, y, 15)
