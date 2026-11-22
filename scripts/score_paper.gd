@tool
extends Control
## A continuous stack of printed pages. Notation uses unscaled paper coordinates.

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
const TAB_SPACE := 11.0
const MUSIC_SIZE := 32 # Bravura uses four staff spaces per em.
const PAPER := Color("#fffcf5")
const INK := Color("#272421")
const SECONDARY := Color("#635d55")
const RULE := Color("#635f57")
const PREVIEW_SELECTION := Color("#248448")
const PREVIEW_CURSOR := Color("#126ea0")
const DIATONIC := [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
const NATURAL_PITCHES := [0, 2, 4, 5, 7, 9, 11]
const SHARP_ORDER := [3, 0, 4, 1, 5, 2, 6] # F C G D A E B
const SHARP_LINES := [0, 3, -1, 2, 5, 1, 4] # Half-spaces below the treble staff's top line.
const FLAT_LINES := [4, 1, 5, 2, 6, 3, 7]
const ACCIDENTAL_GLYPHS := [57956, 57952, 57953, 57954, 57955] # Double flat through double sharp.
const ACCIDENTAL_PARENS := [0xE26A, 0xE26B]
const SIGN_WIDTH := 8.0
const FINGER_SIZE := 10
const BEFORE_GRACE_NOTES := -2147483648
const NO_KEY_CHANGES := []
const TONES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
# Movable-do names in circle-of-fifths order, from seven flats to seven sharps.
const DO_NAMES := ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"]
const LA_NAMES := ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯", "G♯", "D♯", "A♯"]

var bars: Array = []
var pages: Array = []
var _page_transform := Transform2D.IDENTITY
var _paper_width := PAGE_WIDTH
var _layouts: Array[Dictionary] = []
var _bar_regions: Array[Rect2] = []
var _layout_font: Font
var _first_visible := 0
var _last_visible := 0
var sheet_scale := 1.0
var _song: Dictionary
var _track: Dictionary
var _strings := 6
var _bass := false
var _spellings := {}
var _tied_spellings := {}
var _techniques := Techniques.new()
var _markings := Markings.new()
var _tuplets: Array[Dictionary] = []
var _source_endings := false
var _opening_extra := 0.0
var _finger_ink := {}
var _fret_widths := {}
var _music_widths := {}


func _ready() -> void:
	if Engine.is_editor_hint():
		var demo := preload("res://scripts/midi_chart.gd").load_file("res://tests/fixtures/songs/小星星.mid")
		if demo.get("ok", false): set_track(demo, demo.tracks[0], true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		queue_redraw()
	if what == NOTIFICATION_THEME_CHANGED and not bars.is_empty() and get_theme_default_font() != _layout_font:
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
		_strings = int(track.get("string_count", 6))
		_bass = int(track.get("program", -1)) in range(32, 40)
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


func set_zoom(value: float) -> void:
	sheet_scale = value
	var height := page_top(pages.size()) - PAGE_GAP * value if not pages.is_empty() else 0.0
	custom_minimum_size = Vector2(_paper_width * value, height)
	queue_redraw()


func page_top(index: int) -> float:
	return index * (PAGE_HEIGHT + PAGE_GAP) * sheet_scale


func page_at(y: float) -> int:
	return clampi(floori(y / page_top(1)), 0, maxi(0, pages.size() - 1))


func set_visible_region(top: float, height: float) -> void:
	var first := page_at(top)
	var last := page_at(top + height)
	if first == _first_visible and last == _last_visible: return
	_first_visible = first
	_last_visible = last
	queue_redraw()


func bar_at_position(position: Vector2) -> int:
	if pages.is_empty() or position.y < 0: return -1
	var unscaled := position / sheet_scale
	for row: Dictionary in pages[page_at(position.y)]:
		for index in range(row.start, row.end):
			if _bar_regions[index].has_point(unscaled): return index
	return -1


func bar_region(index: int) -> Rect2:
	if index < 0 or index >= _bar_regions.size(): return Rect2()
	var region := _bar_regions[index]
	return Rect2(region.position * sheet_scale, region.size * sheet_scale)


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
	return _playhead_x(index, local_beat, next_bar) * sheet_scale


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


func _key_alter(letter: int, fifths: int) -> int:
	var order := SHARP_ORDER.find(letter)
	if order < fifths: return 1
	if order >= 7 + fifths: return -1
	return 0


func _spelling(note: Dictionary, fifths: int) -> Vector2i:
	var midi := int(note.midi)
	if not _spellings.has(fifths):
		var pitches: Array[Vector2i] = []
		for pc in 12:
			var letter := int(DIATONIC[pc])
			if fifths < 0 and pc != NATURAL_PITCHES[letter]: letter += 1
			pitches.append(Vector2i(letter, pc - int(NATURAL_PITCHES[letter])))
		# Prefer diatonic notes of this key, including E♯, B♯, C♭ and F♭.
		for letter in 7:
			var alter := _key_alter(letter, fifths)
			pitches[posmod(int(NATURAL_PITCHES[letter]) + alter, 12)] = Vector2i(letter, alter)
		_spellings[fifths] = pitches
	var spelling: Vector2i = _spellings[fifths][posmod(midi, 12)]
	if note.has("written_step"): spelling = Vector2i(note.written_step, note.written_alter)
	# Guitar and bass are written an octave above their sounding pitch.
	var octave := floori((midi + 12 - int(NATURAL_PITCHES[spelling.x]) - spelling.y) / 12.0)
	return Vector2i(octave * 7 + spelling.x, spelling.y)


func _note_y(step: int) -> float:
	# The lower staff line is E4 (treble) or G2 (bass).
	return 4 * SPACE - (step - (25 if _bass else 37)) * SPACE / 2


func _key_at(bar: Dictionary, beat: float) -> int:
	var fifths := int(bar.get("key_fifths", 0))
	for change: Dictionary in bar.get("key_changes", NO_KEY_CHANGES):
		if float(change.beat) > beat: break
		fifths = int(change.get("key_fifths", 0))
	return fifths


func _column(event: Dictionary) -> Vector2i:
	return Vector2i(roundi(float(event.beat) * 960), -int(event.get("grace_before", 0)))


func _meter_change(index: int) -> bool:
	if index == 0: return true
	var bar: Dictionary = bars[index]
	var previous: Dictionary = bars[index-1]
	return bar.numerator != previous.numerator or bar.denominator != previous.denominator or bar.get("time_symbol", "") != previous.get("time_symbol", "")


# Mark positions use the previous order for cancellations, then the new signature.
func _signature(previous: int, current: int) -> Array[Vector2i]:
	var marks: Array[Vector2i] = []
	for i in absi(previous):
		var letter := int(SHARP_ORDER[i if previous > 0 else 6 - i])
		if _key_alter(letter, current) == 0:
			marks.append(Vector2i(SHARP_LINES[i] if previous > 0 else FLAT_LINES[i], 0))
	for i in absi(current):
		marks.append(Vector2i(SHARP_LINES[i] if current > 0 else FLAT_LINES[i], signi(current)))
	return marks


func _draw_signature(marks: Array[Vector2i], x: float, top: float) -> void:
	for mark in marks:
		_glyph(57953 + mark.y, x, top + (mark.x + (2 if _bass else 0)) * SPACE / 2)
		x += SIGN_WIDTH


# Header positions are measured in the same paper units as the glyphs we draw.
func _header(index: int, line_start: bool) -> Dictionary:
	var bar: Dictionary = bars[index]
	var key := int(bar.get("key_fifths", 0))
	var previous := _key_at(bars[index-1], INF) if index > 0 else 0
	var signs: Array[Vector2i] = []
	if line_start or key != previous: signs = _signature(previous, key)
	var x := 5.0
	if not signs.is_empty(): x += SIGN_WIDTH * signs.size() + 3
	var meter_x := x
	var digits := 0
	var glyph := 0
	if _meter_change(index):
		var symbol := str(bar.get("time_symbol", ""))
		if symbol in ["common", "cut"]:
			glyph = 0xE08A if symbol == "common" else 0xE08B
			x += _music_width(glyph) + 6
		else:
			digits = maxi(str(int(bar.numerator)).length(), str(int(bar.denominator)).length())
			x += 10 * digits + 9
	var repeat_x := x if x > 5 else 0.0
	if bool(bar.repeat_start): x = repeat_x + 13
	return {"signs": signs, "meter_x": meter_x, "glyph": glyph, "digits": digits,
		"repeat_x": repeat_x, "inset": x + 4}


# Measure the left and right ink at each onset before choosing a line break.
# The staff and TAB share an onset, so use the larger of their two footprints.
func _measure_bar(bar: Dictionary, bar_index := 0) -> Dictionary:
	var signatures := {}
	var key := int(bar.get("key_fifths", 0))
	for change: Dictionary in bar.get("key_changes", NO_KEY_CHANGES):
		var next_key := int(change.get("key_fifths", 0))
		if next_key != key:
			signatures[Vector2i(roundi(float(change.beat) * 960), BEFORE_GRACE_NOTES)] = _signature(key, next_key)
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
	for event: Dictionary in bar.events:
		var voice := Vector2i(int(event.get("staff", 0)), int(event.voice))
		if not voices.has(voice):
			voices[voice] = []
			rhythms[voice] = []
		voices[voice].append(event)
		var rhythm := _rhythm(event)
		rhythms[voice].append(rhythm)
		has_tuplets = has_tuplets or rhythm.z > 0
		var column := _column(event)
		columns[column] = true
		var event_key := _key_at(bar, float(event.beat))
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
		if event.notes.size() > 1: ink.y = maxf(ink.y, 18.0)
		if column.y < 0: ink.y = maxf(ink.y, 17.0)
		var has_fingering := false
		for note: Dictionary in event.notes:
			has_fingering = has_fingering or note.has("left_hand_finger")
			var label := _fret_label(note)
			var half_width := _fret_width(label) / 2 + 1
			ink.x = maxf(ink.x, half_width - 4)
			ink.y = maxf(ink.y, half_width + 4)
			var technique_ink: Vector2 = _techniques.ink(note)
			ink.x = maxf(ink.x, technique_ink.x)
			ink.y = maxf(ink.y, technique_ink.y)
			if bool(note.tie_in) or not bool(note.get("pitch_required", true)): continue
			var pitch := _spelling(note, key)
			if not note.get("written_accidental", false) and pitch.y == int(accidentals.get(pitch.x, _key_alter(posmod(pitch.x, 7), key))): continue
			var code := int(ACCIDENTAL_GLYPHS[pitch.y + 2])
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
		bounds[column] = ink
		if has_fingering: fingering_events.append(event)

	var fingerings := {}
	for event: Dictionary in fingering_events:
		var column := _column(event)
		if not fingerings.has(column): fingerings[column] = []
		var entries: Array = fingerings[column]
		_layout_fingerings(event, column, keys_at[column], marks, entries)
		var ink: Vector2 = bounds.get(column, Vector2.ZERO)
		for entry: Dictionary in entries:
			var rect: Rect2 = entry.ink
			ink.x = maxf(ink.x, -rect.position.x)
			ink.y = maxf(ink.y, rect.end.x)
		bounds[column] = ink

	var group_length := 4.0 / float(bar.denominator)
	if int(bar.numerator) > 3 and int(bar.numerator) % 3 == 0 and int(bar.denominator) == 8:
		group_length *= 3
	for voice: Vector2i in voices:
		var groups: Array[String] = []
		for i in voices[voice].size():
			var event: Dictionary = voices[voice][i]
			var duration: Vector3i = rhythms[voice][i]
			var beams: bool = duration.x >= 8 and not event.notes.is_empty()
			groups.append(_beam_group(bar_index, event, group_length) if beams else "")
		for i in groups.size():
			if groups[i].is_empty() or (i > 0 and groups[i-1] == groups[i]) or (i+1 < groups.size() and groups[i+1] == groups[i]): continue
			var column := _column(voices[voice][i])
			var high := INF
			var low := -INF
			for note: Dictionary in voices[voice][i].notes:
				var y := _note_y(_spelling(note, keys_at[column]).x)
				high = minf(high, y)
				low = maxf(low, y)
			var up: bool = voice.y == 0 if voices.size() > 1 else (high + low) / 2 > 2 * SPACE
			var ink: Vector2 = bounds[column]
			var flag := 57920 + 2 * (roundi(log(rhythms[voice][i].x) / log(2)) - 3) + (0 if up else 1)
			ink.y = maxf(ink.y, (8.4 if up else 0.5) + _music_width(flag))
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
		"has_tuplets": has_tuplets, "fingerings": fingerings}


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


func _layout_fingerings(event: Dictionary, column: Vector2i, key: int, marks: Dictionary, entries: Array) -> void:
	var right := -5.0
	# Keep the complete fingering column left of accidentals and either stem.
	for mark: Vector3i in marks:
		if mark.x == column.x and mark.y == column.y: right = minf(right, -float(marks[mark].y) - 3)
	var notes: Array = event.notes.duplicate()
	notes.sort_custom(func(a, b): return a.midi < b.midi)
	for note: Dictionary in notes:
		var label := str(note.get("left_hand_finger", ""))
		if label.is_empty(): continue
		var pitch := _spelling(note, key)
		if bool(note.tie_in): pitch = _tied_spellings.get(int(note.note_index), pitch)
		var glyph := _fingering_ink(label)
		var baseline := Vector2(right - glyph.end.x, _note_y(pitch.x) - 5 - glyph.end.y)
		var rect := Rect2(baseline + glyph.position, glyph.size)
		# Adjacent chord tones keep their own height; stagger only their labels.
		for other: Dictionary in entries:
			var occupied: Rect2 = other.ink
			if rect.grow(1.5).intersects(occupied):
				var shift := occupied.position.x - 3 - rect.end.x
				baseline.x += shift
				rect.position.x += shift
		entries.append({"label": label, "baseline": baseline, "ink": rect, "note_index": int(note.note_index)})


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
	var point := Vector3i(bar_index, _column(event).x, _column(event).y)
	for i in _tuplets.size():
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
	return "beat:%d" % floori((float(event.beat) + 0.00001) / group_length)


func _draw_tuplets(row: Dictionary, columns: Dictionary) -> void:
	for span in _tuplets:
		var first := int(span.start.bar)
		var last := int(span.end.bar)
		if first >= int(row.end) or last < int(row.start): continue
		var starts_here := first >= int(row.start)
		var ends_here := last < int(row.end)
		var x1: float = columns[first].get(_column(span.start), MARGIN + CLEF_WIDTH) if starts_here else MARGIN + CLEF_WIDTH
		var x2: float = columns[last].get(_column(span.end), row.right - 5) + 8 if ends_here else float(row.right) - 2
		var below: bool = span.get("placement", "above") == "below"
		var direction := -1.0 if below else 1.0
		var y: float = row.staff_top + (row.tuplet_bottom if below else row.tuplet_top) - direction * int(span.get("level", 0)) * 14
		var label := ""
		var number_style := str(span.get("show_number", "actual"))
		if number_style != "none":
			label = "%d:%d" % [int(span.number), int(span.normal)] if number_style == "both" else str(int(span.number))
		var center := (x1 + x2) / 2
		var label_width := _layout_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		if bool(span.get("bracket", true)):
			var gap := label_width / 2 + 3 if not label.is_empty() else 0.0
			_line(x1, y, center - gap, y)
			_line(center + gap, y, x2, y)
			if starts_here: _line(x1, y, x1, y + direction * 5)
			if ends_here: _line(x2, y, x2, y + direction * 5)
		if not label.is_empty(): _text(label, center - label_width / 2, y + 4, 11)


func _paginate() -> void:
	pages.clear()
	_tied_spellings.clear()
	_layouts.clear()
	_bar_regions.clear()
	_layout_font = get_theme_default_font()
	_finger_ink.clear()
	_fret_widths.clear()
	_techniques.configure(_track, bars, _layout_font)
	_markings.configure(_track, bars, _layout_font)
	_opening_extra = maxf(0, _markings.opening_tempo_height() - 28) if not bars.is_empty() else 0.0
	_tuplets.clear()
	_source_endings = false
	for span: Dictionary in _track.get("score_spans", []):
		if span.kind == "tuplet": _tuplets.append(span)
		if span.kind == "ending": _source_endings = true
	_paper_width = PAGE_WIDTH
	for index in bars.size(): _layouts.append(_measure_bar(bars[index], index))
	var open_ties := {}
	var rows: Array = []
	var y := 155.0 + _opening_extra
	var start := 0
	var room := PAGE_WIDTH - 2 * MARGIN - CLEF_WIDTH
	while start < bars.size():
		var widths: Array[float] = []
		var needed := 0.0
		for index in range(start, mini(start + BARS_PER_ROW, bars.size())):
			var layout := _layouts[index]
			var header := _header(index, index == start)
			var minimum := maxf(48.0, float(header.inset) + layout.ink_width + layout.trailing)
			if not widths.is_empty() and needed + minimum > room: break
			layout.header = header
			widths.append(minimum)
			needed += minimum
		var end := start + widths.size()
		var target := maxf(room, needed)
		# Leave an ordinary short ending at its usual length.
		if end == bars.size() and needed <= room * widths.size() / BARS_PER_ROW:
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
		var row := _system(start, end, open_ties)
		row.widths = widths
		row.right = MARGIN + CLEF_WIDTH + target
		_paper_width = maxf(_paper_width, float(row.right) + MARGIN)
		if not rows.is_empty() and y + float(row.height) > PAGE_HEIGHT - 45:
			pages.append(rows)
			rows = []
			y = 78.0
		row.y = y
		rows.append(row)
		y += float(row.height)
		start = end
	if not rows.is_empty(): pages.append(rows)
	for page: int in pages.size():
		var page_y := page * (PAGE_HEIGHT + PAGE_GAP)
		for row: Dictionary in pages[page]:
			var x := MARGIN + CLEF_WIDTH
			for width: float in row.widths:
				var index := _bar_regions.size()
				_bar_regions.append(Rect2(x, page_y + float(row.y), width, float(row.height)))
				_layouts[index].columns = _column_positions(index, x, x + width)
				x += width


func _system(start: int, end: int, open_ties: Dictionary) -> Dictionary:
	var highest := 0.0
	var lowest := 4 * SPACE
	var finger_top := INF
	var has_tuplets := false
	for bar_index in range(start, end):
		has_tuplets = has_tuplets or _layouts[bar_index].has_tuplets
		for entries: Array in _layouts[bar_index].fingerings.values():
			for entry: Dictionary in entries: finger_top = minf(finger_top, float(entry.ink.position.y))
		for event: Dictionary in bars[bar_index].events:
			var key := _key_at(bars[bar_index], float(event.beat))
			for note: Dictionary in event.notes:
				var pitch := _spelling(note, key)
				if bool(note.tie_in) or bool(note.tie_out):
					var id := Vector4i(int(event.get("staff", 0)), int(event.voice), int(note.string), int(note.midi))
					# A held note keeps its original staff position across a change of key.
					if bool(note.tie_in) and open_ties.has(id):
						pitch = open_ties[id]
						_tied_spellings[int(note.note_index)] = pitch
					if bool(note.tie_out): open_ties[id] = pitch
					else: open_ties.erase(id)
				var y := _note_y(pitch.x)
				highest = minf(highest, y)
				lowest = maxf(lowest, y)
	var above := maxf(28.0, maxf(27.0 - highest, 11.0 - finger_top)) + (14.0 if has_tuplets else 0.0)
	var tab_y := maxf(78.0, lowest + 39) + _techniques.clearance(start, end)
	var tuplet_levels := Vector2.ZERO
	for span in _tuplets:
		if int(span.start.bar) >= end or int(span.end.bar) < start: continue
		var height := 14.0 * (int(span.get("level", 0)) + 1)
		if span.get("placement", "above") == "below": tuplet_levels.y = maxf(tuplet_levels.y, height)
		else: tuplet_levels.x = maxf(tuplet_levels.x, height)
	above += maxf(0, tuplet_levels.x - (14.0 if has_tuplets else 0.0))
	tab_y += tuplet_levels.y + _markings.middle_clearance(start, end)
	var marking_space := _markings.clearance(start, end)
	var extra_above := marking_space.x + 16 if marking_space.x > 0 else 0.0
	return {"start": start, "end": end, "above": above + extra_above, "tab_y": tab_y,
		"extra_above": extra_above, "mark_bottom_offset": maxf(4 * SPACE, lowest + 27) + tuplet_levels.y,
		"tuplet_top": minf(highest - 35, finger_top - 8), "tuplet_bottom": lowest + 35,
		"height": above + extra_above + tab_y + (_strings - 1) * TAB_SPACE + 29 + marking_space.y}


func _draw() -> void:
	if pages.is_empty(): return
	for index in range(_first_visible, _last_visible + 1):
		_draw_page(index)


func _draw_page(index: int) -> void:
	var origin := Vector2(0.0, page_top(index))
	_page_transform = Transform2D(0.0, Vector2.ONE * sheet_scale, 0.0, origin)
	draw_set_transform_matrix(_page_transform)
	var width := PAGE_WIDTH
	for row: Dictionary in pages[index]: width = maxf(width, float(row.right) + MARGIN)
	draw_rect(Rect2(0, 0, width, PAGE_HEIGHT), PAPER)
	var margin_width := PAGE_WIDTH - MARGIN * 2
	var title := str(_song.get("title", ""))
	if index == 0:
		_text(title, MARGIN, 50, 29, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
		var subtitle := str(_song.get("subtitle", ""))
		if subtitle.is_empty(): subtitle = str(_song.get("album", ""))
		_text(subtitle, MARGIN, 75, 16, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
		var credit := str(_song.get("composer", ""))
		var artist := str(_song.get("artist", ""))
		if credit.is_empty(): credit = artist
		elif not artist.is_empty() and artist != credit: credit += " · " + artist
		_text(credit, PAGE_WIDTH / 2, 103, 16, PAGE_WIDTH / 2 - MARGIN, HORIZONTAL_ALIGNMENT_RIGHT)
		var track_name := Instruments.part_name(_track)
		if track_name != title: _text(track_name, MARGIN, 103, 16, margin_width / 2)
		var tuning_names := PackedStringArray()
		for pitch: int in _track.get("tuning", []):
			tuning_names.append(TONES[posmod(pitch, 12)])
		var tempo_end := _draw_opening_marks(bars[0])
		var tuning_label := "  ".join(tuning_names)
		if int(_track.get("capo", 0)) > 0: tuning_label += "  ·  " + tr("变调夹 · %d 品") % int(_track.capo)
		var tuning_left := maxf(PAGE_WIDTH / 2, tempo_end + 20)
		_text(tuning_label, tuning_left, 133 + _opening_extra, 14, PAGE_WIDTH - MARGIN - tuning_left, HORIZONTAL_ALIGNMENT_RIGHT, SECONDARY)
	else:
		_text(title, MARGIN, 48, 17, margin_width, HORIZONTAL_ALIGNMENT_CENTER)
	_text("%d" % (index + 1), MARGIN, PAGE_HEIGHT - 19, 13, margin_width, HORIZONTAL_ALIGNMENT_CENTER, SECONDARY)
	for row: Dictionary in pages[index]:
		_draw_system(row)


func _draw_opening_marks(bar: Dictionary) -> float:
	var x := MARGIN
	var font := get_theme_default_font()
	if bar.has("key_fifths"):
		var index := int(bar.key_fifths) + 7
		var key := "6=%s" % LA_NAMES[index] if bar.get("key_mode", "") == "minor" else "1=%s" % DO_NAMES[index]
		_text(key, x, 133 + _opening_extra, 18)
		x += font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x + 14

	var numerator := str(int(bar.numerator))
	var denominator := str(int(bar.denominator))
	var width := maxf(font.get_string_size(numerator, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x,
		font.get_string_size(denominator, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x) + 5
	_text(numerator, x, 124 + _opening_extra, 15, width, HORIZONTAL_ALIGNMENT_CENTER)
	_line(x, 126 + _opening_extra, x + width, 126 + _opening_extra)
	_text(denominator, x, 141 + _opening_extra, 15, width, HORIZONTAL_ALIGNMENT_CENTER)
	x += width + 19
	_markings.draw_opening_tempo(self, x, 133 + _opening_extra)
	return x + _markings.opening_tempo_width()


func _text(value: String, x: float, y: float, font_size: int, width := -1.0, align := HORIZONTAL_ALIGNMENT_LEFT, color := INK) -> void:
	var font := get_theme_default_font()
	if width > 0:
		while font_size > 10 and font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
			font_size -= 1
	draw_string(font, Vector2(x, y), value, align, width, font_size, color)


func _glyph(code: int, x: float, y: float, glyph_scale := 1.0) -> void:
	draw_char(MUSIC, Vector2(x, y), String.chr(code), roundi(MUSIC_SIZE * glyph_scale), INK)


func _line(x1: float, y1: float, x2: float, y2: float, width := 1.0, color := INK) -> void:
	# Rules and stems remain visible even when scaled below a pixel.
	draw_line(Vector2(x1, y1), Vector2(x2, y2), color, maxf(width, 1.0 / sheet_scale), true)


func _draw_system(row: Dictionary) -> void:
	var top: float = row.y + row.above
	var tab: float = top + row.tab_y
	var bottom := tab + (_strings - 1) * TAB_SPACE
	var start_x := MARGIN + CLEF_WIDTH
	var right := float(row.right)
	for i in 5:
		_line(MARGIN, top + i * SPACE, right, top + i * SPACE, 0.85, RULE)
	for i in _strings:
		_line(MARGIN, tab + i * TAB_SPACE, right, tab + i * TAB_SPACE, 0.85, RULE)
	_line(MARGIN, top, MARGIN, bottom)
	_glyph(57444 if _bass else 57426, MARGIN + 4, top + (SPACE if _bass else 3 * SPACE))
	var middle := (tab + bottom) / 2
	if _strings >= 4:
		for i in 3:
			_text("TAB"[i], MARGIN + 9, middle + (i - 1) * 11 + 4, 12)
	else:
		_text("TAB", MARGIN + 3, middle + 4, 10)
	var pending_ties := {}
	var anchors := {}
	var columns := {}
	row.staff_top = top
	row.staff_bottom = top + 4 * SPACE
	row.mark_bottom = top + float(row.mark_bottom_offset)
	row.tab_top = tab
	row.bottom = bottom
	row.mark_top = float(row.y) + float(row.extra_above)
	for i in range(row.start, row.end):
		var width := float(row.widths[i - int(row.start)])
		_draw_bar(i, start_x, width, top, tab, float(row.y) + 11, pending_ties, anchors, columns)
		start_x += width
	for pos: Vector2 in pending_ties.values():
		_tie(pos, Vector2(right - 1, pos.y))
	_techniques.draw_system(self, row, anchors, tab)
	_draw_tuplets(row, columns)
	_markings.draw_system(self, row, columns, anchors)


func _draw_bar(index: int, x: float, width: float, top: float, tab: float, number_y: float, pending_ties: Dictionary, anchors: Dictionary, columns: Dictionary) -> void:
	var bar: Dictionary = bars[index]
	var right := x + width
	var bottom := tab + (_strings - 1) * TAB_SPACE
	_text(str(int(bar.number)), x + 2, number_y, 10, -1, HORIZONTAL_ALIGNMENT_LEFT, SECONDARY)
	var layout := _layouts[index]
	var header: Dictionary = layout.header
	_draw_signature(header.signs, x + 5, top)
	if header.glyph:
		_glyph(header.glyph, x + header.meter_x, top + 2 * SPACE)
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
		_line(right, top, right, top + 4 * SPACE)
		_line(right, tab, right, bottom)
		if index == bars.size() - 1:
			_line(right - 3, top, right - 3, top + 4 * SPACE, 2.0)
			_line(right - 3, tab, right - 3, bottom, 2.0)
	var positions: Dictionary = layout.columns
	for column: Vector2i in layout.signatures:
		_draw_signature(layout.signatures[column], float(positions[column]), top)
	columns[index] = positions
	var marks: Dictionary = layout.marks.duplicate()
	var voices: Dictionary = layout.voices
	var note_keys: Dictionary = layout.keys_at
	var tab_labels := {}
	if voices.is_empty(): _glyph(58595, (content + right) * 0.5 - 3, top + 2 * SPACE)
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
			if beat_group != beam_group or duration.x < 8 or event.notes.is_empty():
				_stems(beams, top, voices.size() > 1, voice.y)
				beams.clear()
			beat_group = beam_group
			if event.notes.is_empty():
				if voices[voice].size() == 1: pos = (content + right) * 0.5
				var rest_y := top + (1 if voice.y == 0 else 3) * SPACE if voices.size() > 1 else top + 2 * SPACE
				var rest := 58595 if voices[voice].size() == 1 and float(event.duration_beats) >= float(bar.length_beats) else 58595 + roundi(log(duration.x) / log(2))
				if rest == 58595: rest_y -= SPACE
				_glyph(rest, pos, rest_y)
				_dots(pos + 10, rest_y - 3, duration.y)
			else:
				var chord := _draw_notes(event, pos, top, column, note_keys[column], marks, pending_ties, duration, tab_labels)
				if fallback_tuplet:
					chord.tuplet = tuplets[-1]
					chord.tuplet.top = minf(chord.tuplet.top, chord.high - 11)
				if duration.x >= 8: beams.append(chord)
				elif duration.x > 1: _stems([chord], top, voices.size() > 1, voice.y)
		_stems(beams, top, voices.size() > 1, voice.y)
		for span: Dictionary in tuplets:
			var center := (float(span.first) + float(span.last)) / 2 + 4
			_text(str(span.number), center - 10, span.top, 10, 20, HORIZONTAL_ALIGNMENT_CENTER)
	for column: Vector2i in layout.fingerings:
		for entry: Dictionary in layout.fingerings[column]:
			var origin := Vector2(float(positions[column]), top)
			var rect: Rect2 = entry.ink
			draw_rect(Rect2(origin + rect.position - Vector2.ONE * 0.5, rect.size + Vector2.ONE), PAPER)
			_text(entry.label, origin.x + float(entry.baseline.x), origin.y + float(entry.baseline.y), FINGER_SIZE)
	_draw_tab_labels(tab_labels, tab)
	for string: int in tab_labels:
		for entry: Dictionary in tab_labels[string]:
			var half_width := _fret_width(entry.label) / 2 + 1
			anchors[entry.note_index] = {"x": entry.x, "y": tab + (_strings - 1 - string) * TAB_SPACE,
				"staff_y": entry.staff_y, "left": entry.x - half_width, "right": entry.x + half_width, "bar": index,
				"column": entry.column, "staff": entry.staff, "voice": entry.voice}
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
			draw_rect(Rect2(x - 1, y - 5, width + 2, 10), PAPER)
			draw_string(font, Vector2(x, y + 4.5), entry.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, INK)


func _meter(value: int, x: float, y: float, width: int) -> void:
	x += (width - str(value).length()) * 5
	for digit in str(value):
		_glyph(57472 + int(digit), x, y)
		x += 10


func _repeat_line(x: float, top: float, tab: float, direction: int) -> void:
	for y in [top, tab]:
		var span := 4 * SPACE if y == top else (_strings - 1) * TAB_SPACE
		_line(x, y, x, y + span, 2.4)
		_line(x + direction * 4, y, x + direction * 4, y + span)
		for dot_y in [-4, 4]:
			draw_circle(Vector2(x + direction * 8, y + span / 2 + dot_y), 1.7, INK, true, -1, true)


func _rhythm(event: Dictionary) -> Vector3i:
	if event.has("written_grace_denominator"):
		return Vector3i(event.written_grace_denominator, int(event.get("written_grace_dots", 0)), 0)
	if int(event.get("denominator", 0)) > 0:
		var count := int(event.get("tuplet_numerator", 0))
		return Vector3i(event.denominator, int(event.get("dots", 0)), count if count > 1 else 0)
	var closest := Vector3i(4, 0, 0)
	var error := INF
	var length := float(event.duration_beats)
	for denominator in [1, 2, 4, 8, 16, 32, 64, 128]:
		for shape: Vector3 in [Vector3(1, 0, 0), Vector3(1.5, 1, 0), Vector3(1.75, 2, 0), Vector3(2.0 / 3, 0, 3)]:
			var difference := absf(length - 4.0 * shape.x / denominator)
			if difference < error:
				error = difference
				closest = Vector3i(denominator, int(shape.y), int(shape.z))
	return closest


func _draw_notes(event: Dictionary, x: float, top: float, column: Vector2i, key: int, marks: Dictionary, ties: Dictionary, duration: Vector3i, tab_labels: Dictionary) -> Dictionary:
	var high := INF
	var low := -INF
	var head := 57506 if duration.x == 1 else (57507 if duration.x == 2 else 57508)
	var previous_y := INF
	var shifted := false
	var grace := int(event.get("grace_type", 0)) > 0 or column.y < 0
	var note_scale := 0.7 if grace else 1.0
	var by_pitch: Array = event.notes.duplicate()
	var entries: Array[Dictionary] = []
	by_pitch.sort_custom(func(a, b): return a.midi < b.midi)
	for note: Dictionary in by_pitch:
		var midi := int(note.midi)
		var pitch := _spelling(note, key)
		if bool(note.tie_in): pitch = _tied_spellings.get(int(note.note_index), pitch)
		var y := top + _note_y(pitch.x)
		high = minf(high, y)
		low = maxf(low, y)
		shifted = absf(previous_y - y) == SPACE / 2 and not shifted
		var head_x := x + (6.5 * note_scale if shifted else 0.0)
		for ledger in range(1, 1 + floori(maxf(top - y, y - top - 4 * SPACE) / SPACE)):
			var ledger_y := top - ledger * SPACE if y < top else top + (4 + ledger) * SPACE
			_line(head_x - 3, ledger_y, head_x + 11, ledger_y)
		if bool(note.get("pitch_required", true)):
			_glyph(head, head_x, y, note_scale)
		else:
			_line(head_x, y - 3.5, head_x + 8, y + 3.5, 1.4)
			_line(head_x, y + 3.5, head_x + 8, y - 3.5, 1.4)
		var mark := Vector3i(column.x, column.y, pitch.x * 5 + pitch.y)
		if marks.has(mark) and bool(note.get("pitch_required", true)):
			var sign_data: Vector3i = marks[mark]
			var sign_x := x - sign_data.y
			if sign_data.z:
				_glyph(ACCIDENTAL_PARENS[0], sign_x, y, note_scale)
				sign_x += _music_width(ACCIDENTAL_PARENS[0]) * note_scale
			_glyph(sign_data.x, sign_x, y, note_scale)
			if sign_data.z:
				sign_x += _music_width(sign_data.x) * note_scale
				_glyph(ACCIDENTAL_PARENS[1], sign_x, y, note_scale)
			marks.erase(mark)
		var tie_key := Vector4i(int(event.get("staff", 0)), int(event.voice), int(note.string), midi)
		if bool(note.tie_in):
			# A tie entering a new system starts just before its destination.
			var origin := Vector2(x - 12, y + 5)
			if ties.has(tie_key): origin = Vector2(ties[tie_key])
			_tie(origin, Vector2(head_x + 1, y + 5))
			ties.erase(tie_key)
		if bool(note.tie_out): ties[tie_key] = Vector2(head_x + 6, y + 5)
		var string := int(note.string)
		var fret := _fret_label(note)
		if not tab_labels.has(string): tab_labels[string] = []
		var entry := {"x": x + 4, "label": fret, "note_index": int(note.note_index), "staff_y": y,
			"column": column, "staff": int(event.get("staff", 0)), "voice": int(event.voice)}
		tab_labels[string].append(entry)
		entries.append(entry)
		var dot_y := y - SPACE / 2 if is_zero_approx(fmod(y - top, SPACE)) else y
		_dots(head_x + 13, dot_y, duration.y)
		previous_y = y
	return {"x": x, "high": high, "low": low, "flags": maxi(0, roundi(log(duration.x) / log(2)) - 2),
		"scale": note_scale, "grace": grace, "slash": grace and bool(event.get("grace_slash", true)), "entries": entries}


func _tie(start: Vector2, end: Vector2) -> void:
	var points := PackedVector2Array()
	for i in 13:
		var t := i / 12.0
		points.append(start.lerp(end, t) + Vector2(0, sin(t * PI) * 4))
	draw_polyline(points, INK, 1.1, true)


func _dots(x: float, y: float, count: int) -> void:
	for i in count: draw_circle(Vector2(x + i * 3.5, y), 1.3, INK, true, -1, true)


func _stems(chords: Array, top: float, polyphonic: bool, voice: int) -> void:
	if chords.is_empty(): return
	var high := INF
	var low := -INF
	for chord: Dictionary in chords:
		high = minf(high, chord.high)
		low = maxf(low, chord.low)
	var stem_scale := float(chords[0].get("scale", 1.0))
	var up := true if bool(chords[0].get("grace", false)) else (voice == 0 if polyphonic else (low + high) / 2 > top + 2 * SPACE)
	var direction := -1 if up else 1
	var tip := high - 3 * SPACE * stem_scale if up else low + 3 * SPACE * stem_scale
	var last_x := 0.0
	var last_flags := 0
	for i in chords.size():
		var chord: Dictionary = chords[i]
		var x: float = chord.x + (8.4 if up else 0.5) * stem_scale
		var flags := int(chord.flags)
		for entry: Dictionary in chord.entries:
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
				_line(last_x, y, x, y, 3.0 * stem_scale)
			var next_flags := int(chords[i + 1].flags) if i + 1 < chords.size() else 0
			for level in range(maxi(common, next_flags), flags):
				var y := tip - direction * level * 4.7 * stem_scale
				_line(x, y, x + (6 if i == 0 else -6), y, 3.0 * stem_scale)
		last_flags = flags
		last_x = x
