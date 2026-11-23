@tool
extends Control
## Display-only staff. The owning Highway supplies the one gameplay clock,
## target identities, performed pitch and transient judgement feedback.

const Notation = preload("res://scripts/performance_notation.gd")
const MUSIC := preload("res://assets/notation/Bravura.otf")
const LegatoImpact = preload("res://scripts/legato_impact_fx.gd")
const Markings = preload("res://scripts/score_markings.gd")
const COLORS := [Color("f18b9c"), Color("e4ca77"), Color("88b9f0"), Color("efb681"), Color("75d4b7"), Color("bba4ef"), Color("77d9e5"), Color("e7a6d6")]
const INK := Color("e8e9e7")
const RULE := Color("a8bdce", 0.62)
const HIT := Color("bee3fa")
const MAX_SIGNATURE_GLYPHS := 14
const SHARP_LINES := [0, 3, -1, 2, 5, 1, 4]
const FLAT_LINES := [4, 1, 5, 2, 6, 3, 7]
const TECHNIQUE_CAPTIONS := [["palm_mute", "P.M."], ["let_ring", "l.r."], ["tap", "T"], ["slap", "S"],
	["pop", "P"], ["trill", "tr."], ["tremolo", "trem."]]

@export var editor_demo := true
var highway
var _notation := Notation.new()
var _symbols := Markings.new()
var _events: Array[Dictionary] = []
var _ending_keys := PackedInt32Array()
var _minimum_step := 37
var _maximum_step := 45
var _space := 18.0
var _top := 0.0
var _hit := 108.0
var _score_right := 1000.0
var _timeline_right := 1000.0
var _left_beat := 0.0
var _right_beat := 0.0
var _head_beat_offsets := Vector2.ZERO
var _beat_positions := {}
var _staff_from_global := Transform2D.IDENTITY
var _highway_to_global := Transform2D.IDENTITY
var _highway_hit := 0.0
var _highway_end := 0.0
var _drawing_scroll := false
var _canvas: Control
var _now := 0
var _wall := 0
var _targets := {}
var _source_targets := {}
var _runtime_by_id := {}
var _cached_chart_start := -1
var _anchors := {}
var _source_anchors := {}
var _visible_events: Array[Dictionary] = []
var _chord_font := SystemFont.new()
var _head_glyphs := {}
var _finger_glyphs := {}
var _finger_font: Font
var _fingering_ink: Array[Rect2] = []
var _caption_jobs: Array[Dictionary] = []
var _defer_captions := false
@onready var _scroll_clip: Control = $ScrollClip
@onready var _scroll_content: Control = $ScrollClip/ScrollContent


func _ready() -> void:
	set_process(Engine.is_editor_hint())
	_chord_font.font_names = PackedStringArray(["Times New Roman", "Liberation Serif", "Noto Serif"])
	_chord_font.font_weight = 700
	if editor_demo and highway == null and _events.is_empty(): _set_demo()


func set_track(track: Dictionary, prepared: Dictionary = {}) -> void:
	if prepared.is_empty(): prepared = prepare_track(track)
	_runtime_by_id.clear()
	_notation = prepared.notation
	_events = prepared.events
	_ending_keys = prepared.ending_keys
	_head_beat_offsets = prepared.head_offsets
	_minimum_step = prepared.minimum_step
	_maximum_step = prepared.maximum_step
	queue_redraw()


static func prepare_track(track: Dictionary) -> Dictionary:
	var notation := Notation.new()
	notation.configure(track)
	var events: Array[Dictionary] = []
	var ending_keys := PackedInt32Array()
	var offsets := Vector2.ZERO
	var minimum := 25 if notation.clef == "bass" else 37
	var maximum := minimum + 8
	for bar: Dictionary in notation.bars:
		var key_changes: Array = bar.get("key_changes", [])
		ending_keys.append(int(bar.get("key_fifths", 0)) if key_changes.is_empty() else int(key_changes.back().get("key_fifths", 0)))
		for event: Dictionary in bar.get("events", []):
			events.append(event)
			var heads: Array = event.get("notes", []).duplicate()
			heads.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.step) < int(b.step))
			event["ordered_staff_heads"] = heads
			for note: Dictionary in heads:
				var offset := _head_beat(note, event) - float(event.beat)
				offsets.x = minf(offsets.x, offset)
				offsets.y = maxf(offsets.y, offset)
				minimum = mini(minimum, int(note.step))
				maximum = maxi(maximum, int(note.step))
	events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))
	return {"notation": notation, "events": events, "ending_keys": ending_keys,
		"head_offsets": offsets, "minimum_step": minimum, "maximum_step": maximum}


func _process(_delta: float) -> void:
	# During play, the Highway redraws the staff after updating the shared view.
	if Engine.is_editor_hint() and is_visible_in_tree(): queue_redraw()


func _set_demo() -> void:
	var notes: Array[Dictionary] = []
	for i in 7:
		notes.append({"beat": float(i), "duration_beats": 0.5 if i > 3 else 1.0,
			"midi": [64, 67, 69, 71, 72, 74, 76][i], "string": 5 - mini(i, 5), "fret": i + 3})
	set_track({"bpm": 80, "length_beats": 8.0, "beats_per_bar": 4, "notes": notes})


func _draw() -> void:
	if size.x < 140.0 or size.y < 80.0: return
	_canvas = self
	if _events.is_empty() and editor_demo and (Engine.is_editor_hint() or highway == null): _set_demo()
	_layout_staff()
	var controller: GuitarFeelLab = highway.controller if highway != null else null
	_now = controller._now() if controller != null else 0
	_wall = int(controller.clock_usec.call()) if controller != null else 0
	if highway != null:
		_staff_from_global = get_global_transform().affine_inverse()
		_highway_to_global = highway.get_global_transform()
		_highway_hit = highway._hit_x()
		_highway_end = highway.score_end_x()
		_hit = _local_x(_highway_hit)
		_timeline_right = _local_x(_highway_end)
	else:
		_hit = 108.0
		_timeline_right = size.x
	_beat_positions.clear()
	_targets.clear()
	_source_targets.clear()
	if controller != null:
		if _cached_chart_start != controller.chart_start_usec:
			_runtime_by_id.clear()
			_cached_chart_start = controller.chart_start_usec
		var feedback_notes := {}
		for feedback: Dictionary in highway._feedback.values():
			var id := int(feedback.get("id", -1))
			if _runtime_by_id.has(id): feedback_notes[id] = _runtime_by_id[id]
		_runtime_by_id = feedback_notes
		var visible_until := _now + roundi(highway._view_horizon_seconds(_now) * 1000000.0)
		for note: Dictionary in highway._visual_notes:
			if int(note.due_usec) > visible_until or int(note.due_usec) + int(note.duration_usec) < _now: continue
			_runtime_by_id[int(note.id)] = note
			_targets[_note_key(note)] = note
			if note.has("source_note_id"): _source_targets[_source_key(note)] = note
	for line in 5:
		var y := _top + line * _space
		_canvas.draw_line(Vector2(_hit, y), Vector2(_timeline_right, y), RULE, 1.8, true)
	# Preserve the four-bar x scale. Only clip scrolling ink at the left edge
	# of the fixed time signature; staff rules continue to the screen edge.
	_score_right = _draw_header(controller) - 6.0
	_left_beat = _beat_at_x(_hit, controller)
	_right_beat = _beat_at_x(_score_right, controller)
	_scroll_clip.size = Vector2(maxf(1.0, _score_right), size.y)
	_scroll_content.queue_redraw()


