@tool
extends Control
## Printed pages in reading order. Notation uses unscaled paper coordinates.

const DrumNotation := preload("res://scripts/drum_notation.gd")
const Written = preload("res://scripts/score_notation.gd")
const PitchSpelling := preload("res://scripts/score_pitch_spelling.gd")
const MUSIC := preload("res://assets/notation/Bravura.otf")
const Techniques := preload("res://scripts/score_techniques.gd")
const Markings := preload("res://scripts/score_markings.gd")
const Instruments := preload("res://scripts/midi_instruments.gd")
const PAGE_WIDTH := 680.0
const PAGE_HEIGHT := 900.0
const PAGE_GAP := 18.0
const BARS_PER_ROW := 4
const CLEF_WIDTH := 34.0
const MIN_NOTE_ADVANCE := 13.0
const MARGIN := 33.0
const SPACE := 8.0
const GRACE_SCALE := 0.7
const TAB_SPACE := 11.0
const MUSIC_SIZE := 32 # Bravura uses four staff spaces per em.
# An editable first system leaves room for upper ledger lines and a chord
# symbol, and for the low E below the staff. Unusual notation can still grow.
const EDITOR_FIRST_STAFF_CLEARANCE := 104.0
const EDITOR_FIRST_TAB_OFFSET := 100.0
const PAPER := Color("#fffcf5")
const INK := Color("#272421")
const SECONDARY := Color("#635d55")
const RULE := Color("#635f57")
const PREVIEW_SELECTION := Color("#248448")
const PREVIEW_CURSOR := Color("#126ea0")
const NATURAL_PITCHES := PitchSpelling.NATURALS
const ACCIDENTAL_PARENS := [0xE26A, 0xE26B]
const SIGN_WIDTH := 8.0
const FINGER_SIZE := 10
const BEFORE_GRACE_NOTES := -2147483648
const TONES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
# Movable-do names in circle-of-fifths order, from seven flats to seven sharps.
const DO_NAMES := ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"]
const LA_NAMES := ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯", "G♯", "D♯", "A♯"]

@export var compact_editor_header := false
var print_background := false
## Screen, bitmap print and vector print share the same page engraving commands.
var _print_canvas: Object
var drawing_surface: Object:
	get: return self if _print_canvas == null else _print_canvas
var print_page_breaks: Dictionary = {}

var bars: Array = []
var _written_bar_starts := PackedFloat64Array()
var pages: Array = []
var _page_transform := Transform2D.IDENTITY
var _paper_width := PAGE_WIDTH
var _system_page_width := PAGE_WIDTH
var _layouts: Array[Dictionary] = []
var _bar_regions: Array[Rect2] = []
var _bar_pages := PackedInt32Array()
var _layout_font: Font
var _first_visible := 0
var _last_visible := 0
var sheet_scale := 1.0
var pages_per_row := 1
var _song: Dictionary
var _track: Dictionary
var _strings := 6
var _bass := false
var _draft_instrument := ""
var _staff_octave_offset := 1
var _requested_notation := ""
var _can_show_tab := true
var _show_staff := true
var _show_tab := true
var _rhythm_staff := false
var _written_notation := Written.new()
var _tied_spellings := {}
var _techniques := Techniques.new()
var _markings := Markings.new()
var _tuplets: Array[Dictionary] = []
var _tuplet_indices_by_bar := {}
var _source_endings := false
var _opening_extra := 0.0
var _finger_ink := {}
var _fret_widths := {}
var _music_widths := {}
var _editor_empty_message := ""
var _authored_text_hits: Dictionary[Rect2, String] = {}


func _ready() -> void:
	pass


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		queue_redraw()
	var translated_marks: bool = what == NOTIFICATION_TRANSLATION_CHANGED and _track.get("score_marks", []).any(
		func(mark: Dictionary) -> bool: return mark.has("translations"))
	var font_changed := what == NOTIFICATION_THEME_CHANGED and get_theme_default_font() != _layout_font
	if not bars.is_empty() and (translated_marks or font_changed):
		_paginate()
		_first_visible = mini(_first_visible, pages.size() - 1)
		_last_visible = mini(_last_visible, pages.size() - 1)
		set_zoom(sheet_scale)


func set_track(song: Dictionary, track: Dictionary, changed: bool) -> void:
	var tempo_changed := not is_equal_approx(float(track.get("bpm", 60)), float(_track.get("bpm", 60)))
	_song = song
	_track = track
	if changed:
		bars = track.get("score_bars", [])
		_written_bar_starts.resize(bars.size())
		var beat := 0.0
		for index in bars.size():
			beat = float(bars[index].get("beat", beat))
			_written_bar_starts[index] = beat
			beat += float(bars[index].length_beats)
		_strings = int(track.get("string_count", 6))
		if compact_editor_header and _strings == 0 and not bars.is_empty():
			_strings = track.get("tuning", []).size()
		_bass = int(track.get("program", -1)) in range(32, 40)
		_draft_instrument = str(track.get("draft_instrument", ""))
		if not compact_editor_header and track.get("playable", true) == false and _strings == 0:
			_draft_instrument = "drums" if track.get("percussion", false) else "keyboard"
		var unfretted := _draft_instrument in ["keyboard", "drums"]
		_staff_octave_offset = 0 if unfretted else 1
		_rhythm_staff = _is_rhythm_slash_score()
		var marks: Array = track.get("score_marks", [])
		_can_show_tab = not unfretted and not _rhythm_staff and not marks.any(func(mark: Dictionary) -> bool:
			return mark.kind == "rhythm_symbol" and not mark.get("optional_rhythm", false))
		_apply_notation_visibility()
		_paginate()
		_first_visible = 0
		_last_visible = 0
		set_zoom(sheet_scale)
	elif tempo_changed and not _markings.update_opening_tempo(track):
		_paginate()
		_first_visible = mini(_first_visible, maxi(0, pages.size() - 1))
		_last_visible = mini(_last_visible, maxi(0, pages.size() - 1))
		set_zoom(sheet_scale)
	queue_redraw()


func set_notation_mode(mode: String) -> void:
	if _requested_notation == mode: return
	_requested_notation = mode
	_apply_notation_visibility()
	if bars.is_empty(): return
	_paginate()
	_first_visible = mini(_first_visible, maxi(0, pages.size() - 1))
	_last_visible = mini(_last_visible, maxi(0, pages.size() - 1))
	set_zoom(sheet_scale)


func can_show_tab() -> bool:
	return _can_show_tab


func _apply_notation_visibility() -> void:
	_show_tab = _can_show_tab and _requested_notation != "staff"
	_show_staff = not _can_show_tab or _requested_notation != "tab"


func _is_rhythm_slash_score() -> bool:
	# Slash-only accompaniments were written without pitches. The playable
	# voicings must not appear as an additional staff in the paper preview.
	var has_slash := false
	for bar: Dictionary in bars:
		for event: Dictionary in bar.events:
			for note: Dictionary in event.notes:
				match str(note.get("written_notehead", "")):
					"slash": has_slash = true
					"diamond": has_slash = has_slash or note.get("written_staff_middle", false)
					"none", "x": continue
					_: return false
	return has_slash


func set_zoom(value: float) -> void:
	sheet_scale = value
	var count := maxi(1 if compact_editor_header else 0, pages.size())
	var height := page_top(count - 1) + PAGE_HEIGHT * value if count > 0 else 0.0
	custom_minimum_size = Vector2(_reading_width() * value, height)
	queue_redraw()


func set_pages_per_row(count: int) -> void:
	if pages_per_row == count: return
	pages_per_row = count
	set_zoom(sheet_scale)


func _reading_width() -> float:
	return 2.0 * _paper_width + PAGE_GAP if pages_per_row == 2 and pages.size() > 1 else _paper_width


func fit_width() -> float:
	return _reading_width() if pages_per_row == 2 and pages.size() > 1 else _system_page_width


func set_editor_empty_message(message: String) -> void:
	if _editor_empty_message == message: return
	_editor_empty_message = message
	queue_redraw()


func page_top(index: int) -> float:
	@warning_ignore("integer_division")
	var row := index / pages_per_row
	return row * (PAGE_HEIGHT + PAGE_GAP) * sheet_scale


func page_origin(index: int) -> Vector2:
	return Vector2(index % pages_per_row * (_paper_width + PAGE_GAP) * sheet_scale, page_top(index))


func page_row_start(index: int) -> int:
	return index - index % pages_per_row


func print_projection() -> Dictionary:
	return {"song": _song.duplicate(true), "track": _track.duplicate(true),
		"notation": _requested_notation, "compact_header": compact_editor_header,
		"font": get_theme_default_font()}


func printed_dimensions() -> Vector2:
	return Vector2(_paper_width, PAGE_HEIGHT)


func paper_color() -> Color:
	return Color.WHITE if print_background else PAPER


func page_at(y: float) -> int:
	var first := floori(y / ((PAGE_HEIGHT + PAGE_GAP) * sheet_scale)) * pages_per_row
	return clampi(first, 0, page_row_start(maxi(0, pages.size() - 1)))


func page_at_position(point: Vector2) -> int:
	if pages.is_empty() or point.x < 0.0 or point.y < 0.0: return -1
	var column := floori(point.x / ((_paper_width + PAGE_GAP) * sheet_scale))
	var page := page_at(point.y) + column
	if column >= pages_per_row or page >= pages.size(): return -1
	var local := (point - page_origin(page)) / sheet_scale
	return page if local.x < _paper_width and local.y < PAGE_HEIGHT else -1


