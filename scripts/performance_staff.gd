@tool
extends Control
## Display-only staff. The owning Highway supplies the one gameplay clock,
## target identities, performed pitch and transient judgement feedback.

const Written = preload("res://scripts/score_notation.gd")
const Notation = preload("res://scripts/performance_notation.gd")
const MUSIC := preload("res://assets/notation/Bravura.otf")
const LegatoImpact = preload("res://scripts/legato_impact_fx.gd")
const Markings = preload("res://scripts/score_markings.gd")
const Techniques = preload("res://scripts/score_techniques.gd")
const JudgmentText = preload("res://scripts/judgment_text.gd")
const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const INK := Color("e8e9e7")
const RULE := Color("a8bdce", 0.62)
const HIT := Color("bee3fa")
const DOT_GAP := 0.28
const DOT_SPACING := 0.32
const DOT_RADIUS := 0.10
const FRAME_TOP_INSET := 6.0
const FRAME_BELOW_TAB_INSET := 18.0
const FRAME_ROW_GAP := 6.0
const FRAME_COLUMN_GAP := 8.0
const FRAME_DOT_CONTRAST := Color("23272c")
const MAX_SIGNATURE_GLYPHS := 14
const METER_SCALE := 0.82
const TECHNIQUE_CAPTIONS := [["palm_mute", "P.M."], ["let_ring", "l.r."], ["tap", "T"], ["slap", "S"],
	["pop", "P"], ["trill", "tr."], ["tremolo", "trem."]]

var _ink_color := INK
var _line_color := RULE
var _contrast := FRAME_DOT_CONTRAST
var _bar_line := Color("bcd2e5", 0.52)
var _bar_glow := Color("8bbde2", 0.10)
var _end_line := INK
@export var editor_demo := true
var highway
var _notation := Notation.new()
var _symbols := Markings.new()
var _events: Array[Dictionary] = []
var _shared_beams: Array[Dictionary] = []
var _ending_keys := PackedInt32Array()
var _span_order := PackedInt32Array()
var _span_end_prefix := PackedFloat64Array()
var ledger_spaces := Vector2.ZERO
var opening_left_spaces := 0.0
var _maximum_step := 45
var _space := 18.0
var _top := 0.0
var _hit := 108.0
var _ink_left := 108.0
var _head_left := 108.0
var _score_right := 1000.0
var _timeline_right := 1000.0
var _left_beat := 0.0
var _right_beat := 0.0
var _curve_beat_bounds := Vector2.ZERO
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
var _linked_heads := {}
var _chord_frames: Array[Dictionary] = []
var _chord_frame_slots: Array[Dictionary] = []
var _chord_frame_layout_key: Array = []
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
@onready var _live_feedback: Control = $ScrollClip/LiveFeedback


func _ready() -> void:
	set_process(Engine.is_editor_hint())
	_live_feedback.draw.connect(_draw_live_feedback)
	_chord_font.font_names = PackedStringArray(["Times New Roman", "Liberation Serif", "Noto Serif"])
	_chord_font.font_weight = 700
	if editor_demo and highway == null and _events.is_empty(): _set_demo()


func set_track(track: Dictionary, prepared: Dictionary = {}) -> void:
	if prepared.is_empty(): prepared = prepare_track(track)
	_runtime_by_id.clear()
	_notation = prepared.notation
	_events = prepared.events
	_shared_beams = prepared.shared_beams
	_ending_keys = prepared.ending_keys
	_span_order = prepared.span_order
	_span_end_prefix = prepared.span_end_prefix
	_linked_heads = prepared.linked_heads
	_chord_frames = prepared.chord_frames
	_chord_frame_slots.clear()
	_chord_frame_layout_key.clear()
	_head_beat_offsets = prepared.head_offsets
	_maximum_step = prepared.maximum_step
	var base := 25 if _notation.clef == "bass" else 37
	ledger_spaces = Vector2(_maximum_step - (base + 8), base - int(prepared.minimum_step)) * 0.5
	queue_redraw()