func draw_scroll(canvas: Control) -> void:
	_canvas = canvas
	_drawing_scroll = true
	var controller: GuitarFeelLab = highway.controller if highway != null else null
	_draw_bars(controller)
	_draw_sustain_glows(controller)
	_anchors.clear()
	_source_anchors.clear()
	_visible_events.clear()
	_fingering_ink.clear()
	_caption_jobs.clear()
	_defer_captions = true
	var left_beat := controller.beat_at_time(_now) if controller != null else -1.0
	var right_beat := controller.beat_at_time(_now + roundi((controller.scroll_horizon_s + 5.0) * 1000000.0)) if controller != null else 8.0
	# Written event times can precede or follow individual heads in a brush,
	# tie or grace group. Keep those offsets when rejecting offscreen events.
	left_beat = maxf(left_beat - 2.0, _beat_at_x(_hit - 28.0, controller) - _head_beat_offsets.y - 0.0001)
	right_beat = minf(right_beat, _right_beat - _head_beat_offsets.x + 0.0001)
	for i in range(_first_at_or_after(_events, left_beat), _events.size()):
		var event := _events[i]
		if float(event.beat) > right_beat: break
		if controller != null and (float(event.beat) < controller.practice_start_beat - 0.0001 or float(event.beat) >= controller._loop_beats): continue
		var x := _beat_x(float(event.beat))
		var visible := x >= _hit - 28.0 and x <= _score_right if event.get("notes", []).is_empty() else false
		for info: Dictionary in event.get("notes", []):
			var head_x := _beat_x(_head_beat(info, event))
			if head_x >= _hit - 28.0 and head_x <= _score_right: visible = true
		if not visible: continue
		_visible_events.append(event)
		_draw_event(event, x)
	_defer_captions = false
	_draw_connections()
	for job: Dictionary in _caption_jobs:
		_caption(job.text, job.point, job.tint, job.scale)
	_draw_markings()
	_draw_performed_pitch()
	# The live Highway owns one continuous line across either or both panes.
	if highway == null:
		_canvas.draw_line(Vector2(_hit, 14), Vector2(_hit, size.y - 14), Color(HIT, 0.10), 7.0, true)
		_canvas.draw_line(Vector2(_hit, 14), Vector2(_hit, size.y - 14), Color(HIT, 0.90), 2.5, true)
	_draw_judgements()
	_drawing_scroll = false


func _draw_sustain_glows(controller: GuitarFeelLab) -> void:
	if controller == null or not controller.follow_active or controller.phase == "complete": return
	for note: Dictionary in controller.target_notes:
		var due := int(note.due_usec)
		if due > _now: break
		var end := due + int(note.duration_usec)
		if end <= _now or note.status != "hit" or note.get("score_assist", false): continue
		var marks: Array = note.get("techniques", [])
		var harmonic := marks.has("harmonic")
		var vibrato: bool = highway._pure_vibrato(note)
		if not (harmonic or vibrato or marks.has("let_ring")): continue
		var info := _notation.note_info(note)
		var point := Vector2(_hit + 1.0, _step_y(float(info.step)))
		var age := float(_now - due) / 1000000.0
		var release := minf(0.26, float(end - due) / 1000000.0 * 0.60)
		var strength := smoothstep(0.0, release, float(end - _now) / 1000000.0)
		strength *= 1.0 if controller.is_note_sounding(note) else 0.66
		var tint := _note_tint(int(note.string))
		if vibrato:
			var cycle := TAU * age * 1000000.0 / float(highway.BOARD_VIBRATO_PERIOD_USEC)
			point.x += sin(cycle) * _space * 0.12
		_draw_sustain_light(point, tint, strength, age, harmonic)


func _draw_sustain_light(point: Vector2, tint: Color, strength: float, age: float, harmonic: bool) -> void:
	var radius := _space * (0.58 + 0.10 * sin(TAU * age * 1.9))
	var size_px := Vector2(radius * 2.7, radius * 2.1)
	_canvas.draw_texture_rect(highway._halo_texture, Rect2(point - size_px * 0.5, size_px), false, Color(tint, strength * 0.92))
	_canvas.draw_circle(point, _space * 0.10, Color(tint.lerp(Color.WHITE, 0.70), strength * 0.90), true, -1.0, true)
	if harmonic:
		var phase := fposmod(age * 1.8, 1.0)
		var ripple := lerpf(_space * 0.22, _space * 0.82, phase)
		_canvas.draw_arc(point, ripple, 0.0, TAU, 30, Color(tint, sin(PI * phase) * strength * 0.52), 1.2, true)


func _layout_staff() -> void:
	if highway != null:
		var rules: Vector2 = highway.staff_rules()
		_space = rules.y
		_top = rules.x - highway.staff_rect().position.y
		return
	var extents := content_extents(1.0)
	_space = clampf(minf((size.y * 0.5 - 16.0) / extents.x, (size.y * 0.5 - 16.0) / extents.y), 6.0, 20.0)
	_top = size.y * 0.5 - 2.0 * _space


func content_extents(line_space: float) -> Vector2:
	var base := 25 if _notation.clef == "bass" else 37
	var above := maxf(0, float(_maximum_step - (base + 8)) * 0.5)
	var below := maxf(0, float(base - _minimum_step) * 0.5)
	return Vector2(above + 5.8, below + 3.5) * line_space


func line_spacing() -> float:
	_layout_staff()
	return _space


