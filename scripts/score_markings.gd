@tool
extends RefCounted
## Source notation is measured once, then clipped independently to each system.
const MUSIC := preload("res://assets/notation/Bravura.otf")
const Locale = preload("res://scripts/ui_locale.gd")
const INK := Color("#272421")
const TEXT_SIZE := 12
const MUSIC_SIZE := 28
const LINE_HEIGHT := 17.0
const STAFF_SPACE := 8.0
const MAX_TEXT_WIDTH := 180.0
const INLINE_DIRECTION_WIDTH := 104.0
const SYSTEM_NOTE_WIDTH := 360.0
const FRAME_CELL := 8.0
const FRAME_GUTTER := 14.0
const FRAME_GAP := 6.0
const FRAME_CAPTION_WIDTH := 224.0
const UPPER_ANNOTATIONS := ["text", "chord", "tempo", "rehearsal", "jump", "marker"]
const SPAN_KINDS := ["hairpin", "slur", "ending", "lyric_extend", "bracket"]
const RHYTHM_LINKS := ["rhythm_beam", "rhythm_tie"]
const ACCENTS := {"accent": 0xE4A0, "marcato": 0xE4AC, "tenuto": 0xE4A4, "staccato": 0xE4A2, "staccatissimo": 0xE4A6}
const FERMATAS := {"normal": 0xE4C0, "short": 0xE4C4, "long": 0xE4C6}
const TEMPO_NOTES := {1: 0xECA2, 2: 0xECA3, 4: 0xECA5, 8: 0xECA7, 16: 0xECA9, 32: 0xECAB, 64: 0xECAD}
const DYNAMIC_LETTERS := {"p": 0xE520, "m": 0xE521, "f": 0xE522, "r": 0xE523, "s": 0xE524, "z": 0xE525, "n": 0xE526}
const PRIORITY := {"slur": 0, "accent": 1, "fermata": 1, "chord": 2, "tempo": 3,
	"text": 3, "rehearsal": 4, "ending": 5, "jump": 6, "marker": 6, "dynamic": 0, "hairpin": 0,
	"lyric": 1, "lyric_extend": 1, "bracket": 2, "circled_string": 1}

var _font: Font
var _navigation_font: FontVariation
var _bars: Array = []
var _times: Array[float] = []
var _items: Array[Dictionary] = []
var _rhythm_links: Array[Dictionary] = []
var _columns := {}
var _ink := {}
var _opening := {}
var _opening_layout := {}
var _tempo_ratio := 1.0
var _has_inline_tempo := false
var _cjk_wrapped_line := RegEx.create_from_string(
	"(?<=[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Po}])\\h*\n\\h*(?=[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Po}])")


static func head_glyph(denominator: int, written_notehead := "") -> int:
	match written_notehead:
		"slash":
			return 0xE102 if denominator == 1 else (0xE103 if denominator == 2 else 0xE100)
		"diamond":
			return 0xE0D8 if denominator == 1 else (0xE0D9 if denominator == 2 else 0xE0DB)
		"x":
			return 0xE0A9
		"none":
			return 0
	return 0xE0A2 if denominator == 1 else (0xE0A3 if denominator == 2 else 0xE0A4)


static func head_has_stem(note: Dictionary) -> bool:
	var head := str(note.get("written_notehead", ""))
	return head != "none" and note.get("written_stem", "none" if head == "slash" else "") != "none"


static func fingering_below_top(head_y: float, staff_bottom: float, space: float) -> float:
	# The lower stem and its beam extend three spaces from the lowest head.
	return maxf(head_y + 3.5 * space, staff_bottom + 0.65 * space)


static func head_on_middle_line(note: Dictionary, rhythm_staff := false) -> bool:
	var head := str(note.get("written_notehead", ""))
	return head in ["slash", "x"] or (head == "diamond" and (rhythm_staff or note.get("written_staff_middle", false)))


static func accidental_glyph(note: Dictionary, alter: int) -> int:
	match note.get("accidental_sign", ""):
		"natural-flat": return 0xE267
		"natural-sharp": return 0xE268
	return [0xE264, 0xE260, 0xE261, 0xE262, 0xE263][clampi(alter + 2, 0, 4)]


static func direction_text(mark: Dictionary) -> String:
	var source := str(mark.get("text", ""))
	var translations: Dictionary = mark.get("translations", {})
	if translations.is_empty(): return source
	var language := str(mark.get("editor_preview_locale", TranslationServer.get_locale()))
	var text := Locale.authored_label(translations, language, source) if not language.is_empty() else source
	if text == source: return source
	for sign: String in ["𝄌", "𝄋"]:
		if source.contains(sign) and not text.contains(sign):
			text = sign + " " + text if source.begins_with(sign) else text + " " + sign
	if source in ["Coda", "Segno"] and mark.get("kind", "") == "marker":
		var sign := "𝄌" if source == "Coda" else "𝄋"
		if not text.contains(sign): text = sign + " " + text
	return text