static func prepare_track(track: Dictionary) -> Dictionary:
	var notation := Notation.new()
	notation.configure(track)
	var chord_frames := notation.marks.filter(func(mark: Dictionary) -> bool: return mark.has("frame"))
	var linked_heads := {}
	for tie: Dictionary in notation.ties:
		linked_heads[int(tie.start.note_index)] = []
		linked_heads[int(tie.end.note_index)] = []
	for span: Dictionary in notation.spans:
		if span.kind != "slur": continue
		for point: Dictionary in [span.start, span.end]:
			var index := int(point.get("note_index", -1))
			if index >= 0: linked_heads[index] = []
	var events: Array[Dictionary] = []
	var shared_beams: Array[Dictionary] = []
	var ending_keys := PackedInt32Array()
	var offsets := Vector2.ZERO
	var base := 25 if notation.clef == "bass" else 37
	var minimum := base
	var maximum := base + 8
	for bar: Dictionary in notation.bars:
		var written_beams := {}
		ending_keys.append(Written.key_at(bar, INF))
		var entries: Array = bar.get("events", [])
		var polyphonic := entries.any(func(e: Dictionary) -> bool:
			return e.get("voice", 0) != entries[0].get("voice", 0))
		for event: Dictionary in entries:
			events.append(event)
			if event.get("rest", false):
				event["rest_line"] = Written.rest_line(event, polyphonic, notation.clef == "bass", int(event.denominator))
				if event.has("rest_step"):
					minimum = mini(minimum, int(event.rest_step))
					maximum = maxi(maximum, int(event.rest_step))
			# A written rhythm slash can stand for several playable chord tones.
			# Keep the full event for playback and draw only the printed heads.
			var heads: Array[Dictionary] = []
			for note: Dictionary in event.get("notes", []):
				if note.get("written_notehead", "") != "none": heads.append(note)
			heads.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _staff_step(a, base) < _staff_step(b, base))
			event["ordered_staff_heads"] = heads
			if not heads.is_empty() and heads[0].has("written_rhythm_beam"):
				var group := int(heads[0].written_rhythm_beam)
				if not written_beams.has(group): written_beams[group] = []
				written_beams[group].append(event)
			for note: Dictionary in heads:
				var index := int(note.note_index)
				if linked_heads.has(index): linked_heads[index].append({"info": note, "event": event})
				var offset := _head_beat(note, event) - float(event.beat)
				offsets.x = minf(offsets.x, offset)
				offsets.y = maxf(offsets.y, offset)
				var step := _staff_step(note, base)
				minimum = mini(minimum, step)
				maximum = maxi(maximum, step)
		for group: Array in written_beams.values():
			if group.size() < 2: continue
			var first: Dictionary = group[0].ordered_staff_heads[0]
			var up := Markings.stem_points_up(str(first.get("written_stem", "")), _staff_step(first, base) < base + 4)
			var edges := PackedFloat32Array()
			for event: Dictionary in group:
				var heads: Array = event.ordered_staff_heads
				edges.append(-0.5 * _staff_step(heads.back() if up else heads.front(), base))
			var tips := Markings.beam_tips(edges, up, 1.0, first.has("written_stem"))
			for i in group.size():
				var event: Dictionary = group[i]
				event["beam_up"] = up
				event["beam_step"] = -2.0 * tips[i]
				if i > 0:
					event["rhythm_beam_previous"] = float(group[i - 1].beat)
					event["previous_beam_step"] = -2.0 * tips[i - 1]
				if i + 1 < group.size():
					event["rhythm_beam_next"] = float(group[i + 1].beat)
					event["next_beam_step"] = -2.0 * tips[i + 1]
		var groups := Markings.shared_beams(bar.get("events", []))
		for key: Vector3i in groups:
			var group: Array = groups[key]
			var up := key.z > 0
			var outer_step := -INF if up else INF
			for event: Dictionary in group:
				for note: Dictionary in event.ordered_staff_heads:
					var step := _staff_step(note, base)
					outer_step = maxf(outer_step, step) if up else minf(outer_step, step)
			if not is_finite(outer_step): continue
			var shared := {"first": float(group.front().beat), "last": float(group.back().beat),
				"up": up, "step": outer_step}
			for event: Dictionary in group: event["shared_beam"] = shared
			shared_beams.append(shared)
	events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.beat) < float(b.beat))
	var span_order := range(notation.spans.size())
	span_order.sort_custom(func(a: int, b: int) -> bool: return float(notation.spans[a].beat) < float(notation.spans[b].beat))
	var span_end_prefix := PackedFloat64Array()
	var brackets: Array[Dictionary] = []
	var latest_end := -INF
	for index in span_order:
		var span := notation.spans[index]
		latest_end = maxf(latest_end, float(span.end_beat))
		span_end_prefix.append(latest_end)
		if span.get("kind") == "bracket": brackets.append(span)
		if span.get("kind") == "ending":
			for i in range(_first_at_or_after(notation.marks, span.beat), notation.marks.size()):
				var mark := notation.marks[i]
				if mark.beat >= span.end_beat: break
				if mark.kind == "chord": span["over_chords"] = true
				if mark.get("optional_rhythm", false): span["over_rhythm"] = true
				if mark.kind == "text" and float(mark.get("offset_y", 0)) > 0:
					mark["above_ending"] = index
	if not brackets.is_empty():
		var bracket_index := 0
		var bracket_end := -INF
		for event: Dictionary in events:
			var beat := float(event.beat)
			while bracket_index < brackets.size() and float(brackets[bracket_index].beat) <= beat:
				bracket_end = maxf(bracket_end, float(brackets[bracket_index].end_beat))
				bracket_index += 1
			if beat < bracket_end: event["inside_printed_bracket"] = true
	# Imported spans survive repeats and are scoped to a single written voice.
	for span: Dictionary in notation.spans:
		if span.kind != "tuplet": continue
		var below: bool = span.get("placement", "above") == "below"
		var outer := INF if below else -INF
		for i in range(_first_at_or_after(events, float(span.beat) - 0.0001), events.size()):
			var event := events[i]
			if float(event.beat) > float(span.end_beat) + 0.0001: break
			if int(event.voice) != int(span.voice) or int(event.get("staff", 0)) != int(span.staff): continue
			event["written_tuplet"] = true
			for head: Dictionary in event.ordered_staff_heads:
				var step := float(_staff_step(head, base))
				var up := Markings.stem_points_up(str(head.get("written_stem", "")), step < base + 4)
				var tip := float(event.get("beam_step", step + (6.0 if up else -6.0)))
				outer = minf(outer, minf(step, tip)) if below else maxf(outer, maxf(step, tip))
		if is_finite(outer): span["edge_step"] = outer
	return {"notation": notation, "events": events, "shared_beams": shared_beams, "ending_keys": ending_keys,
		"span_order": PackedInt32Array(span_order), "span_end_prefix": span_end_prefix,
		"linked_heads": linked_heads, "chord_frames": chord_frames,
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
	_now = controller.playhead_usec if controller != null else 0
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
	var show_past: bool = highway != null and not highway.show_fretboard
	var fixed_header := show_past or highway == null
	# Staff rules, the fixed signature and past notes use one shader and cutoff.
	material = highway.passed_ink if show_past else null
	_scroll_content.material = material
	var rule_start := 0.0 if fixed_header else _hit
	for line in 5:
		var y := _top + line * _space
		_canvas.draw_line(Vector2(rule_start, y), Vector2(_timeline_right, y), _line_color, 1.8, true)
	_score_right = _timeline_right
	var header_end := _draw_header(controller, fixed_header)
	var clip_left := header_end if fixed_header else 0.0
	_ink_left = clip_left if fixed_header else _hit
	# Retain a head whose anchor has exited until its flags and dots also leave.
	_head_left = clip_left - 4.0 * _space if show_past else _hit
	# Clip passed notes before they cross the fixed signature. Keep both
	# drawing layers in staff coordinates so the judgement line never shifts.
	_scroll_clip.position.x = clip_left
	_scroll_clip.size = Vector2(maxf(1.0, _score_right - clip_left), size.y)
	_scroll_content.offset_left = -clip_left
	_live_feedback.offset_left = -clip_left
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
		var visible_since := controller.time_at_beat(_beat_at_x(_head_left, controller)) if show_past else _now
		for note: Dictionary in highway.visible_score_targets:
			if int(note.due_usec) > visible_until or int(note.due_usec) + int(note.duration_usec) < visible_since: continue
			_runtime_by_id[int(note.id)] = note
			_targets[_note_key(note)] = note
			if note.has("source_note_id"): _source_targets[_source_key(note)] = note
	_left_beat = _beat_at_x(_ink_left, controller)
	_right_beat = _beat_at_x(_score_right, controller)
	var curve_margin := _space * 3.0
	_curve_beat_bounds = Vector2(_beat_at_x(_ink_left - curve_margin, controller) - _head_beat_offsets.y,
		_beat_at_x(_score_right + curve_margin, controller) - _head_beat_offsets.x)
	_scroll_content.queue_redraw()
	_live_feedback.queue_redraw()


func draw_scroll(canvas: Control) -> void:
	_canvas = canvas
	_drawing_scroll = true
	var controller: GuitarFeelLab = highway.controller if highway != null else null
	_draw_bars(controller)
	if _scroll_content.material == null: _draw_sustain_glows(controller)
	_anchors.clear()
	_source_anchors.clear()
	_visible_events.clear()
	_fingering_ink.clear()
	_caption_jobs.clear()
	_defer_captions = true
	var right_beat := controller.beat_at_time(_now + roundi((controller.scroll_horizon_s + 5.0) * 1000000.0)) if controller != null else 8.0
	# Written event times can precede or follow individual heads in a brush,
	# tie or grace group. Keep those offsets when rejecting offscreen events.
	var left_beat := _beat_at_x(_head_left - 28.0, controller) - _head_beat_offsets.y - 0.0001
	right_beat = minf(right_beat, _right_beat - _head_beat_offsets.x + 0.0001)
	for i in range(_first_at_or_after(_events, left_beat), _events.size()):
		var event := _events[i]
		if float(event.beat) > right_beat: break
		if controller != null and (float(event.beat) < controller.practice_start_beat - 0.0001 or float(event.beat) >= controller.playback_end_beat): continue
		var x := _beat_x(float(event.beat))
		var event_visible := x >= _head_left - 28.0 and x <= _score_right if event.get("notes", []).is_empty() else false
		for info: Dictionary in event.ordered_staff_heads:
			var head_x := _beat_x(_head_beat(info, event))
			if head_x >= _head_left - 28.0 and head_x <= _score_right: event_visible = true
		if not event_visible: continue
		_visible_events.append(event)
		_draw_event(event, x)
	_draw_shared_beams(controller)
	_defer_captions = false
	_draw_ties(controller)
	_draw_connections()
	for job: Dictionary in _caption_jobs:
		_caption(job.text, job.point, job.tint, job.scale)
	_draw_chord_frames(controller)
	_draw_markings()
	# The live Highway owns one continuous line across either or both panes.
	if highway == null:
		_canvas.draw_line(Vector2(_hit, 14), Vector2(_hit, size.y - 14), Color(HIT, 0.10), 7.0, true)
		_canvas.draw_line(Vector2(_hit, 14), Vector2(_hit, size.y - 14), Color(HIT, 0.90), 2.5, true)
	_drawing_scroll = false


func _draw_live_feedback() -> void:
	if highway == null or highway.controller == null: return
	_canvas = _live_feedback
	if _scroll_content.material != null: _draw_sustain_glows(highway.controller)
	_draw_performed_pitch()
	_draw_judgements()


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
	return (ledger_spaces + Vector2(5.8, 3.5)) * line_space


func line_spacing() -> float:
	_layout_staff()
	return _space


func spacing_columns() -> Array[Dictionary]:
	# Normalized ink widths are independent of the live horizontal mapping.
	# The staff reserves ink for written heads, including non-attacked ones.
	# Rests and attached graces do not set the chart scale.
	var unit := 20.0
	var columns := {}
	var base := 25 if _notation.clef == "bass" else 37
	for event: Dictionary in _events:
		var denominator := int(event.get("denominator", 4))
		var dots := int(event.get("dots", 0))
		var grace := int(event.get("grace_type", 0)) > 0 or int(event.get("grace_before", 0)) > 0
		if grace: continue
		var ordered: Array = event.ordered_staff_heads
		if ordered.is_empty(): continue
		var automatic := (_staff_step(ordered.front(), base) + _staff_step(ordered.back(), base)) * 0.5 < base + 4
		var up := Markings.stem_points_up(str(ordered.front().get("written_stem", "")), automatic)
		var previous_step := INF
		var previous_beat := INF
		var shifted := false
		var event_beat := INF
		var finger_heads: Array[Dictionary] = []
		for info: Dictionary in ordered:
			event_beat = minf(event_beat, _head_beat(info, event))
		for info: Dictionary in ordered:
			var code := Markings.head_glyph(denominator, str(info.get("written_notehead", "")))
			var head_width := MUSIC.get_char_size(code, roundi(unit * 4.0)).x / unit
			var step := _staff_step(info, base)
			var y := (4.0 - (step - base) * 0.5) * unit
			var beat := _head_beat(info, event)
			shifted = absf(previous_step - step) == 1.0 and is_equal_approx(previous_beat, beat) and not shifted
			var offset := head_width * (0.82 if up else -0.82) if shifted else 0.0
			finger_heads.append({"info": info, "point": Vector2(offset * unit, y), "scale": 1.0, "width": head_width * unit})
			previous_step = float(step)
			previous_beat = beat
			var left := minf(0.0, offset)
			var right := offset + head_width
			if step < base or step > base + 8:
				left = minf(left, offset - 0.23)
				right = maxf(right, offset + head_width + 0.23)
			if bool(info.get("show_accidental", false)):
				left = minf(left, offset - _accidental_clearance(info, unit, 1.0) / unit)
			if dots > 0: right = maxf(right, offset + head_width + DOT_GAP + (dots - 1) * DOT_SPACING + DOT_RADIUS)
			if info.get("techniques", []).has("harmonic"):
				# A high-ledger harmonic may sit beside the head to keep the
				# fixed staff and its marker inside the same clipping region.
				var marker_width := MUSIC.get_char_size(0xE614, roundi(unit * 2.8)).x / unit
				right = maxf(right, offset + head_width + 0.25 + marker_width)
			var flags := maxi(0, roundi(log(float(denominator)) / log(2.0)) - 2)
			if flags > 0 and Markings.head_has_stem(info) and not _has_rhythm_beam(event):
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
func _layout_fingerings(heads: Array, unit: float, clip_height := 0.0, clip_right := INF, prefer_right := false, clip_left := 2.0, staff_top := 0.0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if heads.is_empty(): return result
	var unit_scale := unit / _space
	var right := INF
	var after := -INF
	for head: Dictionary in heads:
		var point: Vector2 = head.point
		right = minf(right, point.x - unit * 0.625)
		var width := float(head.get("width", MUSIC.get_char_size(0xE0A4, maxi(16, roundi(_space * 4.0 * float(head.scale)))).x * unit_scale))
		after = maxf(after, point.x + width)
		if bool(head.info.get("show_accidental", false)):
			right = minf(right, point.x - _accidental_clearance(head.info, unit, float(head.scale)) - unit * 0.375)
	for head: Dictionary in heads:
		var label := str(head.info.get("left_hand_finger", ""))
		if label.is_empty(): continue
		var point: Vector2 = head.point
		var glyph := _fingering_glyph(label)
		glyph = Rect2(glyph.position * unit_scale, glyph.size * unit_scale)
		var baseline := Vector2(right - glyph.end.x, point.y - unit * 0.625 - glyph.end.y)
		if head.info.get("left_hand_finger_placement", "") == "below":
			var width := float(head.get("width", unit))
			baseline.x = point.x + width * 0.5 - glyph.get_center().x
			baseline.y = Markings.fingering_below_top(point.y, staff_top + 4.0 * unit, unit) - glyph.position.y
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
	# Keep the digit inside the visible score area near its left boundary.
	for entry: Dictionary in _layout_fingerings(heads, _space, size.y, _score_right - 2.0, false, _ink_left + 3.0, _top):
		var rect: Rect2 = entry.ink
		_fingering_ink.append(rect)
		_canvas.draw_string(font, entry.baseline, entry.label, HORIZONTAL_ALIGNMENT_LEFT, -1, _finger_size(), _ink_color)


func _step_y(step: float) -> float:
	var bottom := 25 if _notation.clef == "bass" else 37
	return _top + (4.0 - (step - bottom) * 0.5) * _space


func _local_x(value: float) -> float:
	return (_staff_from_global * (_highway_to_global * Vector2(value, 0))).x


func _beat_x(beat: float) -> float:
	if highway == null: return _hit + (beat + 0.5) * (_timeline_right - _hit) / 8.0
	var controller: GuitarFeelLab = highway.controller
	if not _drawing_scroll:
		var highway_x: float = highway._time_x(controller.time_at_beat(beat), _now, highway._hit_x(), highway.score_end_x())
		return (get_global_transform().affine_inverse() * (highway.get_global_transform() * Vector2(highway_x, 0))).x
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
	if info.get("written_notehead", "") == "slash" or info.get("written_arpeggio", false): return float(event.beat)
	# Written tied continuations have their own staff head, but still point
	# to the original sustained gameplay target. Brush/grace keep real timing.
	if bool(info.get("tie_in", false)) and float(info.beat) < float(event.beat): return float(info.get("written_beat", event.beat))
	return float(info.get("beat", event.beat))


static func _staff_step(info: Dictionary, bottom: int) -> int:
	return bottom + 4 if Markings.head_on_middle_line(info) else int(info.step)


func _anchor_key(info: Dictionary) -> String:
	return _note_key(info) + "@%.7f" % float(info.get("written_beat", info.get("beat", 0)))


func _target(note: Dictionary) -> Dictionary:
	# An extra written head of one sustained MIDI target has no new action.
	if note.get("tie_in", false) and not is_equal_approx(float(note.beat), float(note.written_beat)): return {}
	if note.has("source_note_id") and _source_targets.has(_source_key(note)): return _source_targets[_source_key(note)]
	return _targets.get(_note_key(note), {})


func _glyph(code: int, point: Vector2, tint: Color, glyph_scale := 1.0, white_edge := false) -> void:
	var font_size := maxi(16, roundi(_space * 4.0 * glyph_scale))
	var symbol := String.chr(code)
	if white_edge:
		_canvas.draw_char_outline(MUSIC, point, symbol, font_size, 4, Color.WHITE)
	_canvas.draw_char(MUSIC, point, symbol, font_size, tint)


func _accidental_clearance(info: Dictionary, unit: float, scale: float, include_parentheses := true) -> float:
	var width := unit * scale * (1.7 if include_parentheses and info.get("accidental_parentheses", false) else 1.0)
	if not info.has("accidental_sign"): return width
	var font_size := maxi(16, roundi(unit * 3.6 * scale))
	var alter := int(info.get("alter", 0))
	var compound := MUSIC.get_char_size(Markings.accidental_glyph(info, alter), font_size).x
	var ordinary := MUSIC.get_char_size(Markings.accidental_glyph({}, alter), font_size).x
	return width + maxf(compound - ordinary, 0.0)


func _draw_header(controller: GuitarFeelLab, fixed: bool) -> float:
	# The opening signature leads the first bar. Use the playhead, including
	# pauses, restarts and loop count-ins, rather than a separate animation.
	var playing := controller != null and controller.follow_active
	if playing and not fixed and _now >= controller.count_in_until: return 0.0
	var beat := maxf(controller.practice_start_beat, controller.beat_at_time(_now)) if playing else 0.0
	var bars := _notation.bars
	var index := _first_at_or_after(bars, beat, true) - 1
	var current: Dictionary = bars[maxi(0, index)] if not bars.is_empty() else {}
	var bass := _notation.clef == "bass"
	var clef := 0xE062 if bass else 0xE050
	var fifths := Written.key_at(current, beat)
	var numerator := int(current.get("numerator", 4))
	var denominator := int(current.get("denominator", 4))
	var symbol: String = current.get("time_symbol", "")
	var common := symbol in ["common", "cut"]
	# Measure in staff spaces. Fit even seven accidentals and a two-digit
	# metre before the fixed hit line without changing the note time scale.
	var clef_spaces := MUSIC.get_char_size(clef, 400).x / 100.0
	var key_spaces := absi(fifths) * 1.02
	var meter_spaces := 1.7 if common else maxf(_meter_spaces(numerator), _meter_spaces(denominator))
	var spaces := clef_spaces + key_spaces + meter_spaces + (1.0 if fifths else 0.6)
	var available := _hit - maxf(40.0, 1.8 * _space) if fixed else _timeline_right - _hit - 24.0
	var origin := 12.0 if fixed else _hit + 10.0
	var opening := 0.0
	var gap := (opening_left_spaces + 0.5) * _space
	if playing and not fixed:
		opening = _local_x(highway._time_x(controller.count_in_until, _now, _highway_hit, _highway_end))
		var count_start := controller.count_in_until - roundi(4.0 * 60000000.0 / controller.count_in_tempo())
		available = minf(available, _local_x(highway._time_x(controller.count_in_until, count_start, _highway_hit, _highway_end)) - origin - gap)
	var unit := clampf(available / spaces, 6.0, _space)
	var width := spaces * unit
	if playing and not fixed:
		origin = minf(origin, opening - gap - width)
		if origin + width < 0: return 0.0
	var glyph_scale := unit / _space
	_canvas.draw_set_transform(Vector2(origin, _top), 0.0, Vector2.ONE)
	_glyph(clef, Vector2(0, (1 if bass else 3) * _space), _ink_color, glyph_scale, true)
	var x := (clef_spaces + 0.6) * unit
	for i in absi(fifths):
		var half_step := Written.signature_step(fifths, i) + (2 if bass else 0)
		_glyph(0xE262 if fifths > 0 else 0xE260, Vector2(x, half_step * _space * 0.5), _ink_color, glyph_scale)
		x += 1.02 * unit
	if fifths: x += 0.4 * unit
	if common:
		_glyph(0xE08A if symbol == "common" else 0xE08B, Vector2(x, 2 * _space), _ink_color, glyph_scale, true)
	else:
		_meter(numerator, x, _space, glyph_scale, meter_spaces)
		_meter(denominator, x, 3 * _space, glyph_scale, meter_spaces)
	_canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	return origin + width + 10.0


func _meter_spaces(value: int) -> float:
	var width := 0.0
	for digit in str(value):
		width += MUSIC.get_char_size(0xE080 + int(digit), 400).x
	return width * METER_SCALE / 100.0


func _meter(value: int, x: float, y: float, glyph_scale := 1.0, column_spaces := 0.0) -> void:
	var unit := _space * glyph_scale
	if column_spaces > 0.0: x += (column_spaces - _meter_spaces(value)) * unit * 0.5
	for digit in str(value):
		var code := 0xE080 + int(digit)
		_glyph(code, Vector2(x, y), _ink_color, METER_SCALE * glyph_scale, true)
		x += MUSIC.get_char_size(code, 400).x * METER_SCALE / 100.0 * unit


func _draw_bars(controller: GuitarFeelLab) -> void:
	var bars := _notation.bars
	var practice_start := controller.practice_start_beat - 0.0001 if controller != null else -INF
	var song_end := controller.playback_end_beat if controller != null else INF
	var repeat_gap := 1.35 * _space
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
		var before_repeat: bool = i + 1 < bars.size() and bars[i + 1].get("repeat_start", false)
		var source_style := str(bar.get("end_barline", ""))
		if not source_style.is_empty() and int(bar.get("repeat_count", 0)) == 0:
			var right := _beat_x(beat + float(bar.length_beats)) - (repeat_gap if before_repeat else 0.0)
			if right >= _ink_left + 4 and right <= _score_right:
				var bottom := _top + 4 * _space
				_canvas.draw_line(Vector2(right - 4, _top), Vector2(right - 4, bottom), _end_line, 1.0, true)
				_canvas.draw_line(Vector2(right, _top), Vector2(right, bottom), _end_line, 2.0 if source_style == "light-heavy" else 1.0, true)
		# The onset, rest and judgement line all share x. Keep the opening
		# repeat dots to the left of the onset, including a back-to-back repeat.
		var x := _beat_x(beat)
		if bar.get("repeat_start", false): x -= repeat_gap
		if x < _ink_left or x > _score_right: continue
		var has_source_line := x >= _ink_left + 4 and previous.has("end_barline") and int(previous.get("repeat_count", 0)) == 0
		if not has_source_line:
			var from := Vector2(x, _top)
			var to := Vector2(x, _top + 4 * _space)
			_canvas.draw_line(from, to, _bar_glow, 7.0, true)
			_canvas.draw_line(from, to, _bar_line, 1.7, true)
		if not previous.is_empty() and (bar.get("numerator", 4) != previous.get("numerator", 4) or bar.get("denominator", 4) != previous.get("denominator", 4)):
			_meter(int(bar.get("numerator", 4)), x + 5, _top + _space)
			_meter(int(bar.get("denominator", 4)), x + 5, _top + 3 * _space)
		if bar.get("repeat_start", false):
			var rule := x + 0.32 * _space
			_canvas.draw_line(Vector2(rule, _top), Vector2(rule, _top + 4 * _space), Color(_end_line, 0.65), 2.0, true)
			for y in [1.5, 2.5]: _canvas.draw_circle(Vector2(x + 0.8 * _space, _top + y * _space), _space * 0.11, _end_line, true, -1, true)
		if int(bar.get("repeat_count", 0)) > 0:
			var right := _beat_x(beat + float(bar.length_beats)) - (repeat_gap if before_repeat else 0.0)
			if right >= _ink_left and right <= _score_right:
				_canvas.draw_line(Vector2(right, _top), Vector2(right, _top + 4 * _space), _end_line, 2.0, true)
				for y in [1.5, 2.5]: _canvas.draw_circle(Vector2(right - 6, _top + y * _space), _space * 0.11, _end_line, true, -1, true)


func _draw_key_change(previous: int, current: int, beat: float) -> void:
	if previous == current: return
	var marks := Written.signature(previous, current)
	var x := _beat_x(beat) - marks.size() * _space * 0.46 - 5
	if x + marks.size() * _space * 0.46 < _ink_left or x > _score_right: return
	for mark: Vector2i in marks:
		if x >= _ink_left and x <= _score_right:
			_glyph(0xE261 + mark.y, Vector2(x, _top + (mark.x + (2 if _notation.clef == "bass" else 0)) * _space * 0.5), _ink_color)
		x += _space * 0.46


static func _has_rhythm_beam(event: Dictionary) -> bool:
	return event.has("rhythm_beam_next") or event.has("rhythm_beam_previous") or event.has("shared_beam")


func _shared_beam_y(shared: Dictionary) -> float:
	return _step_y(float(shared.step)) + (-3.0 if shared.up else 3.0) * _space


func _draw_shared_beams(controller: GuitarFeelLab) -> void:
	if _shared_beams.is_empty(): return
	var clip_left := maxf(_ink_left, _beat_x(controller.practice_start_beat)) if controller != null else _ink_left
	var clip_right := minf(_score_right, _beat_x(controller.playback_end_beat)) if controller != null else _score_right
	for shared in _shared_beams:
		if float(shared.last) < _left_beat - 0.5 or float(shared.first) >= _right_beat: continue
		var stem_offset := (1.05 if shared.up else 0.0625) * _space
		var left := maxf(clip_left, _beat_x(float(shared.first)) + stem_offset)
		var right := minf(clip_right, _beat_x(float(shared.last)) + stem_offset)
		if right <= left: continue
		var y := _shared_beam_y(shared)
		_canvas.draw_line(Vector2(left, y), Vector2(right, y), _ink_color, maxf(2.0, _space * 0.37), true)


func _stem_points_up(event: Dictionary, heads: Array) -> bool:
	var base := 25 if _notation.clef == "bass" else 37
	var shared: Dictionary = event.get("shared_beam", {})
	if not shared.is_empty(): return bool(shared.up) == (int(event.get("denominator", 4)) >= 8)
	if event.has("beam_up"): return bool(event.beam_up)
	var automatic := (_staff_step(heads.front(), base) + _staff_step(heads.back(), base)) * 0.5 < base + 4
	return Markings.stem_points_up(str(heads.front().get("written_stem", "")), automatic)


static func _is_grace_event(event: Dictionary) -> bool:
	return int(event.get("grace_type", 0)) > 0 or int(event.get("grace_before", 0)) > 0


func _positioned_heads(event: Dictionary, up: bool, note_scale: float) -> Array[Dictionary]:
	var base := 25 if _notation.clef == "bass" else 37
	var denominator := int(event.get("denominator", 4))
	var music_size := maxi(16, roundi(_space * 4.0 * note_scale))
	var previous_step := INF
	var previous_x := INF
	var shifted := false
	var geometry: Array[Dictionary] = []
	for info: Dictionary in event.ordered_staff_heads:
		var step := _staff_step(info, base)
		var timeline_x := _beat_x(_head_beat(info, event))
		var code := Markings.head_glyph(denominator, str(info.get("written_notehead", "")))
		var width := MUSIC.get_char_size(code, music_size).x
		shifted = absf(previous_step - step) == 1.0 and absf(previous_x - timeline_x) < width * 0.8 and not shifted
		var x := timeline_x + (width * (0.82 if up else -0.82) if shifted else 0.0)
		geometry.append({"info": info, "point": Vector2(x, _step_y(step)), "timeline_x": timeline_x,
			"scale": note_scale, "width": width, "glyph": code})
		previous_step = float(step)
		previous_x = timeline_x
	return geometry


func _stem_tip(event: Dictionary, up: bool, edge: float, scale: float) -> float:
	var shared: Dictionary = event.get("shared_beam", {})
	if not shared.is_empty() and int(event.get("denominator", 4)) >= 8: return _shared_beam_y(shared)
	if event.has("beam_step"): return _step_y(float(event.beam_step))
	return edge + (-3.0 if up else 3.0) * _space * scale


func _draw_event(event: Dictionary, x: float) -> void:
	var denominator := int(event.get("denominator", 4))
	var dots := int(event.get("dots", 0))
	var grace := _is_grace_event(event)
	var note_scale := 0.68 if grace else 1.0
	var notes: Array = event.get("notes", [])
	if notes.is_empty():
		if x >= _head_left and x <= _score_right:
			var line := float(event.get("rest_line", 2.0))
			var y := _top + line * _space
			if denominator <= 2 and (line < 0 or line > 4):
				_canvas.draw_line(Vector2(x - 0.25 * _space, y), Vector2(x + 1.4 * _space, y), Color(_end_line, 0.7), 1.8, true)
			_glyph(_rest_glyph(denominator), Vector2(x, y), Color(_ink_color, 0.78))
			for dot in dots: _canvas.draw_circle(Vector2(x + _space * (1.3 + dot * 0.32), y - 0.5 * _space), _space * 0.1, _ink_color, true, -1, true)
		return
	var ordered: Array = event.ordered_staff_heads
	if ordered.is_empty(): return
	var up := _stem_points_up(event, ordered)
	var shared: Dictionary = event.get("shared_beam", {})
	var highest := INF
	var arpeggio_x := x - _space * 0.42
	var printed_bracket: bool = event.get("inside_printed_bracket", false)
	var lowest := -INF
	var captions: Array[String] = []
	var tint := _ink_color
	var has_stem := false
	var finger_heads: Array[Dictionary] = []
	for head: Dictionary in _positioned_heads(event, up, note_scale):
		var point: Vector2 = head.point
		var timeline_x: float = head.timeline_x
		if timeline_x < _head_left or timeline_x > _score_right or point.x > _score_right: continue
		finger_heads.append(head)
		var info: Dictionary = head.info
		var written_head := str(info.get("written_notehead", ""))
		var code: int = head.glyph
		var head_width: float = head.width
		var note := _target(info)
		var string_index := int(info.get("string", note.get("string", 0)))
		tint = _ink_color if written_head in ["slash", "x"] else _note_tint(string_index)
		var marks: Array = note.get("techniques", info.get("techniques", []))
		var gesture := ""
		var flex := 0.0
		if not note.is_empty() and highway != null:
			gesture = str(highway._legato_destinations.get(int(note.get("score_index", -1)), ""))
			if gesture == "pull_off": flex = highway._pull_flex(note)
		# With history visible, the written head scrolls under the live shatter effect.
		if not note.is_empty() and gesture == "hammer_on" and highway.show_fretboard and highway._shattered(note): continue
		var dead := not bool(info.get("pitch_required", note.get("pitch_required", true)))
		_draw_ledger(point, head_width)
		_head(point, tint, code, flex, gesture == "hammer_on", int(note.get("slide_in_type", info.get("slide_in_type", 0))) > 0,
			int(note.get("slide_out_type", info.get("slide_out_type", 0))) in [3, 4, 5, 6], dead and written_head != "x", note_scale)
		if bool(info.get("show_accidental", false)) and not dead:
			var accidental := Markings.accidental_glyph(info, int(info.get("alter", 0)))
			var sign_x := point.x - _accidental_clearance(info, _space, note_scale, false)
			arpeggio_x = minf(arpeggio_x, sign_x - _space * 0.35)
			if info.get("accidental_parentheses", false):
				_glyph(0xE26A, Vector2(sign_x - _space * note_scale * 0.65, point.y), tint, 0.9 * note_scale)
				var closing_x := point.x - _space * note_scale * 0.42
				_glyph(0xE26B, Vector2(closing_x, point.y), tint, 0.9 * note_scale)
			_glyph(accidental, Vector2(sign_x, point.y), tint, 0.9 * note_scale)
		for dot in dots:
			var dot_point := point + Vector2(head_width + _space * (DOT_GAP + dot * DOT_SPACING), -_space * 0.3)
			_canvas.draw_circle(dot_point, _space * DOT_RADIUS, tint, true, -1, true)
		highest = minf(highest, point.y)
		lowest = maxf(lowest, point.y)
		has_stem = has_stem or Markings.head_has_stem(info)
		var anchor := {"point": point, "timeline_x": timeline_x, "info": info, "target": note, "head_width": head_width,
			"ink_top": point.y - _space * 0.5, "ink_bottom": point.y + _space * 0.5}
		_anchors[_anchor_key(info)] = anchor
		if info.has("source_note_id"):
			var source := int(info.source_note_id)
			if not _source_anchors.has(source): _source_anchors[source] = []
			_source_anchors[source].append(anchor)
		if marks.has("harmonic"): _glyph(0xE614, _harmonic_mark_point(point, head_width), _ink_color, 0.7)
		if marks.has("vibrato"): _glyph(0xEAB0, point + Vector2(-_space * 0.4, -_space * 1.3), _ink_color, 0.8)
		for pair: Array in TECHNIQUE_CAPTIONS:
			if pair[0] == "let_ring" and printed_bracket: continue
			if marks.has(pair[0]) and not captions.has(pair[1]): captions.append(pair[1])
	_draw_fingerings(finger_heads)
	if highest == INF: return
	if lowest > highest and arpeggio_x >= _ink_left and ordered.any(func(note: Dictionary) -> bool: return note.get("written_arpeggio", false)):
		Markings.draw_arpeggio(_canvas, arpeggio_x, highest, lowest, _ink_color, _space / 8.0)
	if denominator <= 1 or not has_stem:
		_caption("  ".join(captions), Vector2(x - 4, highest - _space * 0.9), _ink_color)
		return
	# Use the same Bravura stem anchors and proportions as ScorePaper.
	var stem_x := x + (1.05 if up else 0.0625) * _space * note_scale
	var stem_end := _stem_tip(event, up, highest if up else lowest, note_scale)
	_canvas.draw_line(Vector2(stem_x, lowest if up else highest), Vector2(stem_x, stem_end), tint, maxf(1.8, _space * 0.10), true)
	var extra_tip := stem_end
	if not shared.is_empty() and (denominator == 2 or denominator == 4):
		var beam_up := bool(shared.up)
		var extra_x := x + (1.05 if beam_up else 0.0625) * _space
		extra_tip = _shared_beam_y(shared)
		_canvas.draw_line(Vector2(extra_x, lowest if beam_up else highest), Vector2(extra_x, extra_tip), tint, maxf(1.8, _space * 0.10), true)
	for info: Dictionary in ordered:
		var anchor: Dictionary = _anchors.get(_anchor_key(info), {})
		if not anchor.is_empty():
			anchor["ink_top"] = minf(float(anchor.ink_top), minf(highest, minf(stem_end, extra_tip)))
			anchor["ink_bottom"] = maxf(float(anchor.ink_bottom), maxf(lowest, maxf(stem_end, extra_tip)))
	if grace and bool(event.get("grace_slash", true)):
		_canvas.draw_line(Vector2(stem_x - _space * 0.25, stem_end + _space), Vector2(stem_x + _space * 0.55, stem_end + _space * 0.3), tint, 1.1, true)
	var flags := maxi(0, roundi(log(float(denominator)) / log(2.0)) - 2)
	if flags > 0 and shared.is_empty():
		if _has_rhythm_beam(event):
			var beam_width := maxf(2.0, _space * 0.37)
			if event.has("rhythm_beam_next"):
				var next_x := _beat_x(float(event.rhythm_beam_next)) + stem_x - x
				_draw_beam_segment(Vector2(stem_x, stem_end), Vector2(next_x, _step_y(float(event.next_beam_step))), tint, beam_width)
			if event.has("rhythm_beam_previous") and _beat_x(float(event.rhythm_beam_previous)) < _head_left:
				var prior_x := _beat_x(float(event.rhythm_beam_previous)) + stem_x - x
				_draw_beam_segment(Vector2(prior_x, _step_y(float(event.previous_beam_step))), Vector2(stem_x, stem_end), tint, beam_width)
		else:
			_glyph(0xE240 + (flags - 1) * 2 + int(not up), Vector2(stem_x, stem_end), tint, note_scale)
	var tuplet := int(event.get("tuplet", event.get("tuplet_numerator", 0)))
	if tuplet > 1 and not event.get("written_tuplet", false): _caption(str(tuplet), Vector2(x, minf(stem_end, highest) - _space * 0.7), _ink_color)
	var caption_y := minf(stem_end, highest) - _space * (1.9 if tuplet > 1 else 0.9)
	_caption("  ".join(captions), Vector2(x - 4, caption_y), _ink_color)


func _draw_beam_segment(first: Vector2, last: Vector2, tint: Color, width: float) -> void:
	if last.x <= first.x or last.x <= _ink_left or first.x >= _score_right: return
	var start := clampf(inverse_lerp(first.x, last.x, _ink_left), 0, 1)
	var end := clampf(inverse_lerp(first.x, last.x, _score_right), 0, 1)
	_canvas.draw_line(first.lerp(last, start), first.lerp(last, end), tint, width, true)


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
	var bottom := _top + 4 * _space
	var distance := maxf(_top - point.y, point.y - bottom)
	for i in range(1, 1 + floori(distance / _space + 0.0001)):
		var y := _top - i * _space if point.y < _top else _top + (4 + i) * _space
		_canvas.draw_line(Vector2(point.x - _space * 0.23, y), Vector2(point.x + head_width + _space * 0.23, y), Color(_end_line, 0.7), 1.8, true)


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


func _head(point: Vector2, tint: Color, code: int, flex := 0.0, cracked := false, fade_in := false, fade_out := false, dead := false, note_scale := 1.0) -> void:
	var deformed := not is_zero_approx(flex) or fade_in or fade_out
	if not dead and not cracked and not deformed:
		_glyph(code, point, tint, note_scale)
		return
	var font_size := maxi(16, roundi(_space * 4.0 * note_scale))
	var width := MUSIC.get_char_size(code, font_size).x
	var center := point + Vector2(width * 0.5, flex * _space * 0.13)
	if dead:
		var extent := Vector2(width * 0.5, _space * 0.43 * note_scale)
		for direction in [-1, 1]: _canvas.draw_line(center + Vector2(-extent.x, -extent.y * direction), center + Vector2(extent.x, extent.y * direction), Color("ed7d89"), 2.1, true)
		return
	if not deformed:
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
			_canvas.draw_line(start + Vector2(_space * 0.06, 0), end + Vector2(_space * 0.05, 0), Color(_ink_color, 0.6), 0.6, true)


func set_colors(lines: Color, ink: Color, auxiliary: Color) -> void:
	_line_color = lines
	_bar_line = Color(auxiliary, 0.68)
	_bar_glow = Color(auxiliary, 0.10)
	_end_line = Color(auxiliary, 1.0)
	_ink_color = Color(ink, 1.0)
	_contrast = FRAME_DOT_CONTRAST if ink.get_luminance() > 0.35 else Color.WHITE
	queue_redraw()


func _note_tint(string_index: int) -> Color:
	if highway != null and not highway.staff_string_colors_enabled: return _ink_color
	return ThemeLibrary.string_color(string_index)


func _draw_ties(controller: GuitarFeelLab) -> void:
	var ties := _notation.ties
	var first := _first_at_or_after(ties, _curve_beat_bounds.x - _notation.maximum_tie_beats - 0.0001)
	for index in range(first, ties.size()):
		var tie := ties[index]
		if float(tie.beat) > _curve_beat_bounds.y: break
		if float(tie.end_beat) < _curve_beat_bounds.x: continue
		if tie.start.get("written_notehead", "") == "none" or tie.end.get("written_notehead", "") == "none": continue
		if controller != null and (float(tie.beat) < controller.practice_start_beat - 0.0001 or float(tie.end_beat) >= controller.playback_end_beat): continue
		var side := -1.0 if tie.start.get("tie_out_placement", tie.end.get("tie_in_placement")) == "above" else 1.0
		var start := _tie_point(tie.start, true, side)
		var finish := _tie_point(tie.end, false, side)
		if finish.x - start.x > 4.0:
			_arc(start, finish, side * _space * 0.43, Color(_note_tint(int(tie.start.string)), 0.9))


func _tie_point(info: Dictionary, outgoing: bool, side := 1.0) -> Vector2:
	var head := _written_link_head(info, float(info.written_beat))
	var attach := 0.84 if outgoing else 0.16
	if not head.is_empty(): return head.point + Vector2(float(head.width) * attach, side * _space * 0.45)
	var code := Markings.head_glyph(int(info.denominator), str(info.get("written_notehead", "")))
	var width := MUSIC.get_char_size(code, maxi(16, roundi(_space * 4.0))).x
	var base := 25 if _notation.clef == "bass" else 37
	return Vector2(_beat_x(float(info.written_beat)) + width * attach, _step_y(_staff_step(info, base)) + side * _space * 0.45)


func _draw_connections() -> void:
	for event in _visible_events:
		for info: Dictionary in event.ordered_staff_heads:
			var anchor: Dictionary = _anchors.get(_anchor_key(info), {})
			if anchor.is_empty(): continue
			var note := _target(info)
			if info.get("tie_in", false) and not is_equal_approx(float(info.beat), float(info.written_beat)): continue
			var tint := _note_tint(int(info.get("string", 0)))
			var destination: Variant = note.get("hammer_destination_id", info.get("hammer_destination_id"))
			var target := _connection_destination(info, int(destination)) if destination != null else {}
			if not target.is_empty() and not _notation.slur_pairs.has(Vector2i(int(info.note_index), int(target.info.note_index))):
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
				_caption(Techniques.bend_amount(amount), endpoint + Vector2(4, -4), _ink_color)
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
	if end.x <= _ink_left or start.x >= _score_right or end.distance_to(start) < 4: return
	var width := maxf(0.001, end.x - start.x)
	var first := clampf((_ink_left - start.x) / width, 0.0, 1.0)
	var last := clampf((_score_right - start.x) / width, 0.0, 1.0)
	if last <= first: return
	var points := PackedVector2Array()
	for i in 25:
		var t := lerpf(first, last, i / 24.0)
		points.append(start.lerp(end, t) + Vector2(0, sin(t * PI) * rise))
	_canvas.draw_polyline(points, tint, maxf(1.0, _space * 0.07), true)


func _optional_rhythm_y() -> float:
	var stem_margin := 18.0 + _space * 2.8
	var note_clearance := _step_y(_maximum_step) - _space * 2.3
	var marking_clearance := _top - _space * 3.1
	return clampf(minf(note_clearance, marking_clearance), stem_margin, maxf(stem_margin, size.y - 8))


func _optional_rhythm_head(mark: Dictionary) -> Rect2:
	var width := MUSIC.get_string_size(_symbols._glyph_text(mark), HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(_space * 3)).x
	return Rect2(_beat_x(float(mark.beat)), _optional_rhythm_y(), width, 0)


func _layout_chord_frames(controller: GuitarFeelLab) -> void:
	var first := controller.practice_start_beat if controller != null else 0.0
	var end := controller.playback_end_beat if controller != null else INF
	var spacing: String = highway._spacing_key if highway != null else ""
	var key := [size, _space, _top, _hit, _timeline_right, spacing, first, end, TranslationServer.get_locale()]
	if key == _chord_frame_layout_key: return
	_chord_frame_layout_key = key
	_chord_frame_slots.clear()
	var label_size := roundi(clampf(_space * 0.72, 11.0, 17.0))
	var label_height := _chord_font.get_height(label_size) + 2.0
	# Reserve a band of existing headroom above the staff, separate from its columns.
	var clear_bottom := _step_y(_maximum_step) - 2.3 * _space - label_height
	var bottom := minf(_top - _space * 1.35, maxf(FRAME_TOP_INSET + 37.0, clear_bottom))
	var below_tab: bool = highway != null and highway.notation_mode == "both" and highway.notation_order == "tab_top"
	var height := bottom - (FRAME_BELOW_TAB_INSET if below_tab else FRAME_TOP_INSET)
	if height < 18.0: return
	var rows := 2 if height >= 124.0 else 1
	var row_height := minf(84.0, (height - (rows - 1) * FRAME_ROW_GAP) / rows)
	var compact := row_height < 54.0
	var title_height := 0.0 if compact else label_height
	var base_cell := clampf(_space * 0.5, 7.0, 11.0)
	var frets_by_beat := {}
	for mark: Dictionary in _chord_frames:
		var beat := float(mark.beat)
		frets_by_beat[beat] = maxi(int(frets_by_beat.get(beat, 0)), int(mark.frame.frets))
	var right_edges := PackedFloat64Array()
	for row in rows: right_edges.append(-INF)
	var previous_beat := -INF
	var row := 0
	for mark: Dictionary in _chord_frames:
		var beat := float(mark.beat)
		if beat < first or beat >= end: continue
		var frame: Dictionary = mark.frame
		var label := Markings.direction_text(mark) if frame.get("show_name", true) else ""
		var cell := minf(base_cell, (row_height - title_height - base_cell) / int(frets_by_beat[beat]))
		var grid_width := (int(frame.strings) - 1) * cell
		var gutter := maxf(8.0, cell * 1.6)
		var label_width := _chord_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x + 2.0
		var label_lead := label_width + 4.0 if compact and not label.is_empty() else 0.0
		var width := maxf(grid_width + 2.0 * gutter + label_lead, label_width)
		var anchor := _beat_x(beat)
		if not is_equal_approx(beat, previous_beat):
			# Try the nearest row first. Alternatives at one beat stay side by side.
			row = 0
			for index in range(1, rows):
				if right_edges[row] > anchor and right_edges[index] < right_edges[row]: row = index
		var left := maxf(anchor, right_edges[row])
		var top := bottom - (row + 1) * row_height - row * FRAME_ROW_GAP
		var grid_top := top + title_height + base_cell
		var label_y := grid_top + cell if compact else top + _chord_font.get_ascent(label_size)
		_chord_frame_slots.append({"beat": beat, "frame": frame, "label": label, "label_size": label_size,
			"left_offset": left - anchor, "width": width, "label_y": label_y, "label_width": label_width if compact else width,
			"grid": Vector2((width + label_lead - grid_width) * 0.5, grid_top), "cell": cell})
		right_edges[row] = left + width + FRAME_COLUMN_GAP
		previous_beat = beat


func _draw_chord_frames(controller: GuitarFeelLab) -> void:
	if _chord_frames.is_empty(): return
	_layout_chord_frames(controller)
	for index in range(_first_at_or_after(_chord_frame_slots, _left_beat - 0.0001), _chord_frame_slots.size()):
		var slot := _chord_frame_slots[index]
		if float(slot.beat) > _right_beat: break
		var anchor := _beat_x(float(slot.beat))
		var left := anchor + float(slot.left_offset)
		if anchor < _ink_left or left + float(slot.width) > _score_right: continue
		if not slot.label.is_empty():
			var point := Vector2(left, float(slot.label_y))
			_canvas.draw_string(_chord_font, point, slot.label, HORIZONTAL_ALIGNMENT_CENTER, slot.label_width, slot.label_size, _ink_color)
		var grid: Vector2 = Vector2(left, 0.0) + slot.grid
		_symbols.draw_chord_frame_grid(_canvas, slot.frame, grid, slot.cell, get_theme_default_font(), _ink_color, _contrast)


func _ending_y(span: Dictionary) -> float:
	var y := _top - 3.6 * _space
	if span.get("over_chords", false): y = minf(y, _step_y(_maximum_step) - 4.5 * _space)
	if span.get("over_rhythm", false): y = minf(y, _optional_rhythm_y() - 3.4 * _space)
	return maxf(4.0, y)


func _draw_markings() -> void:
	var lowest_ink := _top + 4 * _space
	for anchor: Dictionary in _anchors.values(): lowest_ink = maxf(lowest_ink, float(anchor.ink_bottom))
	var caption_bands := {}
	var marks := _notation.marks
	var pick_ceiling := {}
	if not _shared_beams.is_empty() and not marks.is_empty():
		for event: Dictionary in _visible_events:
			if event.has("shared_beam") and event.shared_beam.up:
				pick_ceiling[event.beat] = _shared_beam_y(event.shared_beam) - 2 * _space
	for i in range(_first_at_or_after(marks, _left_beat - 0.0001), marks.size()):
		var mark := marks[i]
		if float(mark.beat) > _right_beat + 0.0001: break
		if mark.has("frame") or mark.get("legacy_frame_caption", false): continue
		var kind := str(mark.get("kind", ""))
		if kind == "tempo": continue
		var x := _beat_x(float(mark.beat))
		if x < _ink_left or x > _score_right: continue
		var below: bool = mark.get("placement", "below" if kind in ["dynamic", "lyric"] else "above") == "below"
		var y := _top + 6 * _space if below else _top - 1.5 * _space
		if below:
			y = maxf(y, lowest_ink + _space * (2.2 if kind == "dynamic" else 1.2))
		if kind == "text" and not below and pick_ceiling.has(mark.beat):
			var gap := 0.0 if Markings.is_pick_stroke(mark) else 1.5 * _space
			y = minf(y, float(pick_ceiling[mark.beat]) - gap)
		if kind == "chord":
			# One song-wide chord row stays above pitches/techniques even when
			# the chord change lands during a rest or a merged sustained note.
			y = _step_y(_maximum_step) - _space * 2.3
		y = clampf(y, 18, size.y - 8)
		var glyphs: String = _symbols._glyph_text(mark)
		if not glyphs.is_empty():
			var font_size := roundi(_space * 3)
			if kind == "dynamic" and mark.get("align", "center") == "center":
				x = maxf(_ink_left, x - MUSIC.get_string_size(glyphs, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x * 0.5)
			if mark.get("optional_rhythm", false):
				var head := _optional_rhythm_head(mark)
				y = head.position.y
				if mark.get("stem_up", false):
					var tip := Vector2(head.end.x - 1, y)
					if tip.x < _score_right:
						_canvas.draw_line(tip, tip - Vector2(0, _space * 2.8), _ink_color, maxf(1.0, _space * 0.1), true)
			_canvas.draw_string(MUSIC, Vector2(x, y), glyphs, HORIZONTAL_ALIGNMENT_LEFT, _score_right - x, font_size, _ink_color)
		else:
			var text := Markings.direction_text(mark)
			if text.is_empty(): continue
			var align := str(mark.get("align", "left"))
			var font := _symbols.caption_font(get_theme_default_font(), text)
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
			x = maxf(_ink_left, x)
			y -= float(mark.get("offset_y", 0.0)) * _space
			if not below and mark.has("above_ending"):
				y = minf(y, _ending_y(_notation.spans[mark.above_ending]) - 0.5 * _space)
			if not below: y -= (lines.size() - 1) * line_height
			if kind in ["text", "marker", "rehearsal", "jump", "circled_string"]:
				var key := Vector2i(roundi(float(mark.beat) * 1000000.0), int(below))
				var band: Array = caption_bands.get(key, [])
				var interval := Vector2(x, x + width)
				for existing: Dictionary in band:
					if interval.x >= existing.right or interval.y <= existing.left: continue
					if y + (lines.size() - 1) * line_height + line_height <= existing.top or y >= existing.bottom + line_height: continue
					if below: y = maxf(y, float(existing.bottom) + line_height)
					else: y = minf(y, float(existing.top) - lines.size() * line_height)
				band.append({"left": interval.x, "right": interval.y, "top": y, "bottom": y + (lines.size() - 1) * line_height})
				caption_bands[key] = band
			for line: String in lines:
				_caption(line, Vector2(x, y), _ink_color, 1.5 if kind == "chord" else 1.0)
				y += line_height
	if _span_order.is_empty(): return
	var leftmost := minf(_curve_beat_bounds.x, _left_beat - 0.0001)
	var rightmost := maxf(_curve_beat_bounds.y, _right_beat + 0.0001)
	var visible_spans := PackedInt32Array()
	for i in range(_span_end_prefix.bsearch(leftmost, true), _span_order.size()):
		var index := _span_order[i]
		var span := _notation.spans[index]
		if float(span.beat) > rightmost: break
		if float(span.end_beat) >= leftmost: visible_spans.append(index)
	# Keep authored layering for intersecting curves and technique marks.
	visible_spans.sort()
	for index in visible_spans:
		var span := _notation.spans[index]
		var kind := str(span.get("kind", ""))
		if kind == "slur":
			if float(span.beat) <= _curve_beat_bounds.y and float(span.end_beat) >= _curve_beat_bounds.x:
				_draw_slur(span)
			continue
		if float(span.beat) > _right_beat + 0.0001 or float(span.end_beat) < _left_beat - 0.0001: continue
		var left := maxf(_ink_left, _beat_x(float(span.beat)))
		var right := minf(_score_right, _beat_x(float(span.end_beat)))
		if right <= left: continue
		var below: bool = span.get("placement", "below" if kind in ["hairpin", "lyric_extend"] else "above") == "below"
		var y := clampf(_top + 5.8 * _space if below else _top - 2 * _space, 18, size.y - 8)
		if kind in Markings.RHYTHM_LINKS:
			Markings.draw_rhythm_link(_canvas, kind, _optional_rhythm_head(span.start),
				_optional_rhythm_head(span.end), _space, _ink_color, Vector2(_ink_left, _score_right))
		elif kind == "tuplet":
			var direction := 1.0 if below else -1.0
			if span.has("edge_step"):
				var edge := _step_y(float(span.edge_step))
				if span.get("line_shape", "") == "curved":
					edge = maxf(edge, _top + 4 * _space) if below else minf(edge, _top)
				y = edge + direction * (1.05 + int(span.get("level", 0)) * 1.5) * _space
			var ends := Vector2(_beat_x(float(span.beat)), _beat_x(float(span.end_beat))) + Vector2.ONE * _space * 0.5
			Markings.draw_tuplet(_canvas, span, ends, y, _space, get_theme_default_font(),
				roundi(clampf(_space * 0.83, 10, 18)), _ink_color, Vector2(_ink_left, _score_right),
				not span.get("continued_before", false), not span.get("continued_after", false))
		elif kind == "hairpin":
			var diminuendo: bool = span.get("direction", "crescendo") == "diminuendo"
			for direction in [-1.0, 1.0]:
				_canvas.draw_line(Vector2(left, y + (direction * _space * 0.32 if diminuendo else 0)), Vector2(right, y + (0 if diminuendo else direction * _space * 0.32)), Color(_ink_color, 0.7), 1.0, true)
		elif kind == "ending":
			y = _ending_y(span)
			var ink := Color(_ink_color, 0.8)
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), ink, 1.0, true)
			if not span.get("continued_before", false) and _beat_x(float(span.beat)) >= _ink_left:
				_canvas.draw_line(Vector2(left, y), Vector2(left, y + _space), ink, 1.0, true)
				_caption(str(span.get("text", "")), Vector2(left + 4, y + _space * 0.9), _ink_color)
			if span.get("closed", true) and not span.get("continued_after", false) and _beat_x(float(span.end_beat)) <= _score_right:
				_canvas.draw_line(Vector2(right, y), Vector2(right, y + _space), ink, 1.0, true)
		elif kind == "lyric_extend":
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), Color(_ink_color, 0.65), 1.0, true)
		elif kind == "bracket":
			if below: y = maxf(y, lowest_ink + _space * 2.2)
			var tint := Color(_ink_color, 0.8)
			_canvas.draw_line(Vector2(left, y), Vector2(right, y), tint, 1.0, true)
			for edge in ["start", "end"]:
				var hook := str(span.get(edge + "_hook", "none"))
				var x := left if edge == "start" else right
				var original := _beat_x(float(span.beat if edge == "start" else span.end_beat))
				if hook in ["up", "down"] and is_equal_approx(x, original) and not span.get("continued_before" if edge == "start" else "continued_after", false):
					_canvas.draw_line(Vector2(x, y), Vector2(x, y + _space * (-0.5 if hook == "up" else 0.5)), tint, 1.0, true)