func spacing_columns() -> Array[Dictionary]:
	# Normalized ink widths are independent of the live horizontal mapping.
	# Reserve full spacing for played headings. Rests, attached graces and
	# continuations keep their positions without setting the whole chart scale.
	var unit := 20.0
	var columns := {}
	var base := 25 if _notation.clef == "bass" else 37
	for event: Dictionary in _events:
		var denominator := int(event.get("denominator", 4))
		var dots := int(event.get("dots", 0))
		var grace := int(event.get("grace_type", 0)) > 0 or int(event.get("grace_before", 0)) > 0
		if grace: continue
		var notes: Array = event.get("notes", []).filter(func(info: Dictionary) -> bool:
			return not info.get("tie_in", false) and not info.get("score_assist", false) \
				and not (info.get("techniques", []).has("legato_slide") and not info.get("attack_required", true)))
		if notes.is_empty(): continue
		var head := 0xE0A2 if denominator == 1 else (0xE0A3 if denominator == 2 else 0xE0A4)
		var head_width := MUSIC.get_char_size(head, roundi(unit * 4.0)).x / unit
		var ordered := notes.duplicate()
		ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.step) < float(b.step))
		var up := (float(ordered.front().step) + float(ordered.back().step)) * 0.5 < base + 4
		var previous_step := INF
		var previous_beat := INF
		var shifted := false
		var event_beat := INF
		var finger_heads: Array[Dictionary] = []
		for info: Dictionary in ordered:
			event_beat = minf(event_beat, _head_beat(info, event))
		for info: Dictionary in ordered:
			var y := (4.0 - (float(info.step) - base) * 0.5) * unit
			var beat := _head_beat(info, event)
			shifted = absf(previous_step - float(info.step)) == 1.0 and is_equal_approx(previous_beat, beat) and not shifted
			var offset := head_width * (0.82 if up else -0.82) if shifted else 0.0
			finger_heads.append({"info": info, "point": Vector2(offset * unit, y), "scale": 1.0, "width": head_width * unit})
			previous_step = float(info.step)
			previous_beat = beat
			var left := minf(0.0, offset)
			var right := offset + head_width
			if float(info.step) < base or float(info.step) > base + 8:
				left = minf(left, offset - 0.23)
				right = maxf(right, offset + head_width + 0.23)
			if bool(info.get("show_accidental", false)):
				left = minf(left, offset - (1.7 if info.get("accidental_parentheses", false) else 1.0))
			if dots > 0: right = maxf(right, offset + head_width + (dots - 1) * 0.32 + 0.10)
			if info.get("techniques", []).has("harmonic"):
				# A high-ledger harmonic may sit beside the head to keep the
				# fixed staff and its marker inside the same clipping region.
				var marker_width := MUSIC.get_char_size(0xE614, roundi(unit * 2.8)).x / unit
				right = maxf(right, offset + head_width + 0.25 + marker_width)
			var flags := maxi(0, roundi(log(float(denominator)) / log(2.0)) - 2)
			if flags > 0:
				var flag := 0xE240 + (flags - 1) * 2 + int(not up)
				var flag_width := MUSIC.get_char_size(flag, roundi(unit * 4.0)).x / unit
				right = maxf(right, (1.05 if up else 0.0625) + flag_width)
			# Brushed strings retain their original drawing times, but belong to
			# one attack column rather than six separately expanded attacks.
			_merge_spacing_column(columns, event_beat, -left, right)
		for finger: Dictionary in _layout_fingerings(finger_heads, unit):
			var ink: Rect2 = finger.ink
			_merge_spacing_column(columns, event_beat, maxf(0, -ink.position.x / unit), maxf(0, ink.end.x / unit))
		# Near the hit line a digit moves to the right of its head instead of
		# being cut by the pane. Reserve that possible ink on the same column.
		var right_heads := finger_heads.duplicate(true)
		for head_info: Dictionary in right_heads: head_info.point.y += _top * unit / _space
		for finger: Dictionary in _layout_fingerings(right_heads, unit, size.y * unit / _space, INF, true):
			_merge_spacing_column(columns, event_beat, 0, maxf(0, float(finger.ink.end.x) / unit))
	for mark: Dictionary in _notation.marks:
		if mark.get("kind", "") != "chord" or not columns.has(roundi(float(mark.beat) * 1000000.0)): continue
		var font_size := roundi(clampf(unit * 0.74, 10, 17) * 1.5)
		var width := _chord_font.get_string_size(str(mark.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x / unit
		_merge_spacing_column(columns, float(mark.beat), 0.0, width + 1.0 / unit)
	var result: Array[Dictionary] = []
	for column: Dictionary in columns.values(): result.append(column)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))
	return result


func _merge_spacing_column(columns: Dictionary, beat: float, left: float, right: float) -> void:
	var key := roundi(beat * 1000000.0)
	if not columns.has(key): columns[key] = {"beat": beat, "left_spaces": left, "right_spaces": right}
	else:
		columns[key].left_spaces = maxf(float(columns[key].left_spaces), left)
		columns[key].right_spaces = maxf(float(columns[key].right_spaces), right)


func _finger_size() -> int:
	return roundi(clampf(_space * 0.9, 10, 18))


func _fingering_glyph(label: String) -> Rect2:
	var font := get_theme_default_font()
	if font != _finger_font:
		_finger_font = font
		_finger_glyphs.clear()
	var font_size := _finger_size()
	var key := "%s/%d" % [label, font_size]
	if _finger_glyphs.has(key): return _finger_glyphs[key]
	var server := TextServerManager.get_primary_interface()
	var code := label.unicode_at(0)
	for font_rid: RID in font.get_rids():
		if not server.font_has_char(font_rid, code): continue
		var glyph := server.font_get_glyph_index(font_rid, font_size, code, 0)
		var cache_size := Vector2i(font_size, 0)
		server.font_render_glyph(font_rid, cache_size, glyph)
		var ink := Rect2(server.font_get_glyph_offset(font_rid, cache_size, glyph),
			server.font_get_glyph_size(font_rid, cache_size, glyph)).grow(1.0)
		_finger_glyphs[key] = ink
		return ink
	return Rect2()