static func stem_points_up(direction: String, automatic: bool) -> bool:
	return automatic if direction not in ["up", "down"] else direction == "up"


static func shared_beam_key(event: Dictionary) -> Vector3i:
	for note: Dictionary in event.get("notes", []):
		if note.has("written_shared_beam"):
			var beam: Dictionary = note.written_shared_beam
			return Vector3i(int(event.get("staff", 0)), int(beam.group), 1 if beam.stem == "up" else -1)
	return Vector3i.ZERO


static func shared_beams(events: Array) -> Dictionary:
	var groups := {}
	for event: Dictionary in events:
		var key := shared_beam_key(event)
		if key == Vector3i.ZERO: continue
		if not groups.has(key): groups[key] = []
		groups[key].append(event)
	for key: Vector3i in groups.keys():
		var group: Array = groups[key]
		group.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))
		if group.size() < 2 or is_equal_approx(float(group.front().beat), float(group.back().beat)):
			groups.erase(key)
	return groups


static func draw_arpeggio(canvas: Object, x: float, high: float, low: float, ink: Color, scale := 1.0) -> void:
	var height := low - high + 6.0 * scale
	var points := PackedVector2Array()
	var segments := maxi(4, ceili(height / scale))
	for i in range(segments + 1):
		var y := height * float(i) / segments
		points.append(Vector2(x + sin(y / (6.0 * scale) * TAU) * 1.5 * scale, high - 3.0 * scale + y))
	canvas.draw_polyline(points, ink, 1.1 * scale, true)


# Compute one beam line from the outside heads, maintaining clearance at every stem.
static func beam_tips(edges: PackedFloat32Array, up: bool, space: float, slope: bool) -> PackedFloat32Array:
	var tips := PackedFloat32Array()
	var rise := clampf((edges[-1] - edges[0]) * 0.5, -space, space) if slope else 0.0
	var origin := INF if up else -INF
	for i in edges.size():
		var offset := rise * i / maxi(1, edges.size() - 1)
		origin = minf(origin, edges[i] - offset) if up else maxf(origin, edges[i] - offset)
		tips.append(offset)
	origin += (-3.0 if up else 3.0) * space
	for i in tips.size(): tips[i] += origin
	return tips


static func draw_tuplet(canvas: Object, span: Dictionary, ends: Vector2, y: float, space: float,
		font: Font, font_size: int, ink: Color, limits := Vector2(-INF, INF),
		starts_here := true, ends_here := true) -> void:
	if ends.y <= ends.x or ends.y < limits.x or ends.x > limits.y: return
	var direction := -1.0 if span.get("placement", "above") == "below" else 1.0
	var label := str(int(span.number))
	match str(span.get("show_number", "actual")):
		"none": label = ""
		"both": label = "%d:%d" % [int(span.number), int(span.normal)]
	var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var center := (ends.x + ends.y) * 0.5
	var left := maxf(limits.x, ends.x)
	var right := minf(limits.y, ends.y)
	if span.get("bracket", true):
		if span.get("line_shape", "") == "curved":
			var points := PackedVector2Array()
			for i in 17:
				var x := lerpf(left, right, i / 16.0)
				var t := inverse_lerp(ends.x, ends.y, x)
				points.append(Vector2(x, y - direction * (0.33 + 0.46 * sin(t * PI)) * space))
			canvas.draw_polyline(points, ink, maxf(1.0, space * 0.09), true)
		else:
			var gap := width * 0.5 + space * 0.3 if not label.is_empty() else 0.0
			if left < center - gap: canvas.draw_line(Vector2(left, y), Vector2(minf(right, center - gap), y), ink)
			if right > center + gap: canvas.draw_line(Vector2(maxf(left, center + gap), y), Vector2(right, y), ink)
			if starts_here and ends.x >= limits.x: canvas.draw_line(Vector2(ends.x, y), Vector2(ends.x, y + direction * space * 0.6), ink)
			if ends_here and ends.y <= limits.y: canvas.draw_line(Vector2(ends.y, y), Vector2(ends.y, y + direction * space * 0.6), ink)
	if not label.is_empty() and center >= limits.x and center <= limits.y:
		var baseline := y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
		canvas.draw_string(font, Vector2(center - width / 2, baseline), label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)


static func draw_rhythm_link(canvas: Object, kind: String, from_head: Rect2, to_head: Rect2, space: float, ink: Color,
		limits := Vector2(-INF, INF)) -> void:
	var beam := kind == "rhythm_beam"
	var first := Vector2(from_head.end.x - 1, from_head.position.y - space * 2.8) if beam \
		else Vector2(from_head.end.x - space * 0.2, from_head.position.y - space * 0.5)
	var last := Vector2(to_head.end.x - 1, to_head.position.y - space * 2.8) if beam \
		else Vector2(to_head.position.x + space * 0.08, to_head.position.y - space * 0.5)
	var width := last.x - first.x
	if width <= 0: return
	var start_at := clampf((limits.x - first.x) / width, 0, 1)
	var stop_at := clampf((limits.y - first.x) / width, 0, 1)
	if stop_at <= start_at: return
	if beam:
		canvas.draw_line(first.lerp(last, start_at), first.lerp(last, stop_at), ink, space * 0.37, true)
		return
	var points := PackedVector2Array()
	for i in 17:
		var t := lerpf(start_at, stop_at, i / 16.0)
		points.append(first.lerp(last, t) - Vector2(0, sin(t * PI) * space * 0.65))
	canvas.draw_polyline(points, ink, maxf(1.0, space * 0.12), true)