func set_visible_region(top: float, height: float) -> void:
	var first := page_at(top)
	var last := mini(maxi(0, pages.size() - 1), page_at(top + height) + pages_per_row - 1)
	if first == _first_visible and last == _last_visible: return
	_first_visible = first
	_last_visible = last
	queue_redraw()


func bar_at_position(local_position: Vector2) -> int:
	var page := page_at_position(local_position)
	if page < 0: return -1
	var unscaled := (local_position - _page_display_offset(page)) / sheet_scale
	for row: Dictionary in pages[page]:
		for index in range(row.start, row.end):
			if _bar_regions[index].has_point(unscaled): return index
	return -1


func bar_region(index: int) -> Rect2:
	if index < 0 or index >= _bar_regions.size(): return Rect2()
	var region := _bar_regions[index]
	return Rect2(region.position * sheet_scale + _page_display_offset(bar_page(index)), region.size * sheet_scale)


func bar_page(index: int) -> int:
	return _bar_pages[index] if index >= 0 and index < _bar_pages.size() else -1


func _page_display_offset(index: int) -> Vector2:
	return page_origin(index) - Vector2(0.0, index * (PAGE_HEIGHT + PAGE_GAP) * sheet_scale)


func draw_preview_cursor(canvas: Control, selected_bar: int, playing_bar: int, local_beat: float, next_bar: int) -> void:
	var selection := bar_region(selected_bar).grow(-sheet_scale)
	var playback := bar_region(playing_bar).grow(-sheet_scale)
	if selection.has_area(): canvas.draw_rect(selection, Color(PREVIEW_SELECTION, 0.14))
	if playback.has_area(): canvas.draw_rect(playback, Color(PREVIEW_CURSOR, 0.16))
	if selection.has_area():
		var marker := Rect2(selection.position, Vector2(maxf(2.0, 2.5 * sheet_scale), selection.size.y))
		canvas.draw_rect(marker, PREVIEW_SELECTION)
	if not playback.has_area(): return
	var x := preview_cursor_x(playing_bar, local_beat, next_bar)
	var guide_top := Vector2(x, playback.position.y + 6.0 * sheet_scale)
	var guide_bottom := Vector2(x, playback.end.y - 6.0 * sheet_scale)
	var width := maxf(2.0, 2.5 * sheet_scale)
	canvas.draw_line(guide_top, guide_bottom, Color(PAPER, 0.85), width + 2.0, true)
	canvas.draw_line(guide_top, guide_bottom, PREVIEW_CURSOR, width, true)
	canvas.draw_circle(guide_top, maxf(2.0, 3.0 * sheet_scale), PREVIEW_CURSOR, true, -1.0, true)


func preview_cursor_x(index: int, local_beat: float, next_bar := -1) -> float:
	return page_origin(bar_page(index)).x + _playhead_x(index, local_beat, next_bar) * sheet_scale


func _playhead_start_x(index: int) -> float:
	var layout := _layouts[index]
	return float(layout.columns.get(Vector2i.ZERO, _bar_regions[index].position.x + float(layout.header.inset)))


func _playhead_x(index: int, local_beat: float, next_bar := -1) -> float:
	var region := _bar_regions[index]
	var positions: Dictionary = _layouts[index].columns
	var previous_beat := 0.0
	var previous_x := _playhead_start_x(index)
	var end_beat := float(bars[index].length_beats)
	if end_beat <= 0.0: return previous_x
	var beat := clampf(local_beat, 0.0, end_beat)
	var end_tick := roundi(end_beat * 960.0)
	# Sounding beats stay aligned to the printed columns. On the same system,
	# the last beat interval also traverses the gap to the next measure's start.
	for column: Vector2i in positions:
		if column.y != 0 or column.x <= 0 or column.x >= end_tick: continue
		var next_beat := float(column.x) / 960.0
		var next_x := float(positions[column])
		if beat <= next_beat:
			return remap(beat, previous_beat, next_beat, previous_x, next_x)
		previous_beat = next_beat
		previous_x = next_x
	var end_x := float(positions[Vector2i(end_tick, 0)])
	if next_bar == index + 1 and next_bar < _bar_regions.size() and _bar_regions[next_bar].position.y == region.position.y:
		end_x = _playhead_start_x(next_bar)
	return remap(beat, previous_beat, end_beat, previous_x, end_x)


func _spelling(note: Dictionary, fifths: int) -> Vector2i:
	if _draft_instrument == "drums" and not note.has("written_octave"):
		return Vector2i(DrumNotation.drum_staff_step(int(note.midi)), 0)
	return _written_notation.spelling(note, fifths, _staff_octave_offset)


func _note_y(step: int) -> float:
	# The lower staff line is E4 (treble) or G2 (bass).
	return 4 * SPACE - (step - (25 if _bass else 37)) * SPACE / 2


func diatonic_pitch_class_at(letter: int, beat: float) -> int:
	# Use the same signature as the printed staff, including a mid-measure change.
	return posmod(int(NATURAL_PITCHES[letter]) + PitchSpelling.key_alter(letter, key_fifths_at(beat)), 12)


func key_fifths_at(beat: float) -> int:
	var index := written_bar_at_beat(beat)
	var fifths := 0
	if index >= 0: fifths = Written.key_at(bars[index], beat - _written_bar_starts[index])
	return fifths


func bar_start_beat(index: int) -> float:
	return _written_bar_starts[index]


func written_bar_at_beat(beat: float) -> int:
	return _written_bar_starts.bsearch(beat + 0.000001, false) - 1


func _column(event: Dictionary) -> Vector2i:
	return Vector2i(roundi(float(event.beat) * 960), -int(event.get("grace_before", 0)))


func _meter_change(index: int) -> bool:
	if index == 0: return true
	var bar: Dictionary = bars[index]
	var previous: Dictionary = bars[index-1]
	return (bar.numerator != previous.numerator or bar.denominator != previous.denominator
		or bar.get("time_symbol", "") != previous.get("time_symbol", "")
		or bar.get("time_groups", []) != previous.get("time_groups", []))


func _draw_signature(marks: Array[Vector2i], x: float, top: float) -> void:
	for mark in marks:
		_glyph(57953 + mark.y, x, top + (mark.x + (2 if _bass else 0)) * SPACE / 2)
		x += SIGN_WIDTH


# Header positions are measured in the same paper units as the glyphs we draw.
func _header(index: int, line_start: bool) -> Dictionary:
	var bar: Dictionary = bars[index]
	var key := int(bar.get("key_fifths", 0))
	var previous := Written.key_at(bars[index-1], INF) if index > 0 else 0
	var signs: Array[Vector2i] = []
	if _show_staff and (line_start or key != previous): signs = Written.signature(previous, key)
	var x := 5.0
	if not signs.is_empty(): x += SIGN_WIDTH * signs.size() + 3
	var meter_x := x
	var digits := 0
	var glyph := 0
	var time_groups: Array[Dictionary] = []
	if _meter_change(index):
		var symbol := str(bar.get("time_symbol", ""))
		if symbol in ["common", "cut"]:
			glyph = 0xE08A if symbol == "common" else 0xE08B
			x += _music_width(glyph) + 6
		elif not bar.get("time_groups", []).is_empty():
			for group: Dictionary in bar.time_groups:
				var beats := "+".join(group.beats.map(func(part: Variant) -> String: return str(int(part))))
				var unit := str(int(group.unit))
				var group_digits := maxi(beats.length(), unit.length())
				if not time_groups.is_empty(): x += 10
				time_groups.append({"beats": beats, "unit": unit, "digits": group_digits})
				x += 10 * group_digits
			x += 9
		else:
			digits = maxi(str(int(bar.numerator)).length(), str(int(bar.denominator)).length())
			x += 10 * digits + 9
	var repeat_x := x if x > 5 else 0.0
	if bool(bar.repeat_start): x = repeat_x + 13
	return {"signs": signs, "meter_x": meter_x, "glyph": glyph, "digits": digits, "time_groups": time_groups,
		"repeat_x": repeat_x, "inset": x + 4}