# The same left-of-accidentals, upper-left placement owns spacing and drawing.
# Normalized spacing uses the real current font metrics rather than a guessed width.
func _layout_fingerings(heads: Array, unit: float, clip_height := 0.0, clip_right := INF, prefer_right := false, clip_left := 2.0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if heads.is_empty(): return result
	var scale := unit / _space
	var right := INF
	var after := -INF
	for head: Dictionary in heads:
		var point: Vector2 = head.point
		right = minf(right, point.x - unit * 0.625)
		var width := float(head.get("width", MUSIC.get_char_size(0xE0A4, maxi(16, roundi(_space * 4.0 * float(head.scale)))).x * scale))
		after = maxf(after, point.x + width)
		if bool(head.info.get("show_accidental", false)):
			right = minf(right, point.x - unit * (float(head.scale) * (1.7 if head.info.get("accidental_parentheses", false) else 1.0) + 0.375))
	for head: Dictionary in heads:
		var label := str(head.info.get("left_hand_finger", ""))
		if label.is_empty(): continue
		var point: Vector2 = head.point
		var glyph := _fingering_glyph(label)
		glyph = Rect2(glyph.position * scale, glyph.size * scale)
		var baseline := Vector2(right - glyph.end.x, point.y - unit * 0.625 - glyph.end.y)
		var rect := Rect2(baseline + glyph.position, glyph.size)
		var right_side := prefer_right or (clip_height > 0 and rect.position.x < clip_left)
		if right_side:
			baseline.x = after + unit * 0.625 - glyph.position.x
			rect.position.x = baseline.x + glyph.position.x
		if clip_height > 0:
			var y := clampf(rect.position.y, 2.0, maxf(2.0, clip_height - rect.size.y - 2.0))
			baseline.y += y - rect.position.y
			rect.position.y = y
		for other: Dictionary in result:
			var occupied: Rect2 = other.ink
			if rect.grow(unit * 0.18).intersects(occupied):
				var shift := occupied.end.x + unit * 0.375 - rect.position.x if right_side else occupied.position.x - unit * 0.375 - rect.end.x
				if clip_height > 0 and not right_side and rect.position.x + shift < clip_left:
					right_side = true
					var edge := after + unit * 0.625
					for placed: Dictionary in result: edge = maxf(edge, float(placed.ink.end.x) + unit * 0.375)
					shift = edge - rect.position.x
				baseline.x += shift
				rect.position.x += shift
		if rect.end.x > clip_right:
			# The fixed clef area is never a destination for scrolling digits.
			var bottom := 2.0
			for placed: Dictionary in result: bottom = maxf(bottom, float(placed.ink.end.y))
			baseline += Vector2(clip_right - rect.end.x, maxf(0, bottom + unit * 0.375 - rect.position.y))
			rect.position = baseline + glyph.position
		result.append({"label": label, "baseline": baseline, "ink": rect, "info": head.info})
	return result


func _draw_fingerings(heads: Array) -> void:
	var font := get_theme_default_font()
	# Keep the digit ahead of the bright hit line until its note has passed.
	for entry: Dictionary in _layout_fingerings(heads, _space, size.y, _score_right - 2.0, false, _hit + 3.0):
		var rect: Rect2 = entry.ink
		_fingering_ink.append(rect)
		_canvas.draw_string_outline(font, entry.baseline, entry.label, HORIZONTAL_ALIGNMENT_LEFT, -1, _finger_size(), 1, Color(0, 0, 0, 0.85))
		_canvas.draw_string(font, entry.baseline, entry.label, HORIZONTAL_ALIGNMENT_LEFT, -1, _finger_size(), INK)


func _step_y(step: float) -> float:
	var bottom := 25 if _notation.clef == "bass" else 37
	return _top + (4.0 - (step - bottom) * 0.5) * _space


func _local_x(value: float) -> float:
	return (_staff_from_global * (_highway_to_global * Vector2(value, 0))).x


func _beat_x(beat: float) -> float:
	if highway == null: return _hit + (beat + 0.5) * (_timeline_right - _hit) / 8.0
	var controller: GuitarFeelLab = highway.controller
	if not _drawing_scroll:
		var x: float = highway._time_x(controller.time_at_beat(beat), _now, highway._hit_x(), highway.score_end_x())
		return (get_global_transform().affine_inverse() * (highway.get_global_transform() * Vector2(x, 0))).x
	if _beat_positions.has(beat): return _beat_positions[beat]
	var x := _local_x(highway._time_x(controller.time_at_beat(beat), _now, _highway_hit, _highway_end))
	_beat_positions[beat] = x
	return x


func _beat_at_x(x: float, controller: GuitarFeelLab) -> float:
	var fraction := (x - _hit) / maxf(1.0, _timeline_right - _hit)
	if controller == null: return fraction * 8.0 - 0.5
	return controller.beat_at_time(_now + roundi(fraction * highway._view_horizon_seconds(_now) * 1000000.0))


static func _first_at_or_after(entries: Array[Dictionary], beat: float, after_equal := false) -> int:
	var low := 0
	var high := entries.size()
	while low < high:
		@warning_ignore("integer_division")
		var middle := (low + high) / 2
		var at := float(entries[middle].beat)
		if at < beat or (after_equal and at == beat): low = middle + 1
		else: high = middle
	return low


func _note_key(note: Dictionary) -> String:
	return "%s/%s/%s/%.7f" % [note.get("staff_id", note.get("staff", 0)), note.get("source_voice_index", note.get("voice", 0)), note.get("string", -1), float(note.get("beat", 0.0))]


func _source_key(note: Dictionary) -> String:
	return "%s/%.7f" % [note.get("source_note_id", -1), float(note.get("beat", 0.0))]


static func _head_beat(info: Dictionary, event: Dictionary) -> float:
	# Written tied continuations have their own staff head, but still point
	# to the original sustained gameplay target. Brush/grace keep real timing.
	if bool(info.get("tie_in", false)) and float(info.beat) < float(event.beat): return float(info.get("written_beat", event.beat))
	return float(info.get("beat", event.beat))


func _anchor_key(info: Dictionary) -> String:
	return _note_key(info) + "@%.7f" % float(info.get("written_beat", info.get("beat", 0)))


func _target(note: Dictionary) -> Dictionary:
	if note.has("source_note_id") and _source_targets.has(_source_key(note)): return _source_targets[_source_key(note)]
	return _targets.get(_note_key(note), {})


func _glyph(code: int, point: Vector2, tint := INK, scale := 1.0) -> void:
	_canvas.draw_char(MUSIC, point, String.chr(code), maxi(16, roundi(_space * 4.0 * scale)), tint)


func _draw_header(controller: GuitarFeelLab) -> float:
	var beat := controller.beat_at_time(_now) if controller != null else 0.0
	var bars := _notation.bars
	var index := _first_at_or_after(bars, beat, true) - 1
	var current: Dictionary = bars[maxi(0, index)] if not bars.is_empty() else {}
	var bass := _notation.clef == "bass"
	var fifths := int(current.get("key_fifths", 0))
	for change: Dictionary in current.get("key_changes", []):
		if float(change.beat) > beat: break
		fifths = int(change.get("key_fifths", 0))
	var glyph_scale := minf(1.0, 18.0 / _space)
	var symbol_size := roundi(_space * 4.0 * glyph_scale)
	var meter_width := _space * 2.2 * glyph_scale
	var key_width := absi(fifths) * _space * 0.65 * glyph_scale
	var clef_x := meter_width + key_width + 14.0
	var header_width := clef_x + MUSIC.get_string_size(String.chr(0xE062 if bass else 0xE050), HORIZONTAL_ALIGNMENT_LEFT, -1, symbol_size).x + 6.0
	var origin := Vector2(size.x - header_width - 4.0, _top)
	_canvas.draw_set_transform(origin, 0.0, Vector2.ONE)
	var x := meter_width + 6.0
	for i in absi(fifths):
		var half_step := int(SHARP_LINES[i] if fifths > 0 else FLAT_LINES[i]) + (2 if bass else 0)
		_glyph(0xE262 if fifths > 0 else 0xE260, Vector2(x, half_step * _space * 0.5), INK, glyph_scale)
		x += _space * 0.65 * glyph_scale
	_glyph(0xE062 if bass else 0xE050, Vector2(clef_x, (1 if bass else 3) * _space), INK, glyph_scale)
	if current.get("time_symbol", "") in ["common", "cut"]:
		_glyph(0xE08A if current.time_symbol == "common" else 0xE08B, Vector2(0, 2 * _space), INK, 0.8 * glyph_scale)
	else:
		_meter(int(current.get("numerator", 4)), 0, _space, glyph_scale)
		_meter(int(current.get("denominator", 4)), 0, 3 * _space, glyph_scale)
	_canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	return origin.x


func _meter(value: int, x: float, y: float, scale := 1.0) -> void:
	for digit in str(value):
		_glyph(0xE080 + int(digit), Vector2(x, y), INK, 0.82 * scale)
		x += _space * 0.88 * scale


func _draw_bars(controller: GuitarFeelLab) -> void:
	var bars := _notation.bars
	var practice_start := controller.practice_start_beat - 0.0001 if controller != null else -INF
	var song_end := controller._loop_beats if controller != null else INF
	var practice_first := _first_at_or_after(bars, practice_start)
	# Include the preceding measure for key changes within it. A change may
	# also start past the right edge while its cancellation signs still fit.
	var first := maxi(practice_first, _first_at_or_after(bars, _left_beat - 0.0001) - 1)
	var signature_margin := MAX_SIGNATURE_GLYPHS * _space * 0.46 + 5.0
	var last_beat := minf(song_end, _beat_at_x(_score_right + signature_margin, controller) + 0.0001)
	for i in range(first, bars.size()):
		var bar := bars[i]
		var beat := float(bar.beat)
		if beat > last_beat: break
		var previous: Dictionary = bars[i - 1] if i > practice_first else {}
		var key := int(bar.get("key_fifths", 0))
		if not previous.is_empty(): _draw_key_change(_ending_keys[i - 1], key, beat)
		for change: Dictionary in bar.get("key_changes", []):
			var next_key := int(change.get("key_fifths", 0))
			_draw_key_change(key, next_key, float(change.beat))
			key = next_key
		var x := _beat_x(beat)
		if x < _hit or x > _score_right: continue
		var from := Vector2(x, _top)
		var to := Vector2(x, _top + 4 * _space)
		_canvas.draw_line(from, to, Color("8bbde2", 0.10), 7.0, true)
		_canvas.draw_line(from, to, Color("bcd2e5", 0.52), 1.7, true)
		if not previous.is_empty() and (bar.get("numerator", 4) != previous.get("numerator", 4) or bar.get("denominator", 4) != previous.get("denominator", 4)):
			_meter(int(bar.get("numerator", 4)), x + 5, _top + _space)
			_meter(int(bar.get("denominator", 4)), x + 5, _top + 3 * _space)
		if bar.get("repeat_start", false):
			_canvas.draw_line(Vector2(x + 4, _top), Vector2(x + 4, _top + 4 * _space), Color(INK, 0.65), 2.0, true)
			for y in [1.5, 2.5]: _canvas.draw_circle(Vector2(x + 10, _top + y * _space), _space * 0.11, INK, true, -1, true)
		if int(bar.get("repeat_count", 0)) > 0:
			var right := _beat_x(beat + float(bar.length_beats))
			if right >= _hit and right <= _score_right:
				_canvas.draw_line(Vector2(right, _top), Vector2(right, _top + 4 * _space), INK, 2.0, true)
				for y in [1.5, 2.5]: _canvas.draw_circle(Vector2(right - 6, _top + y * _space), _space * 0.11, INK, true, -1, true)


func _draw_key_change(previous: int, current: int, beat: float) -> void:
	if previous == current: return
	var marks: Array = _notation._paper._signature(previous, current)
	var x := _beat_x(beat) - marks.size() * _space * 0.46 - 5
	if x + marks.size() * _space * 0.46 < _hit or x > _score_right: return
	for mark: Vector2i in marks:
		if x >= _hit and x <= _score_right:
			_glyph(0xE261 + mark.y, Vector2(x, _top + (mark.x + (2 if _notation.clef == "bass" else 0)) * _space * 0.5))
		x += _space * 0.46


func _draw_event(event: Dictionary, x: float) -> void:
	var denominator := int(event.get("denominator", 4))
	var dots := int(event.get("dots", 0))
	var grace := int(event.get("grace_type", 0)) > 0 or int(event.get("grace_before", 0)) > 0
	var note_scale := 0.68 if grace else 1.0
	var notes: Array = event.get("notes", [])
	if notes.is_empty():
		if x >= _hit and x <= _score_right:
			_glyph(_rest_glyph(denominator), Vector2(x, _top + 2 * _space), Color(INK, 0.78))
			for dot in dots: _canvas.draw_circle(Vector2(x + _space * (1.3 + dot * 0.32), _top + 1.5 * _space), _space * 0.1, INK, true, -1, true)
		return
	var highest := INF
	var event_beat := float(event.beat)
	var printed_bracket := false
	var checked_bracket := false
	var lowest := -INF
	var captions: Array[String] = []
	var tint := INK
	var head_code := 0xE0A2 if denominator == 1 else (0xE0A3 if denominator == 2 else 0xE0A4)
	var head_width := MUSIC.get_char_size(head_code, maxi(16, roundi(_space * 4.0 * note_scale))).x
	var ordered: Array = event.ordered_staff_heads
	var up := _step_y((float(ordered.front().step) + float(ordered.back().step)) * 0.5) > _top + 2 * _space
	var previous_step := INF
	var previous_x := INF
	var shifted := false
	var finger_heads: Array[Dictionary] = []
	for info: Dictionary in ordered:
		var note := _target(info)
		var carry_head: bool = not note.is_empty() and note.get("carry_in", false)
		if highway != null and highway.controller != null:
			carry_head = carry_head or is_equal_approx(float(event.beat), highway.controller.practice_start_beat)
		# A written tie is one sustained played note. Keep a head only at its
		# attack, or at a practice range's carried-in beginning.
		var point := Vector2(_beat_x(_head_beat(info, event)), _step_y(float(info.step)))
		if point.x < _hit or point.x > _score_right: continue
		if bool(info.get("tie_in", false)) and not carry_head:
			finger_heads.append({"info": info, "point": point, "scale": note_scale, "width": head_width})
			continue
		var timeline_x := point.x
		shifted = absf(previous_step - float(info.step)) == 1.0 and absf(previous_x - timeline_x) < head_width * 0.8 and not shifted
		if shifted: point.x += head_width * (0.82 if up else -0.82)
		if point.x > _score_right: continue
		finger_heads.append({"info": info, "point": point, "scale": note_scale, "width": head_width})
		previous_step = float(info.step)
		previous_x = timeline_x
		var string_index := int(info.get("string", note.get("string", 0)))
		tint = _note_tint(string_index)
		var marks: Array = note.get("techniques", info.get("techniques", []))
		if not checked_bracket and marks.has("let_ring"):
			printed_bracket = _notation.spans.any(func(span: Dictionary) -> bool:
				return span.kind == "bracket" and float(span.beat) <= event_beat and event_beat < float(span.end_beat))
			checked_bracket = true
		var gesture := ""
		var flex := 0.0
		if not note.is_empty() and highway != null:
			gesture = str(highway._legato_destinations.get(int(note.get("score_index", -1)), ""))
			if gesture == "pull_off": flex = highway._pull_flex(note)
		if not note.is_empty() and gesture == "hammer_on" and highway._shattered(note): continue
		var dead := not bool(info.get("pitch_required", note.get("pitch_required", true)))
		_draw_ledger(point, head_width)
		_head(point, tint, denominator, flex, gesture == "hammer_on", int(note.get("slide_in_type", info.get("slide_in_type", 0))) > 0,
			int(note.get("slide_out_type", info.get("slide_out_type", 0))) in [3, 4, 5, 6], dead, note_scale)
		if bool(info.get("show_accidental", false)) and not dead:
			var accidental: int = [0xE264, 0xE260, 0xE261, 0xE262, 0xE263][clampi(int(info.get("alter", 0)) + 2, 0, 4)]
			var sign_x := point.x - _space * note_scale
			if info.get("accidental_parentheses", false):
				_glyph(0xE26A, Vector2(sign_x - _space * note_scale * 0.65, point.y), tint, 0.9 * note_scale)
				_glyph(0xE26B, Vector2(sign_x + _space * note_scale * 0.58, point.y), tint, 0.9 * note_scale)
			_glyph(accidental, Vector2(sign_x, point.y), tint, 0.9 * note_scale)
		for dot in dots: _canvas.draw_circle(point + Vector2(head_width + dot * _space * 0.32, -_space * 0.3), _space * 0.10, tint, true, -1, true)
		highest = minf(highest, point.y)
		lowest = maxf(lowest, point.y)
		var anchor := {"point": point, "timeline_x": timeline_x, "info": info, "target": note,
			"ink_top": point.y - _space * 0.5, "ink_bottom": point.y + _space * 0.5}
		_anchors[_anchor_key(info)] = anchor
		if info.has("source_note_id"):
			var source := int(info.source_note_id)
			if not _source_anchors.has(source): _source_anchors[source] = []
			_source_anchors[source].append(anchor)
		if marks.has("harmonic"): _glyph(0xE614, _harmonic_mark_point(point, head_width), tint, 0.7)
		if marks.has("vibrato"): _glyph(0xEAB0, point + Vector2(-_space * 0.4, -_space * 1.3), tint, 0.8)
		for pair: Array in TECHNIQUE_CAPTIONS:
			if pair[0] == "let_ring" and printed_bracket: continue
			if marks.has(pair[0]) and not captions.has(pair[1]): captions.append(pair[1])
	_draw_fingerings(finger_heads)
	if highest == INF: return
	if denominator <= 1:
		_caption("  ".join(captions), Vector2(x - 4, highest - _space * 0.9), tint)
		return
	# Use the same Bravura stem anchors and proportions as ScorePaper.
	var stem_x := x + (1.05 if up else 0.0625) * _space * note_scale
	var stem_end := highest - 3.0 * _space * note_scale if up else lowest + 3.0 * _space * note_scale
	_canvas.draw_line(Vector2(stem_x, lowest if up else highest), Vector2(stem_x, stem_end), tint, maxf(1.8, _space * 0.10), true)
	for info: Dictionary in ordered:
		var anchor: Dictionary = _anchors.get(_anchor_key(info), {})
		if not anchor.is_empty():
			anchor["ink_top"] = minf(float(anchor.ink_top), stem_end if up else highest)
			anchor["ink_bottom"] = maxf(float(anchor.ink_bottom), lowest if up else stem_end)
	if grace and bool(event.get("grace_slash", true)):
		_canvas.draw_line(Vector2(stem_x - _space * 0.25, stem_end + _space), Vector2(stem_x + _space * 0.55, stem_end + _space * 0.3), tint, 1.1, true)
	var flags := maxi(0, roundi(log(float(denominator)) / log(2.0)) - 2)
	if flags > 0: _glyph(0xE240 + (flags - 1) * 2 + int(not up), Vector2(stem_x, stem_end), tint, note_scale)
	var tuplet := int(event.get("tuplet", event.get("tuplet_numerator", 0)))
	if tuplet > 1: _caption(str(tuplet), Vector2(x, minf(stem_end, highest) - _space * 0.7), INK)
	var caption_y := minf(stem_end, highest) - _space * (1.9 if tuplet > 1 else 0.9)
	_caption("  ".join(captions), Vector2(x - 4, caption_y), tint)


func _rest_glyph(denominator: int) -> int:
	match denominator:
		1: return 0xE4E3
		2: return 0xE4E4
		4: return 0xE4E5
		8: return 0xE4E6
		16: return 0xE4E7
		32: return 0xE4E8
		64: return 0xE4E9
		_: return 0xE4EA


func _harmonic_mark_point(point: Vector2, head_width: float) -> Vector2:
	var marker_position := point + Vector2(_space * 0.16, -_space)
	var glyph := _head_glyph(0xE614, maxi(16, roundi(_space * 2.8)))
	if marker_position.y + float(glyph.offset.y) < 2.0:
		marker_position = Vector2(point.x + head_width + _space * 0.25, 2.0 - float(glyph.offset.y))
	return marker_position


func _draw_ledger(point: Vector2, head_width: float) -> void:
	for i in range(1, 1 + floori(maxf(_top - point.y, point.y - _top - 4 * _space) / _space)):
		var y := _top - i * _space if point.y < _top else _top + (4 + i) * _space
		_canvas.draw_line(Vector2(point.x - _space * 0.23, y), Vector2(point.x + head_width + _space * 0.23, y), Color(INK, 0.7), 1.8, true)


func _head_glyph(code: int, font_size: int) -> Dictionary:
	var key := Vector2i(code, font_size)
	if _head_glyphs.has(key): return _head_glyphs[key]
	# Only animated/faded heads need a texture. Copy the actual font's alpha
	# at Retina resolution once per glyph size; never reconstruct its shape.
	var server := TextServerManager.get_primary_interface()
	var font: RID = MUSIC.get_rids()[0]
	var raster_size := font_size * 2
	var cache_size := Vector2i(raster_size, 0)
	var glyph := server.font_get_glyph_index(font, raster_size, code, 0)
	server.font_render_glyph(font, cache_size, glyph)
	var atlas_index := server.font_get_glyph_texture_idx(font, cache_size, glyph)
	var region := server.font_get_glyph_uv_rect(font, cache_size, glyph)
	var atlas := server.font_get_texture_image(font, cache_size, atlas_index)
	var result := {"texture": ImageTexture.create_from_image(atlas.get_region(Rect2i(region))),
		"offset": server.font_get_glyph_offset(font, cache_size, glyph) * 0.5,
		"size": region.size * 0.5}
	_head_glyphs[key] = result
	return result


func _head(point: Vector2, tint: Color, denominator: int, flex := 0.0, cracked := false, fade_in := false, fade_out := false, dead := false, note_scale := 1.0) -> void:
	var code := 0xE0A2 if denominator == 1 else (0xE0A3 if denominator == 2 else 0xE0A4)
	var font_size := maxi(16, roundi(_space * 4.0 * note_scale))
	var width := MUSIC.get_char_size(code, font_size).x
	var center := point + Vector2(width * 0.5, flex * _space * 0.13)
	if dead:
		var extent := Vector2(width * 0.5, _space * 0.43 * note_scale)
		for direction in [-1, 1]: _canvas.draw_line(center + Vector2(-extent.x, -extent.y * direction), center + Vector2(extent.x, extent.y * direction), Color("ed7d89"), 2.1, true)
		return
	if is_zero_approx(flex) and not fade_in and not fade_out:
		_glyph(code, point, tint, note_scale)
	else:
		var glyph := _head_glyph(code, font_size)
		var texture: Texture2D = glyph.texture
		var rect := Rect2(point + Vector2(glyph.offset), Vector2(glyph.size))
		var deformation := Vector2(1.0 + flex * 0.14, 1.0 - flex * 0.12)
		for strip in 8:
			var u0 := strip / 8.0
			var u1 := (strip + 1) / 8.0
			var uv := PackedVector2Array([Vector2(u0, 0), Vector2(u1, 0), Vector2(u1, 1), Vector2(u0, 1)])
			var points := PackedVector2Array()
			var colors := PackedColorArray()
			for vertex in uv:
				points.append(center + (rect.position + vertex * rect.size - point - Vector2(width * 0.5, 0)) * deformation)
				var alpha := 1.0
				if fade_in: alpha *= smoothstep(0.0, 0.58, vertex.x)
				if fade_out: alpha *= 1.0 - smoothstep(0.42, 1.0, vertex.x)
				colors.append(Color(tint, alpha))
			_canvas.draw_polygon(points, colors, uv, texture)
	if cracked:
		for branch in 5:
			var start := center + Vector2(-0.40 + branch * 0.18, -0.15 + (branch % 2) * 0.28) * _space
			var end := start + Vector2(0.18, -0.22 if branch % 2 == 0 else 0.22) * _space
			_canvas.draw_line(start, end, Color("26343f", 0.85), 1.1, true)
			_canvas.draw_line(start + Vector2(_space * 0.06, 0), end + Vector2(_space * 0.05, 0), Color(INK, 0.6), 0.6, true)


func _note_tint(string_index: int) -> Color:
	if highway != null and not highway.staff_string_colors_enabled: return INK
	return COLORS[clampi(string_index, 0, COLORS.size() - 1)]


func _draw_connections() -> void:
	for event in _visible_events:
		for info: Dictionary in event.get("notes", []):
			var anchor: Dictionary = _anchors.get(_anchor_key(info), {})
			if anchor.is_empty(): continue
			var note := _target(info)
			var tint := _note_tint(int(info.get("string", 0)))
			var destination: Variant = note.get("hammer_destination_id", info.get("hammer_destination_id"))
			var target := _connection_destination(info, int(destination)) if destination != null else {}
			if not target.is_empty():
				_arc(anchor.point - Vector2(0, _space * 0.7), target.point - Vector2(0, _space * 0.7), -_space * 0.8, Color(tint, 0.75))
			var slide_id: Variant = note.get("slide_target_id", info.get("slide_target_id"))
			var slide_type := int(note.get("slide_out_type", info.get("slide_out_type", 0)))
			var slide_target := _connection_destination(info, int(slide_id)) if slide_id != null and slide_type in [1, 2] else {}
			if not slide_target.is_empty():
				var first: Vector2 = anchor.point + Vector2(_space * 1.2, 0)
				var last: Vector2 = slide_target.point - Vector2(_space * 0.2, 0)
				if last.x > first.x:
					_canvas.draw_line(first, last, Color(tint, 0.78), maxf(1.0, _space * 0.07), true)
			if not note.is_empty() and not note.get("bend_points", []).is_empty(): _draw_bend_preview(note, info, anchor.point, tint)


func _draw_bend_preview(note: Dictionary, info: Dictionary, start: Vector2, tint: Color) -> void:
	var curve: Array = note.get("pitch_curve", [])
	if curve.is_empty(): return
	# Playback curves contain many interpolation samples. A written bend needs
	# one arrow per rise/release, rather than an arrow at every sample.
	var turns: Array[Dictionary] = [{"beat": 0.0, "midi": float(note.midi)}]
	var direction := 0
	for point: Dictionary in curve:
		var change := signi(roundi((float(point.midi) - float(turns[-1].midi)) * 10000.0))
		if change == direction: turns[-1] = point
		else:
			turns.append(point)
			direction = change
	var maximum := float(note.midi)
	for point: Dictionary in curve:
		if absf(float(point.midi) - float(note.midi)) > absf(maximum - float(note.midi)): maximum = float(point.midi)
	var previous := start + Vector2(_space * 1.1, -_space * 0.2)
	var previous_midi := float(note.midi)
	var labelled := false
	for point: Dictionary in turns:
		var midi := float(point.midi)
		var endpoint := Vector2(maxf(previous.x, _beat_x(float(note.beat) + float(point.beat))), _step_y(_performed_step(info, midi, maximum)) - _space * 0.2)
		if not is_equal_approx(midi, previous_midi):
			if endpoint.x - previous.x > 3:
				_arc(previous, endpoint, -_space * 0.3 * signf(midi - previous_midi), Color(tint, 0.65))
			else:
				_canvas.draw_line(previous, endpoint, Color(tint, 0.65), 1.0, true)
			_arrow(endpoint, Vector2(0.35, -signf(midi - previous_midi)), tint)
			if not labelled and is_equal_approx(midi, maximum):
				var amount := maximum - float(note.midi)
				# The arrow belongs to this note; the label includes its tied bend.
				if highway != null:
					var route: Dictionary = highway._bend_route_for(note)
					if route.get("members", []).size() > 1:
						amount = float(route.min_semitones if amount < 0.0 else route.max_semitones)
				_caption(_notation._paper._techniques._bend_amount(amount), endpoint + Vector2(4, -4), tint)
				labelled = true
		previous = endpoint
		previous_midi = midi


func _arrow(point: Vector2, direction: Vector2, tint: Color) -> void:
	var axis := direction.normalized() * _space * 0.36
	var perpendicular := Vector2(-axis.y, axis.x) * 0.5
	for side in [-1, 1]: _canvas.draw_line(point, point - axis + perpendicular * side, Color(tint, 0.8), 1.2, true)


func _connection_destination(info: Dictionary, source_id: int) -> Dictionary:
	var selected: Dictionary = {}
	for anchor: Dictionary in _source_anchors.get(source_id, []):
		var candidate: Dictionary = anchor.info
		if float(candidate.beat) <= float(info.beat) or candidate.get("string", -1) != info.get("string", -1) or candidate.get("staff", 0) != info.get("staff", 0): continue
		if selected.is_empty() or float(candidate.beat) < float(selected.info.beat): selected = anchor
	return selected


func _performed_step(info: Dictionary, midi: float, destination := NAN) -> float:
	var key := int(info.get("key_fifths", 0))
	var base := float(info.midi)
	var slope := 7.0 / 12.0
	if is_finite(destination) and not is_equal_approx(destination, base):
		var span := _notation.pitch_step(destination, key) - _notation.pitch_step(base, key)
		# Bent pitch is continuous; G -> G# must still visibly rise even
		# though the printed accidental leaves both heads on the same line.
		slope = maxf(0.5, absf(span / (destination - base)))
	return float(info.step) + (midi - base) * slope


func _arc(start: Vector2, end: Vector2, rise: float, tint: Color) -> void:
	if end.x <= _hit or start.x >= size.x or end.distance_to(start) < 4: return
	var points := PackedVector2Array()
	for i in 25:
		var t := i / 24.0
		var point := start.lerp(end, t) + Vector2(0, sin(t * PI) * rise)
		if point.x >= _hit: points.append(point)
	if points.size() > 1: _canvas.draw_polyline(points, tint, maxf(1.0, _space * 0.07), true)


func _draw_markings() -> void:
	var lowest_ink := _top + 4 * _space
	for anchor: Dictionary in _anchors.values(): lowest_ink = maxf(lowest_ink, float(anchor.ink_bottom))
	var caption_bands := {}
	var marks := _notation.marks
	for i in range(_first_at_or_after(marks, _left_beat - 0.0001), marks.size()):
		var mark := marks[i]
		if float(mark.beat) > _right_beat + 0.0001: break
		var kind := str(mark.get("kind", ""))
		if kind == "tempo": continue
		var x := _beat_x(float(mark.beat))
		if x < _hit or x > _score_right: continue
		var below: bool = mark.get("placement", "below" if kind in ["dynamic", "lyric"] else "above") == "below"
		var y := _top + 6 * _space if below else _top - 1.5 * _space
		if below:
			y = maxf(y, lowest_ink + _space * (2.2 if kind == "dynamic" else 1.2))
		if kind == "chord":
			# One song-wide chord row stays above pitches/techniques even when
			# the chord change lands during a rest or a merged sustained note.
			y = _step_y(_maximum_step) - _space * 2.3
		y = clampf(y, 18, size.y - 8)
		var glyphs: String = _symbols._glyph_text(mark)
		if not glyphs.is_empty():
			var font_size := roundi(_space * 3)
			_canvas.draw_string_outline(MUSIC, Vector2(x, y), glyphs, HORIZONTAL_ALIGNMENT_LEFT, _score_right - x, font_size, 1, INK)
			_canvas.draw_string(MUSIC, Vector2(x, y), glyphs, HORIZONTAL_ALIGNMENT_LEFT, _score_right - x, font_size, INK)
		else:
			var text := str(mark.get("text", ""))
			if text.is_empty(): continue
			var align := str(mark.get("align", "left"))
			var font := get_theme_default_font()
			var font_size := roundi(clampf(_space * 0.74, 10, 17))
			var line_height := font.get_height(font_size) + 4.0
			var lines := text.split("\n")
			var width := 0.0
			for line: String in lines:
				width = maxf(width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
			x += float(mark.get("offset_x", 0.0)) * _space
			x += float(mark.get("measure_x", 0.0)) * _space
			if align == "center": x -= width / 2
			if align == "right": x -= width
			x = maxf(_hit, x)
			y -= float(mark.get("offset_y", 0.0)) * _space
			if not below: y -= (lines.size() - 1) * line_height
			if kind in ["text", "marker", "rehearsal", "jump", "circled_string"]:
				var key := Vector2i(roundi(float(mark.beat) * 1000000.0), int(below))
				var band: Array = caption_bands.get(key, [])
				var interval := Vector2(x, x + width)
				for existing: Dictionary in band:
					if interval.x >= existing.right or interval.y <= existing.left: continue
					if below: y = maxf(y, float(existing.bottom) + line_height)
					else: y = minf(y, float(existing.top) - lines.size() * line_height)
				band.append({"left": interval.x, "right": interval.y, "top": y, "bottom": y + (lines.size() - 1) * line_height})
				caption_bands[key] = band
			for line: String in lines:
				_caption(line, Vector2(x, y), INK, 1.5 if kind == "chord" else 1.0)
				y += line_height
	for span: Dictionary in _notation.spans:
		if float(span.beat) > _right_beat + 0.0001 or float(span.end_beat) < _left_beat - 0.0001: continue
		var left := maxf(_hit, _beat_x(float(span.beat)))
		var right := minf(_score_right, _beat_x(float(span.end_beat)))
		if right <= left: continue
		var kind := str(span.get("kind", ""))
		var below: bool = span.get("placement", "below" if kind in ["hairpin", "lyric_extend"] else "above") == "below"
		var y := clampf(_top + 5.8 * _space if below else _top - 2 * _space, 18, size.y - 8)
		if kind == "slur":
			var source_index := int(span.start.get("note_index", -1))
			var target_index := int(span.end.get("note_index", -1))
			if source_index >= 0 and target_index >= 0 and source_index < _notation._notes.size() and target_index < _notation._notes.size():
				var source: Dictionary = _notation._notes[source_index]
				var target: Dictionary = _notation._notes[target_index]
				var target_id: Variant = target.get("source_note_id")
				if bool(target.get("tie_continuation", false)): continue
				if target_id != null and (source.get("slide_target_id") == target_id or source.get("hammer_destination_id") == target_id): continue
			var first := _span_point(span.start, Vector2(left, y))
			var last := _span_point(span.end, Vector2(right, y))
			_arc(first + Vector2(0, -_space * 0.6), last + Vector2(0, -_space * 0.6), -_space * 0.9, Color(INK, 0.75))
		elif kind == "hairpin":
			var diminuendo: bool = span.get("direction", "crescendo") == "diminuendo"
			for direction in [-1.0, 1.0]:
				_canvas.draw_line(Vector2(left, y + (direction * _space * 0.32 if diminuendo else 0)), Vector2(right, y + (0 if diminuendo else direction * _space * 0.32)), Color(INK, 0.7), 1.0, true)
		elif kind == "ending":
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), Color(INK, 0.8), 1.0, true)
			_canvas.draw_line(Vector2(left, y), Vector2(left, y + _space * 0.65), Color(INK, 0.8), 1.0, true)
			_caption(str(span.get("text", "")), Vector2(left + 4, y - 3), INK)
		elif kind == "lyric_extend":
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), Color(INK, 0.65), 1.0, true)
		elif kind == "bracket":
			if below: y = maxf(y, lowest_ink + _space * 2.2)
			var tint := Color(INK, 0.8)
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), tint, 1.0, true)
			for edge in ["start", "end"]:
				var hook := str(span.get(edge + "_hook", "none"))
				var x := left if edge == "start" else right
				var original := _beat_x(float(span.beat if edge == "start" else span.end_beat))
				if hook in ["up", "down"] and is_equal_approx(x, original) and not span.get("continued_before" if edge == "start" else "continued_after", false):
					_canvas.draw_line(Vector2(x, y), Vector2(x, y + _space * (-0.5 if hook == "up" else 0.5)), tint, 1.0, true)