func _draw_slur(span: Dictionary) -> void:
	var below: bool = span.get("placement", "above") == "below"
	var direction := 1.0 if below else -1.0
	var y := clampf(_top + 5.8 * _space if below else _top - 2.0 * _space, 18.0, size.y - 8.0)
	var first := _slur_point(span.start, y, below)
	var last := _slur_point(span.end, y, below)
	var offset := Vector2(0, direction * _space * 0.6)
	_arc(first + offset, last + offset, direction * _space * 0.9, Color(_ink_color, 0.75))


func _slur_point(point: Dictionary, y: float, below: bool) -> Vector2:
	var beat := float(point.beat)
	var head := _written_link_head(point, beat)
	if head.is_empty(): return Vector2(_beat_x(beat), y)
	var pos: Vector2 = head.point
	var event: Dictionary = head.event
	var beam: Dictionary = event.get("shared_beam", {})
	var ordered: Array = event.ordered_staff_heads
	var up := _stem_points_up(event, ordered)
	if not beam.is_empty() and bool(beam.up) != below:
		pos.y = _shared_beam_y(beam)
	elif up != below and int(event.get("denominator", 4)) > 1 and Markings.head_has_stem(head.info):
		# Keep the endpoint stable as a chord moves out of the visible area.
		var base := 25 if _notation.clef == "bass" else 37
		var edge := _step_y(_staff_step(ordered.back() if up else ordered.front(), base))
		pos.y = _stem_tip(event, up, edge, 0.68 if _is_grace_event(event) else 1.0)
	return pos