# Measure the left and right ink at each onset before choosing a line break.
# The staff and TAB share an onset, so use the larger of their two footprints.
func _measure_bar(bar: Dictionary, bar_index := 0) -> Dictionary:
	var signatures := {}
	var key := int(bar.get("key_fifths", 0))
	for change: Dictionary in bar.get("key_changes", Written.NO_KEY_CHANGES):
		var next_key := int(change.get("key_fifths", 0))
		if next_key != key:
			signatures[Vector2i(roundi(float(change.beat) * 960), BEFORE_GRACE_NOTES)] = Written.signature(key, next_key)
		key = next_key
	var bounds := {}
	var columns := {}
	for column: Vector2i in signatures: columns[column] = true
	for column: Vector2i in _markings.bar_columns(bar_index): columns[column] = true
	var voices := {}
	var rhythms := {}
	var keys_at := {}
	var accidentals := {}
	var marks := {}
	var marked_at := {}
	var fingering_events: Array[Dictionary] = []
	var has_tuplets := false
	# Only the paper layout folds a simile. Transport and gameplay share the full events.
	var events: Array = [] if bar.get("paper_repeat", false) else bar.events
	var shared_beams := Markings.shared_beams(events) if _show_staff else {}
	for event: Dictionary in events:
		var voice := Vector2i(int(event.get("staff", 0)), int(event.voice))
		if not voices.has(voice):
			voices[voice] = []
			rhythms[voice] = []
		voices[voice].append(event)
		var rhythm := Written.rhythm(event)
		rhythms[voice].append(rhythm)
		has_tuplets = has_tuplets or rhythm.z > 0
		var column := _column(event)
		columns[column] = true
		var event_key := Written.key_at(bar, float(event.beat))
		if key != event_key: accidentals.clear()
		key = event_key
		keys_at[column] = key
		var ink: Vector2 = bounds.get(column, Vector2.ZERO)
		if event.notes.is_empty():
			var rest := 58595 + roundi(log(rhythm.x) / log(2))
			ink.y = maxf(ink.y, _music_width(rest))
		else:
			ink.x = maxf(ink.x, 3)
			ink.y = maxf(ink.y, 11)
		if rhythm.y > 0: ink.y = maxf(ink.y, 15.0 + (rhythm.y - 1) * 3.5)
		if _show_tab and event.notes.size() > 1: ink.y = maxf(ink.y, 18.0)
		if column.y < 0: ink.y = maxf(ink.y, 17.0)
		var has_fingering := false
		for note: Dictionary in event.notes:
			if _show_tab:
				var half_width := _fret_width(_fret_label(note)) / 2 + 1
				var technique_ink: Vector2 = _techniques.ink(note)
				ink.x = maxf(ink.x, maxf(half_width - 4, technique_ink.x))
				ink.y = maxf(ink.y, maxf(half_width + 4, technique_ink.y))
			if note.get("written_notehead", "") == "none" or Markings.head_on_middle_line(note, _rhythm_staff): continue
			has_fingering = has_fingering or note.has("left_hand_finger")
			if bool(note.tie_in) or not bool(note.get("pitch_required", true)): continue
			var pitch := _spelling(note, key)
			if not note.get("written_accidental", false) and pitch.y == int(accidentals.get(pitch.x, PitchSpelling.key_alter(posmod(pitch.x, 7), key))): continue
			var code := Markings.accidental_glyph(note, pitch.y)
			var offset := 1.0
			if not marked_at.has(column): marked_at[column] = []
			for other: Vector2 in marked_at[column]:
				if absf(pitch.x - other.x) < 6: offset = maxf(offset, other.y + 1)
			offset += _music_width(code)
			var parentheses := bool(note.get("accidental_parentheses", false))
			if parentheses:
				for glyph: int in ACCIDENTAL_PARENS: offset += _music_width(glyph)
			marked_at[column].append(Vector2(pitch.x, offset))
			marks[Vector3i(column.x, column.y, pitch.x * 5 + pitch.y)] = Vector3i(code, ceili(offset), int(parentheses))
			ink.x = maxf(ink.x, ceilf(offset))
			accidentals[pitch.x] = pitch.y
		if not _written_strum(event).is_empty():
			ink.x += 12
		elif event.notes.any(func(note: Dictionary) -> bool: return note.get("written_arpeggio", false)):
			ink.x += 8
		bounds[column] = ink
		if has_fingering: fingering_events.append(event)

	var fingering_rows := {}
	var group_length := 4.0 / float(bar.denominator)
	if int(bar.numerator) > 3 and int(bar.numerator) % 3 == 0 and int(bar.denominator) == 8:
		group_length *= 3
	for voice: Vector2i in voices:
		var groups: Array[String] = []
		for i in voices[voice].size():
			var event: Dictionary = voices[voice][i]
			var duration: Vector3i = rhythms[voice][i]
			var beams: bool = duration.x >= 8 and _has_written_stem(event) \
				and not shared_beams.has(Markings.shared_beam_key(event))
			groups.append(_beam_group(bar_index, event, group_length) if beams else "")
		if _show_staff and not fingering_events.is_empty():
			var first := 0
			while first < groups.size():
				var end := first + 1
				while end < groups.size() and not groups[first].is_empty() and groups[end] == groups[first]:
					end += 1
				_measure_fingering_row(voices[voice].slice(first, end), keys_at, marks, voices.size() > 1, fingering_rows)
				first = end
		for i in groups.size():
			if groups[i].is_empty() or (i > 0 and groups[i-1] == groups[i]) or (i+1 < groups.size() and groups[i+1] == groups[i]): continue
			var column := _column(voices[voice][i])
			var high := INF
			var low := -INF
			for note: Dictionary in voices[voice][i].notes:
				var head := str(note.get("written_notehead", ""))
				if head == "none": continue
				var y := 2 * SPACE if Markings.head_on_middle_line(note, _rhythm_staff) else _note_y(_spelling(note, keys_at[column]).x)
				high = minf(high, y)
				low = maxf(low, y)
			var automatic: bool = voice.y == 0 if voices.size() > 1 else (high + low) / 2 > 2 * SPACE
			var up := Markings.stem_points_up(_written_stem_direction(voices[voice][i]), automatic)
			var ink: Vector2 = bounds[column]
			var flag := 57920 + 2 * (roundi(log(rhythms[voice][i].x) / log(2)) - 3) + (0 if up else 1)
			ink.y = maxf(ink.y, (8.4 if up else 0.5) + _music_width(flag))
			bounds[column] = ink

	for shared_key: Vector3i in shared_beams:
		if not fingering_events.is_empty():
			_measure_fingering_row(shared_beams[shared_key], keys_at, marks, true, fingering_rows, "up" if shared_key.z > 0 else "down")
	var fingerings := {}
	for event: Dictionary in fingering_events:
		var column := _column(event)
		if not fingerings.has(column): fingerings[column] = []
		var entries: Array = fingerings[column]
		_layout_fingerings(event, keys_at[column], float(fingering_rows.get(column, -SPACE)), entries)
		var ink: Vector2 = bounds.get(column, Vector2.ZERO)
		for entry: Dictionary in entries:
			var rect: Rect2 = entry.ink
			ink.x = maxf(ink.x, -rect.position.x)
			ink.y = maxf(ink.y, rect.end.x)
		bounds[column] = ink

	var times := columns.keys()
	times.sort()
	var before: Array[float] = []
	var after: Array[float] = []
	var weights: Array[float] = []
	var weight_sum := 0.0
	var ink_width := 0.0
	for i in times.size():
		var column: Vector2i = times[i]
		var ink: Vector2 = bounds.get(column, Vector2.ZERO)
		if signatures.has(column): ink = Vector2(2, SIGN_WIDTH * signatures[column].size())
		var annotation: Vector2 = _markings.ink(bar_index, column)
		ink = Vector2(maxf(ink.x, annotation.x), maxf(ink.y, annotation.y))
		before.append(ink.x)
		after.append(maxf(MIN_NOTE_ADVANCE - ink.x, ink.y + 3))
		ink_width += before[i] + after[i]
		var end := float(times[i+1].x) / 960 if i+1 < times.size() else float(bar.length_beats)
		var weight := 0.75 if column.y < 0 else maxf(0.34, sqrt(maxf(0.0, end - float(column.x) / 960)))
		weights.append(weight)
		weight_sum += weight
	for i in weights.size(): weights[i] /= weight_sum
	return {"times": times, "before": before, "after": after, "weights": weights, "ink_width": ink_width,
		"trailing": 14.0 if int(bar.repeat_count) > 0 else 8.0, "signatures": signatures,
		"marks": marks, "voices": voices, "rhythms": rhythms, "keys_at": keys_at, "group_length": group_length,
		"has_tuplets": has_tuplets, "fingerings": fingerings, "shared_beams": shared_beams}


# The font's real glyph rectangle includes bearings, unlike its advance width.
func _fingering_ink(label: String) -> Rect2:
	if _finger_ink.has(label): return _finger_ink[label]
	var server := TextServerManager.get_primary_interface()
	var code := label.unicode_at(0)
	for font: RID in _layout_font.get_rids():
		if not server.font_has_char(font, code): continue
		var glyph := server.font_get_glyph_index(font, FINGER_SIZE, code, 0)
		var cache_size := Vector2i(FINGER_SIZE, 0)
		server.font_render_glyph(font, cache_size, glyph)
		var rect := Rect2(server.font_get_glyph_offset(font, cache_size, glyph),
			server.font_get_glyph_size(font, cache_size, glyph))
		_finger_ink[label] = rect
		return rect
	return Rect2()


# All notes sharing a beam use the same fingering row, including when the
# highest note has no digit of its own. Coordinates are relative to staff top.
func _measure_fingering_row(events: Array, keys: Dictionary, marks: Dictionary,
		polyphonic: bool, rows: Dictionary, shared_stem := "") -> void:
	var high := INF
	var low := -INF
	var ceiling := -0.6 * SPACE
	var labeled: Array[Vector2i] = []
	for event: Dictionary in events:
		var column := _column(event)
		for note: Dictionary in event.notes:
			if note.get("written_notehead", "") == "none": continue
			var pitch := _spelling(note, keys[column])
			if bool(note.tie_in): pitch = _tied_spellings.get(int(note.note_index), pitch)
			var y := 2 * SPACE if Markings.head_on_middle_line(note, _rhythm_staff) else _note_y(pitch.x)
			high = minf(high, y)
			low = maxf(low, y)
			if marks.has(Vector3i(column.x, column.y, pitch.x * 5 + pitch.y)):
				ceiling = minf(ceiling, y - 1.8 * SPACE)
			if note.has("left_hand_finger") and note.get("left_hand_finger_placement", "") != "below":
				labeled.append(column)
	if labeled.is_empty(): return
	var first: Dictionary = events.front()
	var grace := int(first.get("grace_type", 0)) > 0 or _column(first).y < 0
	var scale := GRACE_SCALE if grace else 1.0
	var automatic := grace or (int(first.voice) == 0 if polyphonic else (low + high) / 2 > 2 * SPACE)
	var stem := shared_stem if not shared_stem.is_empty() else _written_stem_direction(first)
	var up := Written.rhythm(first).x > 1 and _has_written_stem(first) and Markings.stem_points_up(stem, automatic)
	ceiling = minf(ceiling, high - (3.0 * SPACE * scale + 4 if up else SPACE))
	for column in labeled:
		rows[column] = minf(ceiling, float(rows.get(column, INF)))