func _span_point(point: Dictionary, fallback: Vector2) -> Vector2:
	var nearest: Dictionary = {}
	var distance := INF
	for anchor: Dictionary in _anchors.values():
		if int(anchor.info.get("note_index", -1)) != int(point.get("note_index", -2)): continue
		var difference := absf(float(anchor.info.get("written_beat", anchor.info.beat)) - float(point.beat))
		if difference < distance:
			nearest = anchor
			distance = difference
	return nearest.point if not nearest.is_empty() else fallback


func _draw_performed_pitch() -> void:
	if highway == null: return
	var controller: GuitarFeelLab = highway.controller
	if controller == null or not controller.follow_active: return
	for state: Dictionary in highway._bend_states:
		if not state.get("has_pitch", false) or _now < int(state.origin_due_usec): continue
		var origin: Dictionary = state.get("origin", {})
		if origin.is_empty(): continue
		var info: Dictionary = _notation.note_info(origin)
		var actual := float(state.base_midi) + float(state.amount)
		var step := _performed_step(info, actual, float(state.base_midi) + float(state.route.get("max_semitones", 1.0)))
		_head(Vector2(_hit, _step_y(step)), _note_tint(int(state.string)), 4)
	for state: Dictionary in highway._slide_states:
		if not state.get("has_pitch", false) or _now < int(state.origin_due_usec): continue
		var route: Dictionary = state.route
		var origin: Dictionary = route.origin
		var target: Dictionary = route.target
		var info: Dictionary = _notation.note_info(origin)
		var progress := clampf(float(state.progress), 0.0, 1.0)
		var x := lerpf(maxf(_hit, _beat_x(float(origin.beat))), maxf(_hit, _beat_x(float(target.beat))), progress)
		var step := _performed_step(info, lerpf(float(origin.midi), float(target.midi), progress), float(target.midi))
		_head(Vector2(x, _step_y(step)), _note_tint(int(state.string)), 4)