func _written_link_head(point: Dictionary, beat: float) -> Dictionary:
	# The full written arc is independent of heads being inside the clip.
	var note_index := int(point.get("note_index", -1))
	if note_index < 0 and not point.has("written_beat"): return {}
	var nearest: Dictionary = {}
	var distance := INF
	for entry: Dictionary in _linked_heads.get(note_index, []):
		if is_same(entry.info, point):
			nearest = entry
			break
		var difference := absf(float(entry.info.written_beat) - beat)
		if difference < distance:
			nearest = entry
			distance = difference
	if nearest.is_empty(): return {}
	var info: Dictionary = nearest.info
	var event: Dictionary = nearest.event
	var anchor: Dictionary = _anchors.get(_anchor_key(info), {})
	if not anchor.is_empty() and is_same(anchor.info, info):
		return {"point": anchor.point, "width": anchor.head_width, "info": info, "event": event}
	var scale := 0.68 if _is_grace_event(event) else 1.0
	for head: Dictionary in _positioned_heads(event, _stem_points_up(event, event.ordered_staff_heads), scale):
		if is_same(head.info, info):
			head.event = event
			return head
	return {}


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
		_head(Vector2(_hit, _step_y(step)), _note_tint(int(state.string)), 0xE0A4)
	for state: Dictionary in highway._slide_states:
		if not state.get("has_pitch", false) or _now < int(state.origin_due_usec): continue
		var route: Dictionary = state.route
		var origin: Dictionary = route.origin
		var target: Dictionary = route.target
		var info: Dictionary = _notation.note_info(origin)
		var progress := clampf(float(state.progress), 0.0, 1.0)
		var x := lerpf(maxf(_hit, _beat_x(float(origin.beat))), maxf(_hit, _beat_x(float(target.beat))), progress)
		var step := _performed_step(info, lerpf(float(origin.midi), float(target.midi), progress), float(target.midi))
		_head(Vector2(x, _step_y(step)), _note_tint(int(state.string)), 0xE0A4)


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
		elif gesture == "pull_off": _head(Vector2(_hit, _step_y(float(info.step))), tint, 0xE0A4, LegatoImpact.hit_flex(age))
		if feedback.get("chord_member", false) or not highway.show_judgment_text: continue
		var grade := str(feedback.get("grade", ""))
		var grade_tint := JudgmentText.grade_color(grade, float(feedback.get("timing_ms", 0.0)))
		var font: Font = highway._judgment_font
		var text_size := roundi(clampf(_space * 1.0, 13, 23))
		var pop := 1.0 + 0.14 * exp(-float(maxi(0, age)) / 110000.0) * sin(float(maxi(0, age)) / 38000.0)
		JudgmentText.draw_text(_canvas, font, point, grade, roundi(text_size * pop), grade_tint,
			highway.judgment_style, -1.0, highway.judgment_contrast)


func _caption(text: String, point: Vector2, tint: Color, font_scale := 1.0) -> void:
	if text.is_empty() or point.x >= _score_right: return
	if _defer_captions:
		_caption_jobs.append({"text": text, "point": point, "tint": tint, "scale": font_scale})
		return
	var font: Font = _chord_font if font_scale > 1.0 else _symbols.caption_font(get_theme_default_font(), text)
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
	_canvas.draw_string(font, point, text, HORIZONTAL_ALIGNMENT_LEFT, _score_right - point.x, font_size, color)