func _layout_fingerings(event: Dictionary, key: int, ceiling: float, entries: Array) -> void:
	var notes: Array = event.notes.duplicate()
	notes.sort_custom(func(a, b): return a.midi < b.midi)
	for note: Dictionary in notes:
		if str(note.get("written_notehead", "")) in ["none", "slash"]: continue
		var label := str(note.get("left_hand_finger", ""))
		if label.is_empty(): continue
		var pitch := _spelling(note, key)
		if bool(note.tie_in): pitch = _tied_spellings.get(int(note.note_index), pitch)
		var glyph := _fingering_ink(label)
		var below: bool = note.get("left_hand_finger_placement", "") == "below"
		var head := Markings.head_glyph(Written.rhythm(event).x, str(note.get("written_notehead", "")))
		var baseline := Vector2(_music_width(head) * 0.5 - glyph.get_center().x, ceiling - glyph.end.y)
		if below:
			baseline.y = Markings.fingering_below_top(_note_y(pitch.x), 4 * SPACE, SPACE) - glyph.position.y
		var rect := Rect2(baseline + glyph.position, glyph.size)
		# Stack chord fingerings in pitch order; keep their beat column intact.
		for other: Dictionary in entries:
			var occupied: Rect2 = other.ink
			if rect.grow(1.5).intersects(occupied):
				var shift := occupied.end.y + 2 - rect.position.y if below else occupied.position.y - 2 - rect.end.y
				baseline.y += shift
				rect.position.y += shift
		entries.append({"label": label, "baseline": baseline, "ink": rect, "note_index": int(note.note_index), "below": below})


func _fret_label(note: Dictionary) -> String:
	if not bool(note.get("pitch_required", true)): return "×"
	return _techniques.fret_label(note)


func _fret_width(label: String) -> float:
	if not _fret_widths.has(label):
		_fret_widths[label] = _layout_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	return _fret_widths[label]


func _music_width(glyph: int) -> float:
	if not _music_widths.has(glyph):
		_music_widths[glyph] = MUSIC.get_char_size(glyph, MUSIC_SIZE).x
	return _music_widths[glyph]


# Original tuplet spans own both the label and beam grouping. Beat-based grouping
# remains only for files such as MIDI which contain no written tuplet groups.
func _tuplet_at(bar_index: int, event: Dictionary) -> int:
	var result := -1
	if not _tuplet_indices_by_bar.has(bar_index): return result
	var column := _column(event)
	var point := Vector3i(bar_index, column.x, column.y)
	for i: int in _tuplet_indices_by_bar[bar_index]:
		var span := _tuplets[i]
		if int(span.staff) != int(event.get("staff", 0)) or int(span.voice) != int(event.voice): continue
		var start := Vector3i(int(span.start.bar), _column(span.start).x, _column(span.start).y)
		var end := Vector3i(int(span.end.bar), _column(span.end).x, _column(span.end).y)
		if point < start or point > end: continue
		if result < 0 or int(span.get("level", 0)) > int(_tuplets[result].get("level", 0)): result = i
	return result


func _beam_group(bar_index: int, event: Dictionary, group_length: float) -> String:
	if int(event.get("grace_type", 0)) > 0 or _column(event).y < 0:
		return "grace:%s" % str(event.get("grace_group", _column(event).x))
	var tuplet := _tuplet_at(bar_index, event)
	if tuplet >= 0: return "tuplet:%d" % tuplet
	for note: Dictionary in event.notes:
		if note.has("written_rhythm_beam"): return "rhythm:%d" % int(note.written_rhythm_beam)
	return "beat:%d" % floori((float(event.beat) + 0.00001) / group_length)


func _draw_tuplets(row: Dictionary, columns: Dictionary, anchors: Dictionary) -> void:
	for span in _tuplets:
		var first := int(span.start.bar)
		var last := int(span.end.bar)
		if first >= int(row.end) or last < int(row.start): continue
		var starts_here := first >= int(row.start)
		var ends_here := last < int(row.end)
		var x1: float = columns[first].get(_column(span.start), row.left) if starts_here else row.left
		var x2: float = columns[last].get(_column(span.end), row.right - 5) + 8 if ends_here else float(row.right) - 2
		var below: bool = span.get("placement", "above") == "below"
		var direction := -1.0 if below else 1.0
		var y: float = row.staff_top + (row.tuplet_bottom if below else row.tuplet_top) - direction * int(span.get("level", 0)) * 14
		if _show_staff:
			var edge := -INF if below else INF
			for anchor: Dictionary in anchors.values():
				if int(anchor.staff) != int(span.staff) or int(anchor.voice) != int(span.voice): continue
				if float(anchor.x) < x1 - 0.01 or float(anchor.x) > x2: continue
				var head := float(anchor.staff_y)
				var stem := float(anchor.get("stem_y", head))
				edge = maxf(edge, maxf(head, stem)) if below else minf(edge, minf(head, stem))
			if is_finite(edge):
				if span.get("line_shape", "") == "curved":
					edge = maxf(edge, row.staff_top + 4 * SPACE) if below else minf(edge, row.staff_top)
				y = edge - direction * (1.2 + int(span.get("level", 0)) * 1.7) * SPACE
		Markings.draw_tuplet(drawing_surface, span, Vector2(x1, x2), y, SPACE, _layout_font, 11, INK,
			Vector2(row.left, row.right), starts_here, ends_here)


func _bar_width(layout: Dictionary, header: Dictionary) -> float:
	return maxf(48.0, float(header.inset) + layout.ink_width + layout.trailing)


# With a complete set of MusicXML line breaks, fit the widest printed line.
# Limit the scale change for very dense imports and let those lines wrap.
func _measure_system_width() -> float:
	var width := PAGE_WIDTH
	var line := 0.0
	for index in bars.size():
		var first := bool(bars[index].get("new_system", false))
		if first: line = 2 * MARGIN + (CLEF_WIDTH if _shows_system_clef(index) else 6.0)
		line += _bar_width(_layouts[index], _header(index, first))
		width = maxf(width, line)
	return minf(ceilf(width), PAGE_WIDTH * 1.4)


func _paginate() -> void:
	pages.clear()
	_tied_spellings.clear()
	_layouts.clear()
	_bar_regions.clear()
	_bar_pages.clear()
	_layout_font = get_theme_default_font()
	_finger_ink.clear()
	_fret_widths.clear()
	_techniques.configure(_track, bars, _layout_font)
	_markings.configure(_track, bars, _layout_font)
	_opening_extra = maxf(0, _markings.opening_tempo_height() - 28) if not bars.is_empty() else 0.0
	_tuplets.clear()
	_tuplet_indices_by_bar.clear()
	_source_endings = false
	for span: Dictionary in _track.get("score_spans", []):
		if span.kind == "tuplet":
			# Preserve source order for nested groups. A group can span a bar
			# line, so index each covered bar instead of just its first note.
			for bar in range(maxi(0, int(span.start.bar)), mini(bars.size(), int(span.end.bar) + 1)):
				if not _tuplet_indices_by_bar.has(bar): _tuplet_indices_by_bar[bar] = []
				_tuplet_indices_by_bar[bar].append(_tuplets.size())
			_tuplets.append(span)
		if span.kind == "ending": _source_endings = true
	for index in bars.size(): _layouts.append(_measure_bar(bars[index], index))
	var printed := not bars.is_empty() and bool(bars[0].get("new_system", false))
	_system_page_width = _measure_system_width() if printed else PAGE_WIDTH
	_paper_width = _system_page_width
	var open_ties := {}
	var rows: Array = []
	var y := (110.0 if compact_editor_header else 155.0) + _opening_extra
	var start := 0
	while start < bars.size():
		var left := MARGIN + (CLEF_WIDTH if _shows_system_clef(start) else 6.0)
		var room := _system_page_width - MARGIN - left
		var widths: Array[float] = []
		var needed := 0.0
		var limit := bars.size() if printed else mini(start + BARS_PER_ROW, bars.size())
		for index in range(start, limit):
			if index > start and (print_page_breaks.has(index) or bars[index].get("new_system", false)): break
			var layout := _layouts[index]
			var header := _header(index, index == start)
			var minimum := _bar_width(layout, header)
			if not widths.is_empty() and needed + minimum > room: break
			layout.header = header
			widths.append(minimum)
			needed += minimum
		var end := start + widths.size()
		var target := maxf(room, needed)
		# Keep a short last system at its usual length, including at manual breaks.
		if not printed and (end == bars.size() or print_page_breaks.has(end)) and needed <= room * widths.size() / BARS_PER_ROW:
			target = room * widths.size() / BARS_PER_ROW
		# Give bars equal widths where possible. Wide bars keep their measured
		# minimum and the others share what remains of the system.
		var ranked := widths.duplicate()
		ranked.sort()
		ranked.reverse()
		var remaining := target
		var equal := 0.0
		for i in ranked.size():
			equal = remaining / (ranked.size() - i)
			if ranked[i] <= equal: break
			remaining -= ranked[i]
		for i in widths.size(): widths[i] = maxf(widths[i], equal)
		var row := {"start": start, "end": end, "widths": widths, "left": left, "right": left + target}
		var columns := {}
		var x := left
		for index in range(start, end):
			var bar_right := x + widths[index - start]
			var positions := _column_positions(index, x, bar_right)
			_layouts[index].columns = positions
			columns[index] = positions
			x = bar_right
		# Solve note positions first. The over-staff directions only affect row height.
		var markings := _markings.layout_system(row, columns, maxf(float(row.right), _system_page_width - MARGIN))
		row.markings = markings
		row.merge(_system(start, end, open_ties, markings))
		_paper_width = maxf(_paper_width, float(row.right) + MARGIN)
		if not rows.is_empty() and (print_page_breaks.has(start) or y + float(row.height) > PAGE_HEIGHT - 45):
			pages.append(rows)
			rows = []
			y = 62.0 if compact_editor_header else 78.0
		row.y = y
		rows.append(row)
		y += float(row.height)
		start = end
	if not rows.is_empty(): pages.append(rows)
	for page: int in pages.size():
		var page_y := page * (PAGE_HEIGHT + PAGE_GAP)
		for row: Dictionary in pages[page]:
			var x := float(row.left)
			for width: float in row.widths:
				_bar_regions.append(Rect2(x, page_y + float(row.y), width, float(row.height)))
				_bar_pages.append(page)
				x += width