func _draw_judgements() -> void:
	if highway == null: return
	for index: int in highway._feedback:
		var feedback: Dictionary = highway._feedback[index]
		var id := int(feedback.get("id", -1))
		if not _runtime_by_id.has(id):
			for target: Dictionary in highway.controller.target_notes:
				if int(target.id) == id:
					_runtime_by_id[id] = target
					break
		var info: Dictionary
		if _runtime_by_id.has(id): info = _notation.note_info(_runtime_by_id[id])
		else:
			# Extra-input feedback need not own a written note or duration.
			# Only its pitch is needed to position the transient judgement.
			info = {"step": _notation.pitch_step(float(feedback.get("midi", 64)))}
		var point := Vector2(_hit + 8, clampf(_step_y(float(info.step)) - _space * 2.5, 25, size.y - 20))
		var age := _wall - int(feedback.visible_wall)
		var tint := _note_tint(index)
		var gesture := str(feedback.get("gesture", ""))
		if gesture == "hammer_on": LegatoImpact.draw_shatter(_canvas, Vector2(_hit + _space * 0.5, _step_y(float(info.step))), Vector2(_space * 1.1, _space * 0.75), tint, age)
		elif gesture == "pull_off": _head(Vector2(_hit, _step_y(float(info.step))), tint, 4, LegatoImpact.hit_flex(age))
		var grade := str(feedback.get("grade", ""))
		var grade_tint: Color = highway._grade_color(grade, float(feedback.get("timing_ms", 0.0)))
		var font: Font = highway._judgment_font
		var text_size := roundi(clampf(_space * 1.0, 13, 23))
		var pop := 1.0 + 0.14 * exp(-float(maxi(0, age)) / 110000.0) * sin(float(maxi(0, age)) / 38000.0)
		_canvas.draw_string(font, point, grade, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(text_size * pop), grade_tint)