func configure(track: Dictionary, bars: Array, font: Font) -> void:
	_font = font
	_bars = bars
	_times.clear()
	_items.clear()
	_rhythm_links.clear()
	_columns.clear()
	_ink.clear()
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
	for mark: Dictionary in _paper_marks(track.get("score_marks", [])):
		if mark.kind == "tempo" and int(mark.bar) == 0 and is_zero_approx(float(mark.beat)):
			_opening = mark
			continue
		if mark.kind == "tempo": _has_inline_tempo = true
		var item := _make_item(mark, mark, mark)
		_items.append(item)
		# A silent stroke can sit between two attacks and still needs its own column.
		if is_pick_stroke(mark) and mark.text == "(V)":
			_add_column(mark, item.ink)
		elif not item.system_note and not item.upper_annotation:
			_add_column(mark, item.ink)
	for span: Dictionary in track.get("score_spans", []):
		if span.kind in RHYTHM_LINKS:
			_rhythm_links.append(span)
			continue
		if span.kind not in SPAN_KINDS: continue
		var item := _make_item(span, span.start, span.end)
		_items.append(item)
		_add_column(span.start, item.ink)
		_add_column(span.end, Vector2.ZERO)
	_opening_layout = _tempo_layout(_opening)
	_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var order_a := _priority(a.source)
		var order_b := _priority(b.source)
		if str(a.source.kind).begins_with("lyric") and str(b.source.kind).begins_with("lyric") and a.group != b.group:
			return str(a.group).naturalnocasecmp_to(str(b.group)) < 0
		return a.first < b.first if order_a == order_b else order_a < order_b)


static func is_pick_stroke(mark: Dictionary) -> bool:
	return mark.kind == "text" and mark.get("placement", "above") == "above" and mark.get("text", "") in ["Π", "V", "(V)"]


func _priority(source: Dictionary) -> float:
	# Pick strokes occupy the row nearest the notes, then pointers and instructions.
	if is_pick_stroke(source): return 1.5
	# Raised directions above a volta (e.g. beat counts) form a row over its rule.
	if source.kind == "text" and source.get("placement", "above") == "above" \
			and float(source.get("offset_y", 0)) > 0 and int(_bars[int(source.bar)].get("alternate_endings", 0)) != 0:
		return 5.5
	if source.get("text", "") in ["↓", "↳"]: return 2.5
	return float(PRIORITY.get(source.kind, 3))