func _system(start: int, end: int, open_ties: Dictionary, markings: Dictionary) -> Dictionary:
	if not _show_staff: return _tab_system(start, end, markings)
	var highest := 0.0
	var lowest := 4 * SPACE
	var finger_top := INF
	var finger_bottom := -INF
	var has_tuplets := false
	for bar_index in range(start, end):
		has_tuplets = has_tuplets or _layouts[bar_index].has_tuplets
		for entries: Array in _layouts[bar_index].fingerings.values():
			for entry: Dictionary in entries:
				if entry.below: finger_bottom = maxf(finger_bottom, float(entry.ink.end.y))
				else: finger_top = minf(finger_top, float(entry.ink.position.y))
		if bars[bar_index].get("paper_repeat", false): continue
		for event: Dictionary in bars[bar_index].events:
			if event.has("rest_step"):
				var rest_y := _note_y(int(event.rest_step))
				highest = minf(highest, rest_y)
				lowest = maxf(lowest, rest_y)
			var key := Written.key_at(bars[bar_index], float(event.beat))
			for note: Dictionary in event.notes:
				if note.get("written_notehead", "") == "none" or Markings.head_on_middle_line(note, _rhythm_staff): continue
				var pitch := _spelling(note, key)
				if bool(note.tie_in) or bool(note.tie_out):
					var id := Vector4i(int(event.get("staff", 0)), int(event.voice), int(note.string), int(note.midi))
					# A held note keeps its original staff position across a change of key.
					var origin = note.get("written_tie_from", id)
					if bool(note.tie_in) and open_ties.has(origin):
						pitch = open_ties[origin]
						_tied_spellings[int(note.note_index)] = pitch
						open_ties.erase(origin)
					if bool(note.tie_out): open_ties[note.get("written_tie_id", id)] = pitch
				var y := _note_y(pitch.x)
				highest = minf(highest, y)
				lowest = maxf(lowest, y)
	var above := maxf(28.0, maxf(27.0 - highest, 11.0 - finger_top)) + (14.0 if has_tuplets else 0.0)
	var tab_y := maxf(maxf(78.0, lowest + 39), finger_bottom + SPACE) + _techniques.clearance(start, end)
	var tuplet_levels := Vector2.ZERO
	for span in _tuplets:
		if int(span.start.bar) >= end or int(span.end.bar) < start: continue
		var height := 14.0 * (int(span.get("level", 0)) + 1)
		if span.get("placement", "above") == "below": tuplet_levels.y = maxf(tuplet_levels.y, height)
		else: tuplet_levels.x = maxf(tuplet_levels.x, height)
	above += maxf(0, tuplet_levels.x - (14.0 if has_tuplets else 0.0))
	var middle_clearance := float(markings.middle_height)
	tab_y += tuplet_levels.y + middle_clearance
	var extra_above := float(markings.above) + 16 if float(markings.above) > 0 else 0.0
	above += extra_above
	if compact_editor_header and start == 0:
		above = maxf(above, EDITOR_FIRST_STAFF_CLEARANCE)
		tab_y = maxf(tab_y, EDITOR_FIRST_TAB_OFFSET)
	var mark_bottom_offset := 4 * SPACE - 3 if _rhythm_staff else maxf(4 * SPACE, lowest + 27)
	mark_bottom_offset = maxf(mark_bottom_offset, finger_bottom + SPACE * 0.5) + tuplet_levels.y
	var bottom_offset := tab_y + (_strings - 1) * TAB_SPACE if _show_tab else mark_bottom_offset + middle_clearance
	return {"above": above, "tab_y": tab_y,
		"extra_above": extra_above, "mark_bottom_offset": mark_bottom_offset, "bottom_offset": bottom_offset,
		"tuplet_top": minf(highest - 35, finger_top - 8), "tuplet_bottom": lowest + 35,
		"height": above + bottom_offset + 29 + float(markings.below)}


func _tab_system(start: int, end: int, markings: Dictionary) -> Dictionary:
	var extra_above := float(markings.above) + 16 if float(markings.above) > 0 else 0.0
	var above := 40.0 + extra_above + _techniques.clearance(start, end)
	var rhythm_end := (_strings - 1) * TAB_SPACE + 37.0
	var bottom_offset := rhythm_end + float(markings.middle_height)
	return {"above": above, "tab_y": 0.0,
		"extra_above": extra_above, "mark_bottom_offset": rhythm_end + 4.0,
		"bottom_offset": bottom_offset, "tuplet_top": -25.0, "tuplet_bottom": bottom_offset + 3.0,
		"height": above + bottom_offset + 29.0 + float(markings.below)}


func _uses_guitar_header() -> bool:
	return _show_tab or (_requested_notation == "staff" and _can_show_tab)


func _shows_system_clef(first_bar: int) -> bool:
	return first_bar == 0 or _uses_guitar_header() or _draft_instrument in ["keyboard", "drums"]


func _draw() -> void:
	_authored_text_hits.clear()
	if pages.is_empty():
		if compact_editor_header:
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * sheet_scale)
			draw_rect(Rect2(0, 0, PAGE_WIDTH, PAGE_HEIGHT), PAPER)
			_text(_editor_empty_message, MARGIN, 125, 16, PAGE_WIDTH - MARGIN * 2, HORIZONTAL_ALIGNMENT_CENTER, SECONDARY)
		return
	for index in range(_first_visible, _last_visible + 1):
		_draw_page(index)


func register_authored_text(bounds: Rect2, key: String) -> void:
	_authored_text_hits[_page_transform * bounds] = key


func authored_text_at(position_on_paper: Vector2) -> String:
	for bounds: Rect2 in _authored_text_hits:
		if bounds.has_point(position_on_paper): return _authored_text_hits[bounds]
	return ""


func print_vector_page(index: int, canvas: Object) -> void:
	_print_canvas = canvas
	_draw_page(index)
	_print_canvas = null