func _caption(text: String, point: Vector2, tint: Color, font_scale := 1.0) -> void:
	if text.is_empty() or point.x >= _score_right: return
	if _defer_captions:
		_caption_jobs.append({"text": text, "point": point, "tint": tint, "scale": font_scale})
		return
	var font: Font = _chord_font if font_scale > 1.0 else get_theme_default_font()
	var font_size := roundi(clampf(_space * 0.74, 10, 17) * font_scale)
	point.y = clampf(point.y, font.get_ascent(font_size) + 2.0, size.y - font.get_descent(font_size) - 4.0)
	var width := minf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x, _score_right - point.x)
	var ink := Rect2(point - Vector2(0, font.get_ascent(font_size)), Vector2(width, font.get_height(font_size))).grow(1.0)
	for finger: Rect2 in _fingering_ink:
		if not ink.intersects(finger): continue
		var y := finger.position.y - 3 - font.get_descent(font_size)
		if y < font.get_ascent(font_size) + 2:
			y = finger.end.y + 3 + font.get_ascent(font_size)
		ink.position.y += y - point.y
		point.y = y
	var color := Color(tint, 0.95)
	_canvas.draw_string_outline(font, point, text, HORIZONTAL_ALIGNMENT_LEFT, _score_right - point.x, font_size, 1, color)
	_canvas.draw_string(font, point, text, HORIZONTAL_ALIGNMENT_LEFT, _score_right - point.x, font_size, color)