func _paper_marks(marks: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var frames := {}
	var directions := {}
	for mark: Dictionary in marks:
		if mark.get("legacy_frame_caption", false): continue
		if not mark.has("frame"):
			result.append(mark)
			if mark.kind == "text" and mark.get("placement", "") == "above" \
					and mark.get("align", "left") == "left" and not mark.has("measure_x"):
				var key := Vector4i(int(mark.bar), _column(mark).x, int(mark.get("staff", 0)), int(mark.get("voice", -1)))
				if not directions.has(key): directions[key] = []
				directions[key].append(mark)
			continue
		# Fingerings printed at the same onset stay side by side in one annotation.
		var below: int = 1 if mark.get("placement", "") == "below" else 0
		var key := Vector4i(int(mark.bar), roundi(float(mark.beat) * 960), int(mark.staff), below)
		if not frames.has(key):
			frames[key] = mark.merged({"frames": []})
			result.append(frames[key])
		frames[key].frames.append(mark)
	for point: Vector4i in directions:
		var lines: Array = directions[point]
		# A printed left-pointing arrow links the text block to a preceding diagram.
		# The authored text beat positions the block after the diagram in the source.
		if not str(lines[0].get("text", "")).begins_with("←"): continue
		var preceding := -1
		for key: Vector4i in frames:
			if key.x == point.x and key.z == point.z and key.w == 0 and key.y <= point.y:
				preceding = maxi(preceding, key.y)
		if preceding < 0: continue
		var frame: Dictionary = frames[Vector4i(point.x, preceding, point.z, 0)]
		if frame.has("frame_caption"): continue
		var caption := PackedStringArray()
		for mark: Dictionary in lines:
			caption.append(direction_text(mark))
			result.erase(mark)
		frame["frame_caption"] = "\n".join(caption)
	return result


## An opening-only metronome mark can be updated without laying out the systems again.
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


func draw_opening_tempo(paper: Control, x: float, y: float) -> void:
	if _opening.get("printed", true): _draw_tempo(paper, _opening, x, y, _opening_layout)


func opening_tempo_width() -> float:
	return float(_opening_layout.width) if _opening.get("printed", true) else 0.0


func opening_tempo_height() -> float:
	return float(_opening_layout.height) if _opening.get("printed", true) else 0.0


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
	if kind == "text" and text == "𝄍": return String.chr(0xE500)
	if kind == "rhythm_symbol":
		var code := int({"noteheadSlashVerticalEnds": 0xE100, "noteheadDiamondWhole": 0xE0D8,
			"noteheadDiamondHalf": 0xE0D9, "restQuarter": 0xE4E5}.get(text, 0))
		return String.chr(code) if code else ""
	if kind == "marker":
		return {"Segno": String.chr(0xE047), "Coda": String.chr(0xE048)}.get(text, "") if direction_text(mark) == text else ""
	if kind != "dynamic": return ""
	var glyphs := ""
	for letter in text:
		if not DYNAMIC_LETTERS.has(letter): return ""
		glyphs += String.chr(DYNAMIC_LETTERS[letter])
	return glyphs


func caption_font(font: Font, text: String) -> Font:
	if not text.contains("𝄌") and not text.contains("𝄋"): return font
	if _navigation_font == null or _navigation_font.base_font != font:
		_navigation_font = FontVariation.new()
		_navigation_font.base_font = font
		_navigation_font.fallbacks = [MUSIC]
	return _navigation_font


func _text_width(text: String, size := TEXT_SIZE) -> float:
	var width := 0.0
	for line in text.split("\n"):
		width = maxf(width, caption_font(_font, line).get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	return width


func _tempo_text(mark: Dictionary) -> String:
	return "= " + String.num(float(mark.bpm) * _tempo_ratio, 2).trim_suffix(".0")


func _text_lines(text: String, width := MAX_TEXT_WIDTH) -> Array[String]:
	var lines: Array[String] = []
	if text.is_empty(): return lines
	var paragraph := TextParagraph.new()
	paragraph.width = width
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.add_string(text, caption_font(_font, text), TEXT_SIZE)
	for index in paragraph.get_line_count():
		var bounds := paragraph.get_line_range(index)
		lines.append(text.substr(bounds.x, bounds.y - bounds.x).strip_edges())
	return lines


func _reflow_system_note(text: String) -> String:
	# Source hard wraps fit the original column. Keep paragraph breaks and
	# avoid inserting spaces inside words split across CJK lines.
	var paragraphs := text.replace("\r\n", "\n").split("\n\n")
	for index in paragraphs.size():
		var paragraph := _cjk_wrapped_line.sub(paragraphs[index], "", true)
		paragraphs[index] = paragraph.replace("\n", " ")
	return "\n\n".join(paragraphs)


func _tempo_layout(mark: Dictionary) -> Dictionary:
	var text := direction_text(mark)
	var number_width := 14 + 4 * int(mark.get("dots", 0)) + _text_width(_tempo_text(mark), 15)
	var prefix_width := _text_width(text) + (8 if not text.is_empty() else 0)
	var inline_text := not text.contains("\n") and prefix_width + number_width <= MAX_TEXT_WIDTH
	var lines := _text_lines(text)
	return {"lines": lines, "inline": inline_text, "prefix_width": prefix_width,
		"width": prefix_width + number_width if inline_text else maxf(number_width, _text_width("\n".join(lines))),
		"height": 28.0 if inline_text else 28.0 + lines.size() * LINE_HEIGHT}


func _make_item(source: Dictionary, begin: Dictionary, end: Dictionary) -> Dictionary:
	var kind := str(source.kind)
	var text := direction_text(source)
	var side := str(source.get("placement", ""))
	var source_text := str(source.get("text", ""))
	var source_block := kind == "text" \
		and (source_text.contains("\n") or _text_width(source_text) > INLINE_DIRECTION_WIDTH)
	# A translation can need more space while keeping the source's placement.
	var system_note := source_block or (kind == "text" and text != source_text \
		and (text.contains("\n") or _text_width(text) > INLINE_DIRECTION_WIDTH))
	var glyphs := _glyph_text(source)
	var lines := _text_lines(_reflow_system_note(text), SYSTEM_NOTE_WIDTH) if system_note else _text_lines(text)
	var width := _text_width("\n".join(lines))
	var height := LINE_HEIGHT * maxi(1, lines.size())
	var frames: Array[Dictionary] = []
	var frame_caption := _text_lines(str(source.get("frame_caption", "")), FRAME_CAPTION_WIDTH)
	var caption_width := 0.0
	if source.has("frames"):
		width = 0.0
		height = 0.0
		for chord: Dictionary in source.frames:
			var frame: Dictionary = chord.frame
			var label := str(chord.text) if frame.get("show_name", true) else ""
			var frame_width := maxf(_text_width(label) + 4.0,
				(int(frame.strings) - 1) * FRAME_CELL + 2.0 * FRAME_GUTTER)
			var frame_height := 29.0 + int(frame.frets) * FRAME_CELL
			frames.append({"frame": frame, "label": label, "width": frame_width, "height": frame_height})
			width += frame_width + FRAME_GAP
			height = maxf(height, frame_height)
		width -= FRAME_GAP
		if not frame_caption.is_empty():
			caption_width = FRAME_GAP + _text_width("\n".join(frame_caption))
			width += caption_width
			height = maxf(height, LINE_HEIGHT * frame_caption.size() + 12.0)
	var tempo_layout := {}
	if not glyphs.is_empty():
		width = MUSIC.get_string_size(glyphs, HORIZONTAL_ALIGNMENT_LEFT, -1, MUSIC_SIZE).x
		height = 22
		if source.get("stem_up", false): height = 30
		if source.get("dotted", false): width += 5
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
	var align := str(source.get("align", "center" if is_pick_stroke(source) or kind in ["chord", "lyric", "dynamic", "accent", "fermata", "marker"] else "left"))
	var x_offset := float(source.get("offset_x", 0.0)) * STAFF_SPACE
	if align == "center": x_offset -= (width - caption_width) / 2
	if align == "right": x_offset -= width
	var footprint := Vector2(maxf(0, -x_offset), maxf(0, x_offset + width) + 4)
	if source.has("measure_x"): footprint = Vector2.ZERO
	if kind in ["slur", "hairpin", "lyric_extend", "bracket"]: footprint = Vector2(4, 12)
	if kind == "lyric" and source.get("syllabic", "") in ["begin", "middle"]: footprint.y += 8
	# A bilingual annotation may reduce to a single offset line beside a dynamic.
	# Keep its original horizontal footprint, but allow both on the same row.
	var inline_gloss := system_note and side == "below" and lines.size() == 1 and x_offset > 0
	var lower := (source_block and not inline_gloss and side != "above") or (side.is_empty() and kind in ["lyric", "lyric_extend", "dynamic", "hairpin"])
	var middle := side == "below" and not lower
	var y_offset := 0.0 if source_block and lower else -float(source.get("offset_y", 0.0)) * STAFF_SPACE
	var clearance_height := height + maxf(0, y_offset if middle or lower else -y_offset)
	var group := "lyric:%s" % str(source.get("verse", 1)) if kind.begins_with("lyric") else "expression"
	if system_note: group = "system_note"
	return {"source": source, "start": begin, "end": end, "first": _time(begin), "last": _time(end),
		"bar": int(begin.bar), "end_bar": int(end.bar), "width": width, "height": height,
		"glyphs": glyphs, "lines": lines, "frames": frames, "frame_caption": frame_caption, "tempo_layout": tempo_layout, "ink": footprint,
		"x_offset": x_offset, "y_offset": y_offset, "clearance_height": clearance_height,
		"lower": lower, "middle": middle, "group": group, "system_note": system_note, "inline_gloss": inline_gloss,
		"upper_annotation": not lower and not middle and kind in UPPER_ANNOTATIONS}


func layout_system(row: Dictionary, columns: Dictionary, page_right: float) -> Dictionary:
	var top: Array[Dictionary] = []
	var middle: Array[Dictionary] = []
	var bottom: Array[Dictionary] = []
	var placed: Array[Dictionary] = []
	var ending_lane := -1
	for item: Dictionary in _items:
		if int(item.bar) >= int(row.end) or int(item.end_bar) < int(row.start): continue
		var lanes: Array[Dictionary] = middle if item.middle else (bottom if item.lower else top)
		var left := _point_x(row, columns, item.start) + 4 + float(item.x_offset)
		if item.source.get("paper_only", false) and item.source.get("text", "") == "𝄍":
			# An optional rhythm has its own repeat, even over a repeated main staff.
			left = _bar_left(row, item.bar) + float(row.widths[item.bar - row.start]) * 0.5 + float(item.x_offset)
		elif item.source.has("measure_x"):
			left = _bar_left(row, int(item.bar)) + float(item.source.measure_x) * STAFF_SPACE + float(item.x_offset)
		if item.upper_annotation or item.system_note:
			left = clampf(left, float(row.left), maxf(float(row.left), page_right - float(item.width)))
		var right := left + float(item.width)
		if item.source.kind in SPAN_KINDS:
			right = maxf(right, _point_x(row, columns, item.end) + 4)
		var interval := Vector2(float(item.first), float(item.last))
		if item.source.kind in ["hairpin", "lyric_extend", "ending", "bracket"] and interval.y > interval.x:
			interval += Vector2(0.0001, -0.0001)
		var entry := {"item": item, "time": interval, "horizontal": Vector2(left, right)}
		var lane := lanes.size() if item.system_note and not item.inline_gloss else 0
		# Adjacent endings keep one baseline even when only one contains a fermata.
		if item.source.kind == "ending" and not item.lower and not item.middle:
			if ending_lane < 0: ending_lane = top.size()
			lane = ending_lane
		elif ending_lane >= 0 and item.upper_annotation and item.y_offset < 0:
			lane = ending_lane
		while lane < lanes.size():
			if _lane_fits(lanes[lane], entry): break
			lane += 1
		if lane == lanes.size(): lanes.append({"height": 0.0, "intervals": [], "group": item.group})
		lanes[lane].height = maxf(float(lanes[lane].height), float(item.clearance_height))
		lanes[lane].intervals.append(entry)
		placed.append({"item": item, "lane": lane, "left": left})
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
	return {"placed": placed, "top": top_offsets, "middle": middle_offsets, "bottom": bottom_offsets,
		"above": above, "below": below, "middle_height": middle_height}


func _lane_fits(lane: Dictionary, entry: Dictionary) -> bool:
	var item: Dictionary = entry.item
	if item.lower and lane.group != item.group: return false
	var horizontal: Vector2 = entry.horizontal
	for neighbor: Dictionary in lane.intervals:
		var other: Dictionary = neighbor.item
		var occupied: Vector2 = neighbor.horizontal
		if other.source.kind == "ending" and item.upper_annotation and item.y_offset <= -float(other.height): continue
		# Directions are fitted to the final paper coordinates, never to a new beat column.
		if item.upper_annotation or other.upper_annotation:
			if horizontal.x >= occupied.y + 6.0 or occupied.x >= horizontal.y + 6.0: continue
		elif entry.time.x > neighbor.time.y + 0.00001 or entry.time.y < neighbor.time.x - 0.00001:
			continue
		if item.source.kind == "text" and other.source.kind == "dynamic" and horizontal.x >= occupied.y + 3:
			continue
		if item.source.kind in ["text", "circled_string"] and other.source.kind in ["text", "circled_string"]:
			if not is_equal_approx(entry.time.x, neighbor.time.x) and not (is_pick_stroke(item.source) and is_pick_stroke(other.source)): return false
			if horizontal.y + 2 <= occupied.x or occupied.y + 2 <= horizontal.x: continue
			if item.y_offset + item.height + 2 <= other.y_offset or other.y_offset + other.height + 2 <= item.y_offset: continue
		return false
	return true


func _optional_rhythm_key(point: Dictionary) -> Vector4i:
	return Vector4i(int(point.bar), roundi(float(point.beat) * 960), int(point.staff), int(point.voice))


func draw_system(paper: Control, row: Dictionary, columns: Dictionary, anchors: Dictionary) -> void:
	var layout: Dictionary = row.markings
	var rhythm_offsets := {}
	for placed: Dictionary in layout.placed:
		var item: Dictionary = placed.item
		if item.middle or item.lower or not item.source.get("optional_rhythm", false): continue
		# The complete optional rhythm shares the space reserved by its highest glyph.
		var offset: float = layout.top[placed.lane]
		rhythm_offsets[item.bar] = maxf(offset, float(rhythm_offsets.get(item.bar, 0)))
	var rhythm_heads := {}
	for placed: Dictionary in layout.placed:
		var item: Dictionary = placed.item
		var source: Dictionary = item.source
		var offset: float = layout.middle[placed.lane] if item.middle else (layout.bottom[placed.lane] if item.lower else layout.top[placed.lane])
		if not item.middle and not item.lower and source.get("optional_rhythm", false):
			offset = rhythm_offsets[item.bar]
		var y := float(row.bottom) + 8 + offset + float(item.height) if item.lower else float(row.mark_top) - offset - 4
		if item.middle:
			y = float(row.get("mark_bottom", float(row.staff_bottom) + 28)) + offset + (4.0 if source.kind in ["slur", "accent", "fermata"] else float(item.height))
		y += float(item.y_offset)
		if source.kind in SPAN_KINDS:
			_draw_span(paper, row, columns, anchors, item, y)
			continue
		var left: float = placed.left
		if source.has("_editor_text_key"):
			paper.register_authored_text(Rect2(left, y - float(item.height), item.width, item.height).grow(2), source._editor_text_key)
		if source.kind == "tempo":
			_draw_tempo(paper, source, left, y, item.tempo_layout)
		elif not item.frames.is_empty():
			for box: Dictionary in item.frames:
				_draw_frame(paper, box, Vector2(left, y - float(box.height)))
				left += float(box.width) + FRAME_GAP
			var line_y: float = y - (float(item.height) + LINE_HEIGHT * (item.frame_caption.size() - 1)) * 0.5 + 10.0
			for line: String in item.frame_caption:
				paper._text(line, left, line_y, TEXT_SIZE)
				line_y += LINE_HEIGHT
		elif not str(item.glyphs).is_empty():
			paper.drawing_surface.draw_string(MUSIC, Vector2(left, y), item.glyphs, HORIZONTAL_ALIGNMENT_LEFT, -1, MUSIC_SIZE, INK)
			if source.kind == "rhythm_symbol":
				var dotted := bool(source.get("dotted", false))
				var head_right := left + float(item.width) - (5.0 if dotted else 0.0)
				if source.get("stem_up", false):
					paper._line(head_right - 1, y, head_right - 1, y - STAFF_SPACE * 2.8, 1.05)
				if dotted: paper.drawing_surface.draw_circle(Vector2(head_right + 3, y - STAFF_SPACE / 2), 1.3, INK, true, -1, true)
				if source.get("optional_rhythm", false):
					rhythm_heads[_optional_rhythm_key(source)] = Rect2(left, y, head_right - left, 0)
		else:
			if source.kind == "rehearsal":
				paper.drawing_surface.draw_rect(Rect2(left, y - float(item.height) + 4, float(item.width), float(item.height)), INK, false, 1)
				left += 5
			var line_y: float = y - LINE_HEIGHT * (item.lines.size() - 1)
			for line: String in item.lines:
				if source.get("paper_only", false) and line.ends_with("↘") and paper.bars[item.bar].get("paper_repeat", false):
					paper._text(line.trim_suffix("↘"), left, line_y, TEXT_SIZE)
					var center := _bar_left(row, item.bar) + float(row.widths[item.bar - row.start]) * 0.5
					var mid_y := float(row.staff_top) + 2 * STAFF_SPACE if paper._show_staff else (float(row.tab_top) + float(row.tab_bottom)) * 0.5
					var tip := Vector2(center - 10, mid_y)
					var start := Vector2(minf(left + 10, tip.x - 12), line_y + 4)
					var curve := PackedVector2Array()
					for i in 17:
						curve.append(start.bezier_interpolate(start + Vector2(0, 12), Vector2(start.x, tip.y), tip, i / 16.0))
					paper.drawing_surface.draw_polyline(curve, INK, 1.1, true)
					paper._line(tip.x - 4, tip.y - 2, tip.x, tip.y)
					paper._line(tip.x - 4, tip.y + 2, tip.x, tip.y)
				else:
					paper._text(line, left, line_y, TEXT_SIZE)
				line_y += LINE_HEIGHT
			if source.kind == "lyric" and source.get("syllabic", "") in ["begin", "middle"]:
				paper._text("–", left + _text_width(item.lines[-1]) + 3, y, TEXT_SIZE)

	for span in _rhythm_links:
		var first := _optional_rhythm_key(span.start)
		var last := _optional_rhythm_key(span.end)
		if rhythm_heads.has(first) and rhythm_heads.has(last):
			draw_rhythm_link(paper.drawing_surface, span.kind, rhythm_heads[first], rhythm_heads[last], STAFF_SPACE, INK)


func _draw_frame(paper: Control, box: Dictionary, origin: Vector2) -> void:
	var frame: Dictionary = box.frame
	var grid_width := (int(frame.strings) - 1) * FRAME_CELL
	var grid_origin := origin + Vector2((float(box.width) - grid_width) * 0.5, 25.0)
	paper._text(box.label, origin.x, origin.y + 12.0, TEXT_SIZE, box.width, HORIZONTAL_ALIGNMENT_CENTER)
	draw_chord_frame_grid(paper.drawing_surface, frame, grid_origin, FRAME_CELL,
		paper.get_theme_default_font(), INK, paper.paper_color(), 1.0 / paper.sheet_scale)


# Paper can draw through its vector export adapter as well as a CanvasItem.
func draw_chord_frame_grid(canvas: Object, frame: Dictionary, grid_origin: Vector2, cell: float,
		font: Font, ink: Color, contrast: Color, min_line_width := 1.0) -> void:
	var strings := int(frame.strings)
	var first_fret := int(frame.first_fret)
	var fret_count := int(frame.frets)
	var scale := cell / FRAME_CELL
	var grid_width := (strings - 1) * cell
	var left := grid_origin.x
	var top := grid_origin.y
	var bottom := top + fret_count * cell
	var marker_size := maxi(1, roundi(8.0 * scale))
	var finger_size := maxi(1, roundi(7.0 * scale))
	var grid_line := maxf(0.75 * scale, min_line_width)
	for row in fret_count + 1:
		var y := top + row * cell
		var width := maxf(2.1 * scale, min_line_width) if row == 0 and first_fret == 1 else grid_line
		canvas.draw_line(Vector2(left, y), Vector2(left + grid_width, y), ink, width, true)
	for column in strings:
		var x := left + column * cell
		canvas.draw_line(Vector2(x, top), Vector2(x, bottom), ink, grid_line, true)
	if first_fret != 1:
		var label := str(first_fret)
		canvas.draw_string(caption_font(font, label), Vector2(left - FRAME_GUTTER * scale, top + 7.0 * scale), label,
			HORIZONTAL_ALIGNMENT_RIGHT, (FRAME_GUTTER - 3.0) * scale, marker_size, ink)

	var notes: Array = frame.notes.duplicate()
	notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.string) > int(b.string))
	var barre_starts := {}
	var used := {}
	for note: Dictionary in notes:
		var string := int(note.string)
		var fret := int(note.fret)
		used[string] = true
		var x := left + (strings - string) * cell
		var y := top + (fret - first_fret + 0.5) * cell
		match str(note.get("barre", "")):
			"start": barre_starts[fret] = x
			"stop":
				if barre_starts.has(fret):
					canvas.draw_line(Vector2(float(barre_starts[fret]), y), Vector2(x, y), ink, maxf(3.4 * scale, min_line_width), true)
					barre_starts.erase(fret)
	for note: Dictionary in notes:
		var x := left + (strings - int(note.string)) * cell
		var fret := int(note.fret)
		if fret == 0:
			canvas.draw_circle(Vector2(x, top - 5.5 * scale), 2.3 * scale, ink, false, 0.8 * scale, true)
			continue
		var point := Vector2(x, top + (fret - first_fret + 0.5) * cell)
		var finger := str(note.get("finger", ""))
		var hollow := bool(note.get("unplayed", false))
		canvas.draw_circle(point, 3.4 * scale, contrast if hollow else ink, true, -1, true)
		if hollow:
			canvas.draw_circle(point, 3.3 * scale, ink, false, 0.75 * scale, true)
			if finger.is_empty(): canvas.draw_circle(point, scale, ink, true, -1, true)
		if not finger.is_empty():
			canvas.draw_string(caption_font(font, finger), Vector2(x - cell * 0.5, point.y + 2.3 * scale), finger,
				HORIZONTAL_ALIGNMENT_CENTER, cell, finger_size, ink if hollow else contrast)
	var unplayed := str(frame.get("unplayed_label", ""))
	if unplayed.is_empty(): return
	var unplayed_font := caption_font(font, unplayed)
	for string in range(strings, 0, -1):
		if used.has(string): continue
		var x := left + (strings - string) * cell
		canvas.draw_string(unplayed_font, Vector2(x - cell * 0.5, top - 3.0 * scale), unplayed,
			HORIZONTAL_ALIGNMENT_CENTER, cell, marker_size, ink)