func _draw_page(index: int) -> void:
	var origin := page_origin(index)
	_page_transform = Transform2D(0.0, Vector2.ONE * sheet_scale, 0.0, origin)
	if _print_canvas == null: draw_set_transform_matrix(_page_transform)
	var width := _paper_width if pages_per_row == 2 else _system_page_width
	for row: Dictionary in pages[index]: width = maxf(width, float(row.right) + MARGIN)
	drawing_surface.draw_rect(Rect2(0, 0, width, PAGE_HEIGHT), paper_color())
	var margin_width := _system_page_width - MARGIN * 2
	var title := str(_song.get("title", ""))
	if index == 0:
		_text(title, MARGIN, 37 if compact_editor_header else 50, 24 if compact_editor_header else 29, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
		var subtitle := str(_song.get("subtitle", ""))
		if subtitle.is_empty(): subtitle = str(_song.get("album", ""))
		var detail_size := 13 if compact_editor_header else 16
		var credit_y := 67 if compact_editor_header else 103
		_text(subtitle, MARGIN, 52 if compact_editor_header else 75, detail_size, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
		var credit := str(_song.get("composer", ""))
		var artist := str(_song.get("artist", ""))
		if credit.is_empty(): credit = artist
		elif not artist.is_empty() and artist != credit: credit += " · " + artist
		_text(credit, _system_page_width / 2, credit_y, detail_size, _system_page_width / 2 - MARGIN, HORIZONTAL_ALIGNMENT_RIGHT)
		var track_name := str(_track.editor_display_name) if _track.has("editor_display_name") else Instruments.part_name(_track)
		if track_name != title: _text(track_name, MARGIN, credit_y, detail_size, margin_width / 2)
		var tuning_names := PackedStringArray()
		for pitch: int in _track.get("tuning", []):
			tuning_names.append(TONES[posmod(pitch, 12)])
		var tempo_end := _draw_opening_marks(bars[0])
		var tuning_label := "  ".join(tuning_names)
		if int(_track.get("capo", 0)) > 0: tuning_label += "  ·  " + tr("变调夹 · %d 品") % int(_track.capo)
		var tuning_left := maxf(_system_page_width / 2, tempo_end + 20)
		_text(tuning_label, tuning_left, _opening_marks_y(), 13 if compact_editor_header else 14, _system_page_width - MARGIN - tuning_left, HORIZONTAL_ALIGNMENT_RIGHT, SECONDARY)
	else:
		_text(title, MARGIN, 38 if compact_editor_header else 48, 17, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
	_text("%d" % (index + 1), MARGIN, PAGE_HEIGHT - 19, 13, margin_width, HORIZONTAL_ALIGNMENT_CENTER, SECONDARY)
	for row: Dictionary in pages[index]:
		_draw_system(row)


func _opening_marks_y() -> float:
	return (89.0 if compact_editor_header else 133.0) + _opening_extra


func _draw_opening_marks(bar: Dictionary) -> float:
	var x := MARGIN
	var font := get_theme_default_font()
	var baseline := _opening_marks_y()
	if bar.has("key_fifths"):
		var index := int(bar.key_fifths) + 7
		var key := "6=%s" % LA_NAMES[index] if bar.get("key_mode", "") == "minor" else "1=%s" % DO_NAMES[index]
		_text(key, x, baseline, 18)
		x += font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x + 14

	var numerator := str(int(bar.numerator))
	var denominator := str(int(bar.denominator))
	var width := maxf(font.get_string_size(numerator, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x,
		font.get_string_size(denominator, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x) + 5
	_text(numerator, x, baseline - 9, 15, width, HORIZONTAL_ALIGNMENT_CENTER)
	_line(x, baseline - 7, x + width, baseline - 7)
	_text(denominator, x, baseline + 8, 15, width, HORIZONTAL_ALIGNMENT_CENTER)
	x += width + 19
	_markings.draw_opening_tempo(self, x, baseline)
	return x + _markings.opening_tempo_width()


func _text(value: String, x: float, y: float, font_size: int, width := -1.0, align := HORIZONTAL_ALIGNMENT_LEFT, color := INK) -> void:
	var font := _markings.caption_font(get_theme_default_font(), value)
	if width > 0:
		while font_size > 10 and font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
			font_size -= 1
	drawing_surface.draw_string(font, Vector2(x, y), value, align, width, font_size, color)


func _glyph(code: int, x: float, y: float, glyph_scale := 1.0) -> void:
	drawing_surface.draw_char(MUSIC, Vector2(x, y), String.chr(code), roundi(MUSIC_SIZE * glyph_scale), INK)


func _line(x1: float, y1: float, x2: float, y2: float, width := 1.0, color := INK) -> void:
	# Rules and stems remain visible even when scaled below a pixel.
	drawing_surface.draw_line(Vector2(x1, y1), Vector2(x2, y2), color, maxf(width, 1.0 / sheet_scale), true)


func _draw_system(row: Dictionary) -> void:
	var top: float = row.y + row.above
	var tab: float = top + row.tab_y
	var bottom := top + float(row.bottom_offset)
	var start_x := float(row.left)
	var right := float(row.right)
	if _show_staff:
		for i in 5:
			_line(MARGIN, top + i * SPACE, right, top + i * SPACE, 0.85, RULE)
	var tab_bottom := tab + (_strings - 1) * TAB_SPACE
	if _show_tab:
		for i in _strings:
			_line(MARGIN, tab + i * TAB_SPACE, right, tab + i * TAB_SPACE, 0.85, RULE)
		var middle := (tab + tab_bottom) / 2
		if _strings >= 4:
			for i in 3:
				_text("TAB"[i], MARGIN + 9, middle + (i - 1) * 11 + 4, 12)
		else:
			_text("TAB", MARGIN + 3, middle + 4, 10)
	var staff_end := tab_bottom if _show_tab else top + 4 * SPACE
	_line(MARGIN, top, MARGIN, staff_end)
	if bars[int(row.start)].get("start_barline", "") == "light-light":
		_line(MARGIN + 3, top, MARGIN + 3, staff_end)
	if _show_staff and _shows_system_clef(int(row.start)):
		var clef := 0xE069 if _draft_instrument == "drums" else (57444 if _bass else (57426 if _uses_guitar_header() else 0xE050))
		var clef_y := 2 * SPACE if _draft_instrument == "drums" else (SPACE if _bass else 3 * SPACE)
		_glyph(clef, MARGIN + 4, top + clef_y)
	var pending_ties := {}
	var anchors := {}
	var columns := {}
	row.staff_top = top
	row.staff_bottom = top + 4 * SPACE
	row.mark_bottom = top + float(row.mark_bottom_offset)
	row.tab_top = tab
	row.tab_bottom = tab_bottom
	row.bottom = bottom
	row.mark_top = top - 7.0 if _rhythm_staff else float(row.y) + float(row.extra_above)
	for i in range(row.start, row.end):
		var width := float(row.widths[i - int(row.start)])
		_draw_bar(i, start_x, width, top, tab, float(row.y) + 11, pending_ties, anchors, columns)
		start_x += width
	for start: Dictionary in pending_ties.values():
		_tie(start.point, Vector2(right - 1, start.point.y), start.side)
	if _show_tab: _techniques.draw_system(self, row, anchors, tab)
	_draw_tuplets(row, columns, anchors)
	_markings.draw_system(self, row, columns, anchors)


func _draw_bar(index: int, x: float, width: float, top: float, tab: float, number_y: float, pending_ties: Dictionary, anchors: Dictionary, columns: Dictionary) -> void:
	var bar: Dictionary = bars[index]
	# A tie into a later ending leaves a short outgoing arc here. Never
	# draw a continuous line through an intervening, untied ending.
	if int(bar.alternate_endings) != 0 and not pending_ties.is_empty():
		var incoming := {}
		for event: Dictionary in bar.events:
			if not is_zero_approx(float(event.beat)): continue
			for note: Dictionary in event.notes:
				if note.has("written_tie_from"): incoming[note.written_tie_from] = true
		for key in pending_ties.keys():
			if key is Vector4i or incoming.has(key): continue
			var start: Dictionary = pending_ties[key]
			_tie(start.point, Vector2(x - 1, start.point.y), start.side)
			pending_ties.erase(key)
	var right := x + width
	var bottom := tab + (_strings - 1) * TAB_SPACE
	_text(str(int(bar.number)), x + 2, number_y, 10, -1, HORIZONTAL_ALIGNMENT_LEFT, SECONDARY)
	var layout := _layouts[index]
	var header: Dictionary = layout.header
	_draw_signature(header.signs, x + 5, top)
	if header.glyph:
		_glyph(header.glyph, x + header.meter_x, top + 2 * SPACE)
	elif not header.time_groups.is_empty():
		var origin: float = x + header.meter_x
		for i in header.time_groups.size():
			var group: Dictionary = header.time_groups[i]
			if i > 0:
				_glyph(0xE08C, origin, top + 2 * SPACE)
				origin += 10
			_meter_symbols(group.beats, origin, top + SPACE, group.digits)
			_meter_symbols(group.unit, origin, top + 3 * SPACE, group.digits)
			origin += 10 * group.digits
	elif header.digits:
		_meter(int(bar.numerator), x + header.meter_x, top + SPACE, header.digits)
		_meter(int(bar.denominator), x + header.meter_x, top + 3 * SPACE, header.digits)
	if bool(bar.repeat_start): _repeat_line(x + header.repeat_x, top, tab, 1)
	var content := x + float(header.inset)
	if int(bar.alternate_endings) > 0 and not _source_endings:
		var endings: Array[String] = []
		for n in 8:
			if int(bar.alternate_endings) & (1 << n): endings.append("%d." % (n + 1))
		_line(x + 1, top - 20, right - 1, top - 20)
		_line(x + 1, top - 20, x + 1, top - 14)
		_text(" ".join(endings), x + 18, top - 9, 10)
	if int(bar.repeat_count) > 0:
		_repeat_line(right, top, tab, -1)
		if int(bar.repeat_count) > 2: _text("×%d" % int(bar.repeat_count), right - 27, top - 8, 11)
	else:
		var source_style := str(bar.get("end_barline", ""))
		var final_rhythm_bar := _rhythm_staff and index == bars.size() - 1
		var outer_width := 2.0 if source_style == "light-heavy" or (source_style.is_empty() and final_rhythm_bar) else 1.0
		if _show_staff: _line(right, top, right, top + 4 * SPACE, outer_width)
		if _show_tab: _line(right, tab, right, bottom, outer_width if not source_style.is_empty() else 1.0)
		if not source_style.is_empty() or index == bars.size() - 1:
			var inner_width := 2.0 if source_style.is_empty() and not final_rhythm_bar else 1.0
			if _show_staff: _line(right - 3, top, right - 3, top + 4 * SPACE, inner_width)
			if _show_tab: _line(right - 3, tab, right - 3, bottom, 2.0 if source_style.is_empty() else inner_width)
	var positions: Dictionary = layout.columns
	if _show_staff:
		for column: Vector2i in layout.signatures:
			_draw_signature(layout.signatures[column], float(positions[column]), top)
	columns[index] = positions
	if bar.get("paper_repeat", false):
		var origin := (content + right - _music_width(0xE500)) * 0.5
		if _show_staff: _glyph(0xE500, origin, top + 2 * SPACE)
		if _show_tab: _glyph(0xE500, origin, (tab + bottom) * 0.5)
		return
	var marks: Dictionary = layout.marks.duplicate()
	var voices: Dictionary = layout.voices
	var note_keys: Dictionary = layout.keys_at
	var tab_labels := {}
	var shared_chords := {}
	if voices.is_empty() and not bar.get("hide_default_rest", false):
		_glyph(58595, (content + right) * 0.5 - 3, top + 2 * SPACE if _show_staff else bottom + 18.0)
	for voice: Vector2i in voices:
		var beams: Array = []
		var beat_group := ""
		var tuplet_group := -1
		var tuplets: Array[Dictionary] = []
		for i in voices[voice].size():
			var event: Dictionary = voices[voice][i]
			var column := _column(event)
			var pos := float(positions[column])
			var duration: Vector3i = layout.rhythms[voice][i]
			var group := floori((float(event.beat) + 0.00001) / float(layout.group_length))
			var source_tuplet := _tuplet_at(index, event)
			var fallback_tuplet := duration.z > 0 and source_tuplet < 0
			if fallback_tuplet:
				if group != tuplet_group:
					tuplets.append({"number": duration.z, "first": pos, "last": pos,
						"top": top - (24.0 if int(bar.alternate_endings) > 0 else 6.0)})
				tuplets[-1].last = pos
			tuplet_group = group if fallback_tuplet else -1
			var beam_group := _beam_group(index, event, float(layout.group_length))
			var has_stem := _has_written_stem(event)
			var shared_key := Markings.shared_beam_key(event)
			var shared: bool = layout.shared_beams.has(shared_key)
			if beat_group != beam_group or duration.x < 8 or not has_stem or shared:
				_stems(beams, top, voices.size() > 1, voice.y)
				beams.clear()
			beat_group = beam_group
			if event.notes.is_empty():
				var full_bar_rest: bool = (not bar.get("pickup", false) and voices[voice].size() == 1
					and float(event.duration_beats) >= float(bar.length_beats))
				if full_bar_rest: pos = (content + right) * 0.5
				var denominator := 1 if full_bar_rest else duration.x
				var rest := 58595 + roundi(log(denominator) / log(2))
				var line := Written.rest_line(event, voices.size() > 1, _bass, denominator)
				var rest_y := top + line * SPACE
				if not _show_staff:
					rest_y = bottom + 22.0 - (SPACE if denominator == 1 else 0.0)
				elif denominator <= 2 and (line < 0 or line > 4):
					_line(pos - SPACE * 0.25, rest_y, pos + _music_width(rest) + SPACE * 0.25, rest_y)
				_glyph(rest, pos, rest_y)
				_dots(pos + 10, rest_y - 3, duration.y)
			else:
				var chord := _draw_notes(event, pos, top, column, note_keys[column], marks, pending_ties, duration, tab_labels) if _show_staff \
					else _draw_tab_only_notes(event, pos, tab, column, pending_ties, duration, tab_labels)
				if fallback_tuplet:
					chord.tuplet = tuplets[-1]
					chord.tuplet.top = minf(chord.tuplet.top, chord.high - 11)
				if shared:
					if not shared_chords.has(shared_key): shared_chords[shared_key] = []
					var beam_chord := chord.merged({"flags": 1,
						"stem_direction": "up" if shared_key.z > 0 else "down", "shared": true}, true)
					# The held voice keeps its own stem opposite the shared eighth-note beam.
					if duration.x == 2 or duration.x == 4:
						chord.stem_direction = "down" if shared_key.z > 0 else "up"
						_stems([chord], top, voices.size() > 1, voice.y)
					shared_chords[shared_key].append(beam_chord)
				elif has_stem and duration.x >= 8: beams.append(chord)
				elif has_stem and duration.x > 1: _stems([chord], top, voices.size() > 1, voice.y)
		_stems(beams, top, voices.size() > 1, voice.y)
		for span: Dictionary in tuplets:
			var center := (float(span.first) + float(span.last)) / 2 + 4
			_text(str(span.number), center - 10, span.top, 10, 20, HORIZONTAL_ALIGNMENT_CENTER)
	for group: Array in shared_chords.values():
		group.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.x) < float(b.x))
		_stems(group, top, true, 0)
	if _show_staff:
		for column: Vector2i in layout.fingerings:
			for entry: Dictionary in layout.fingerings[column]:
				var origin := Vector2(float(positions[column]), top)
				var rect: Rect2 = entry.ink
				drawing_surface.draw_rect(Rect2(origin + rect.position - Vector2.ONE * 0.5, rect.size + Vector2.ONE), paper_color())
				_text(entry.label, origin.x + float(entry.baseline.x), origin.y + float(entry.baseline.y), FINGER_SIZE)
	if _show_tab: _draw_tab_labels(tab_labels, tab)
	for string: int in tab_labels:
		for entry: Dictionary in tab_labels[string]:
			var half_width := _fret_width(entry.label) / 2 + 1
			anchors[entry.note_index] = {"x": entry.x, "y": tab + (_strings - 1 - string) * TAB_SPACE,
				"staff_y": entry.staff_y, "left": entry.x - half_width, "right": entry.x + half_width, "bar": index,
				"column": entry.column, "staff": entry.staff, "voice": entry.voice}
			if entry.has("shared_beam_y"):
				anchors[entry.note_index].shared_beam_y = entry.shared_beam_y
			if entry.has("stem_y"):
				anchors[entry.note_index].merge({"stem_y": entry.stem_y, "stem_up": entry.stem_up})


func _column_positions(index: int, x: float, right: float) -> Dictionary:
	var layout := _layouts[index]
	var positions := {}
	var content := x + float(layout.header.inset)
	var pos_x := content
	var extra := maxf(0, right - float(layout.trailing) - content - float(layout.ink_width))
	for i in layout.times.size():
		var column: Vector2i = layout.times[i]
		pos_x += float(layout.before[i])
		positions[column] = pos_x
		pos_x += float(layout.after[i]) + extra * float(layout.weights[i])
	var ending := Vector2i(roundi(float(bars[index].length_beats) * 960), 0)
	if not positions.has(ending): positions[ending] = right - 5.0
	return positions


func _draw_tab_labels(labels: Dictionary, tab_y: float) -> void:
	var font := get_theme_default_font()
	for string: int in labels:
		var y := tab_y + (_strings - 1 - string) * TAB_SPACE
		for entry: Dictionary in labels[string]:
			var width := _fret_width(entry.label)
			var x := float(entry.x) - width / 2
			drawing_surface.draw_rect(Rect2(x - 1, y - 5, width + 2, 10), paper_color())
			drawing_surface.draw_string(font, Vector2(x, y + 4.5), entry.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)


func _meter(value: int, x: float, y: float, width: int) -> void:
	_meter_symbols(str(value), x, y, width)


func _meter_symbols(symbols: String, x: float, y: float, width: int) -> void:
	x += (width - symbols.length()) * 5
	for digit in symbols:
		_glyph(0xE08C if digit == "+" else 57472 + int(digit), x, y)
		x += 10


func _repeat_line(x: float, top: float, tab: float, direction: int) -> void:
	if _show_staff: _repeat_marks(x, top, 4 * SPACE, direction)
	if _show_tab: _repeat_marks(x, tab, (_strings - 1) * TAB_SPACE, direction)


func _repeat_marks(x: float, y: float, span: float, direction: int) -> void:
	_line(x, y, x, y + span, 2.4)
	_line(x + direction * 4, y, x + direction * 4, y + span)
	for dot_y in [-4, 4]:
		drawing_surface.draw_circle(Vector2(x + direction * 8, y + span / 2 + dot_y), 1.7, INK, true, -1, true)


func _has_written_stem(event: Dictionary) -> bool:
	for note: Dictionary in event.notes:
		if Markings.head_has_stem(note): return true
	return false


func _written_stem_direction(event: Dictionary) -> String:
	for note: Dictionary in event.notes:
		var direction := str(note.get("written_stem", ""))
		if direction in ["up", "down"] and Markings.head_has_stem(note): return direction
	return ""


func _written_strum(event: Dictionary) -> String:
	if not compact_editor_header or event.notes.size() < 2: return ""
	for note: Dictionary in event.notes:
		var direction := str(note.get("written_strum", ""))
		if direction == "down" or direction == "up": return direction
	return ""


func _draw_written_strum(x: float, top: float, bottom: float, direction: String) -> void:
	# A downstroke sounds the bass strings first. The arrow follows their
	# written order, from the bottom of the chord to its top.
	var center := (top + bottom) * 0.5
	var half := maxf((bottom - top) * 0.5, 6.0)
	var advance := 1.0 if direction == "down" else -1.0
	var tip := center - half * advance
	_line(x, center + half * advance, x, tip)
	_line(x - 2.8, tip + 4.0 * advance, x, tip)
	_line(x + 2.8, tip + 4.0 * advance, x, tip)


func _draw_tab_only_notes(event: Dictionary, x: float, tab: float, column: Vector2i,
		ties: Dictionary, duration: Vector3i, tab_labels: Dictionary) -> Dictionary:
	var entries: Array[Dictionary] = []
	var fret_x := x + 4.0
	var rhythm_y := tab + (_strings - 1) * TAB_SPACE + 10.0
	var top := INF
	var bottom := -INF
	for note: Dictionary in event.notes:
		var string := int(note.string)
		if string < 0 or string >= _strings: continue
		var y := tab + (_strings - 1 - string) * TAB_SPACE
		top = minf(top, y)
		bottom = maxf(bottom, y)
		var entry := {"x": fret_x, "label": _fret_label(note), "note_index": int(note.note_index),
			"staff_y": y, "column": column, "staff": int(event.get("staff", 0)), "voice": int(event.voice)}
		if not tab_labels.has(string): tab_labels[string] = []
		tab_labels[string].append(entry)
		entries.append(entry)
		_draw_note_tie(note, event, ties, fret_x - 5, Vector2(fret_x, y))
	var strum := _written_strum(event)
	if top < bottom and not strum.is_empty():
		_draw_written_strum(x - 8.0, top, bottom, strum)
	if duration.x <= 2: _glyph(Markings.head_glyph(duration.x, "normal"), fret_x - 4, rhythm_y, 0.65)
	_dots(fret_x + 6, rhythm_y + 5, duration.y)
	var grace := int(event.get("grace_type", 0)) > 0 or column.y < 0
	return {"x": fret_x - 0.5, "high": rhythm_y, "low": rhythm_y,
		"flags": maxi(0, roundi(log(duration.x) / log(2)) - 2), "scale": 0.7 if grace else 1.0,
		"grace": grace, "slash": grace and bool(event.get("grace_slash", true)),
		"stem_direction": "down", "entries": entries}


func _draw_notes(event: Dictionary, x: float, top: float, column: Vector2i, key: int, marks: Dictionary, ties: Dictionary, duration: Vector3i, tab_labels: Dictionary) -> Dictionary:
	var high := INF
	var low := -INF
	var previous_y := INF
	var arpeggio_x := x - 6
	var shifted := false
	var stem_direction := _written_stem_direction(event)
	var grace := int(event.get("grace_type", 0)) > 0 or column.y < 0
	var note_scale := GRACE_SCALE if grace else 1.0
	var by_pitch: Array = event.notes.duplicate()
	var entries: Array[Dictionary] = []
	by_pitch.sort_custom(func(a, b): return a.midi < b.midi)
	for note: Dictionary in by_pitch:
		var head_style := str(note.get("written_notehead", ""))
		if _draft_instrument == "drums" and head_style.is_empty() and int(note.midi) in DrumNotation.DRUM_CYMBALS:
			head_style = "x"
		var y := top + 2 * SPACE
		if head_style == "slash" or (head_style == "x" and _draft_instrument != "drums"):
			_glyph(Markings.head_glyph(duration.x, head_style), x, y, note_scale)
			_dots(x + 13, y - SPACE / 2, duration.y)
			_draw_note_tie(note, event, ties, x, Vector2(x, y))
		elif head_style != "none":
			var pitch := _spelling(note, key)
			if bool(note.tie_in): pitch = _tied_spellings.get(int(note.note_index), pitch)
			if _draft_instrument == "drums" or not Markings.head_on_middle_line(note, _rhythm_staff): y = top + _note_y(pitch.x)
			shifted = absf(previous_y - y) == SPACE / 2 and not shifted
			var head_x := x + (6.5 * note_scale if shifted else 0.0)
			for ledger in range(1, 1 + floori(maxf(top - y, y - top - 4 * SPACE) / SPACE)):
				var ledger_y := top - ledger * SPACE if y < top else top + (4 + ledger) * SPACE
				_line(head_x - 3, ledger_y, head_x + 11, ledger_y)
			if bool(note.get("pitch_required", true)):
				_glyph(Markings.head_glyph(duration.x, head_style), head_x, y, note_scale)
			else:
				_line(head_x, y - 3.5, head_x + 8, y + 3.5, 1.4)
				_line(head_x, y + 3.5, head_x + 8, y - 3.5, 1.4)
			var mark := Vector3i(column.x, column.y, pitch.x * 5 + pitch.y)
			if marks.has(mark) and bool(note.get("pitch_required", true)):
				var sign_data: Vector3i = marks[mark]
				var sign_x := x - sign_data.y
				arpeggio_x = minf(arpeggio_x, sign_x - 4)
				if sign_data.z:
					_glyph(ACCIDENTAL_PARENS[0], sign_x, y, note_scale)
					sign_x += _music_width(ACCIDENTAL_PARENS[0]) * note_scale
				_glyph(sign_data.x, sign_x, y, note_scale)
				if sign_data.z:
					sign_x += _music_width(sign_data.x) * note_scale
					_glyph(ACCIDENTAL_PARENS[1], sign_x, y, note_scale)
				marks.erase(mark)
			_draw_note_tie(note, event, ties, x, Vector2(head_x, y))
			var dot_y := y - SPACE / 2 if is_zero_approx(fmod(y - top, SPACE)) else y
			_dots(head_x + 13, dot_y, duration.y)
			previous_y = y
		if head_style != "none":
			high = minf(high, y)
			low = maxf(low, y)
		var string := int(note.string)
		if not tab_labels.has(string): tab_labels[string] = []
		var entry := {"x": x + 4, "label": _fret_label(note), "note_index": int(note.note_index), "staff_y": y,
			"column": column, "staff": int(event.get("staff", 0)), "voice": int(event.voice)}
		tab_labels[string].append(entry)
		entries.append(entry)
	if low > high:
		var strum := _written_strum(event)
		if not strum.is_empty(): _draw_written_strum(arpeggio_x - 2.0, high, low, strum)
		elif event.notes.any(func(note: Dictionary) -> bool: return note.get("written_arpeggio", false)):
			Markings.draw_arpeggio(drawing_surface, arpeggio_x, high, low, INK, note_scale)
	return {"x": x, "high": high if is_finite(high) else top + 2 * SPACE,
		"low": low if is_finite(low) else top + 2 * SPACE, "flags": maxi(0, roundi(log(duration.x) / log(2)) - 2),
		"scale": note_scale, "grace": grace, "slash": grace and bool(event.get("grace_slash", true)),
		"stem_direction": stem_direction, "entries": entries}


func _draw_note_tie(note: Dictionary, event: Dictionary, ties: Dictionary, x: float, head: Vector2) -> void:
	if not bool(note.tie_in) and not bool(note.tie_out): return
	var key := Vector4i(int(event.get("staff", 0)), int(event.voice), int(note.string), int(note.midi))
	if bool(note.tie_in):
		# A new system or an alternate ending needs only a short incoming curve.
		var origin = note.get("written_tie_from", key)
		var start: Dictionary = ties.get(origin, {})
		var side := float(start.get("side", -1.0 if note.get("tie_in_placement") == "above" else 1.0))
		var from: Vector2 = start.get("point", Vector2(x - 12, head.y + 4 * side))
		_tie(from, head + Vector2(1, 4 * side), side)
		ties.erase(origin)
	if bool(note.tie_out):
		var side := -1.0 if note.get("tie_out_placement") == "above" else 1.0
		ties[note.get("written_tie_id", key)] = {"point": head + Vector2(7, 4 * side), "side": side}


func _tie(start: Vector2, end: Vector2, side: float) -> void:
	var points := PackedVector2Array()
	for i in 13:
		var t := i / 12.0
		points.append(start.lerp(end, t) + Vector2(0, sin(t * PI) * 4 * side))
	drawing_surface.draw_polyline(points, INK, 1.1, true)


func _dots(x: float, y: float, count: int) -> void:
	for i in count: drawing_surface.draw_circle(Vector2(x + i * 3.5, y), 1.3, INK, true, -1, true)


func _stems(chords: Array, top: float, polyphonic: bool, voice: int) -> void:
	if chords.is_empty(): return
	var high := INF
	var low := -INF
	for chord: Dictionary in chords:
		high = minf(high, chord.high)
		low = maxf(low, chord.low)
	var stem_scale := float(chords[0].get("scale", 1.0))
	var automatic := true if bool(chords[0].get("grace", false)) else (voice == 0 if polyphonic else (low + high) / 2 > top + 2 * SPACE)
	var up := Markings.stem_points_up(chords[0].stem_direction, automatic)
	var direction := -1 if up else 1
	var edges := PackedFloat32Array()
	for chord: Dictionary in chords: edges.append(chord.high if up else chord.low)
	var tips := Markings.beam_tips(edges, up, SPACE * stem_scale, not str(chords[0].stem_direction).is_empty()
		and not chords[0].get("shared", false))
	var last_x := 0.0
	var last_flags := 0
	for i in chords.size():
		var chord: Dictionary = chords[i]
		var tip := tips[i]
		var x: float = chord.x + (8.4 if up else 0.5) * stem_scale
		var flags := int(chord.flags)
		for entry: Dictionary in chord.entries:
			if chord.get("shared", false):
				entry.shared_beam_y = tip
			if not entry.has("stem_y"):
				entry.stem_y = tip
				entry.stem_up = up
		if chord.has("tuplet"):
			chord.tuplet.top = minf(chord.tuplet.top, tip - 5)
		_line(x, chord.low if up else chord.high, x, tip, 1.05)
		if i == 0 and bool(chord.get("slash", false)):
			_line(x - 4, tip + 12, x + 7, tip + 6)
		if chords.size() == 1 and flags > 0:
			_glyph(57920 + 2 * (flags - 1) + (0 if up else 1), x, tip, stem_scale)
		elif chords.size() > 1:
			var common := mini(flags, last_flags)
			for level in common:
				var y := tip - direction * level * 4.7 * stem_scale
				_line(last_x, y + tips[i - 1] - tip, x, y, 3.0 * stem_scale)
			var next_flags := int(chords[i + 1].flags) if i + 1 < chords.size() else 0
			for level in range(maxi(common, next_flags), flags):
				var y := tip - direction * level * 4.7 * stem_scale
				_line(x, y, x + (6 if i == 0 else -6), y, 3.0 * stem_scale)
		last_flags = flags
		last_x = x