func _bar_left(row: Dictionary, bar: int) -> float:
	var left := float(row.left)
	for index in range(int(row.start), bar): left += float(row.widths[index - int(row.start)])
	return left


func _point_x(row: Dictionary, columns: Dictionary, point: Dictionary) -> float:
	var bar := int(point.bar)
	if bar < int(row.start): return float(row.left)
	if bar >= int(row.end): return float(row.right) - 3
	var positions: Dictionary = columns[bar]
	var column := _column(point)
	if positions.has(column): return float(positions[column])
	var before := Vector2(0, _bar_left(row, bar))
	for key: Vector2i in positions:
		var anchor := Vector2(key.x, float(positions[key]))
		if key.x > column.x:
			return lerpf(before.y, anchor.y, (column.x - before.x) / (anchor.x - before.x))
		before = anchor
	return before.y


func _draw_span(paper: Control, row: Dictionary, columns: Dictionary, anchors: Dictionary, item: Dictionary, y: float) -> void:
	var source: Dictionary = item.source
	var left := _point_x(row, columns, item.start) + 4
	var right := _point_x(row, columns, item.end) + 4
	var starts := int(item.bar) >= int(row.start)
	var ends := int(item.end_bar) < int(row.end)
	if not starts: left = float(row.left)
	if not ends: right = float(row.right) - 3
	if source.kind == "ending":
		if starts and is_zero_approx(float(item.start.beat)): left = _bar_left(row, int(item.bar))
		if ends and is_equal_approx(float(item.end.beat), float(_bars[int(item.end_bar)].length_beats)):
			right = _bar_left(row, int(item.end_bar)) + float(row.widths[int(item.end_bar) - int(row.start)])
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
		paper.drawing_surface.draw_polyline(points, INK, 1, true)


func _slur_anchor(point: Dictionary, span: Dictionary, anchors: Dictionary, fallback: Vector2) -> Vector2:
	if point.has("note_index") and anchors.has(int(point.note_index)):
		var anchor: Dictionary = anchors[int(point.note_index)]
		if int(anchor.bar) == int(point.bar) and anchor.column == _column(point):
			var below: bool = span.get("placement", "above") == "below"
			var y := float(anchor.staff_y)
			if anchor.has("stem_y") and bool(anchor.stem_up) != below:
				y = float(anchor.stem_y)
			if anchor.has("shared_beam_y"):
				# A shared notehead may have stems on both sides.
				y = maxf(y, anchor.shared_beam_y) if below else minf(y, anchor.shared_beam_y)
			return Vector2(anchor.x, y)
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
	paper.drawing_surface.draw_char(MUSIC, Vector2(x, y - 1), String.chr(code), 32, INK)
	var dots := int(mark.get("dots", 0))
	for dot in dots: paper.drawing_surface.draw_circle(Vector2(x + 12 + dot * 4, y - 4), 1.3, INK, true, -1, true)
	paper._text(_tempo_text(mark), x + 14 + dots * 4, y, 15)
