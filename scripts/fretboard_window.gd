extends RefCounted
## Owns pan and zoom for the left-hand viewport. Scheduled targets and slide
## cues are inputs from the live performance.

const DEFAULT_SPAN := 6.0
const MIN_SPAN := 4.0
const RESPONSE := 12.0
const HAND_LOOKAHEAD_USEC := 1500000
const TRANSITION_USEC := 250000
const SHRINK_DELAY_USEC := 450000

var start_fret := 0.0
var span := DEFAULT_SPAN
var goal_fret := 0.0
var goal_span := DEFAULT_SPAN
var chart_revision := -1
var _hand_range := Vector2i.ZERO
var _range_since := 0


static func lookahead_usec(session: GuitarFeelLab, now: int) -> int:
	# The hand can see an opening position before its first note enters the lane.
	var preparation := float(session.count_in_until - now) / 1000000.0
	var horizon := maxf(session.scroll_horizon_s, preparation + 1.0) if preparation > 0.0 else session.scroll_horizon_s
	return roundi(horizon * 1000000.0)


func update(session: GuitarFeelLab, focus: Array[Dictionary], slides: Array[Dictionary],
		visible_strings: Vector2i, delta: float) -> void:
	if session == null or not session.follow_active:
		chart_revision = -1
		start_fret = 0.0
		goal_fret = 0.0
		span = DEFAULT_SPAN
		goal_span = DEFAULT_SPAN
		return
	if session.paused: return
	var new_chart := chart_revision != session.chart_revision
	if new_chart:
		goal_fret = 0.0
		goal_span = DEFAULT_SPAN
		_hand_range = Vector2i.ZERO
	var pressed := Vector2i(1000, 0)
	for note: Dictionary in focus:
		var fret := int(note.fret)
		if fret > 0: pressed = Vector2i(mini(pressed.x, fret), maxi(pressed.y, fret))
	_update_goal(session, focus, slides, visible_strings, pressed, new_chart)
	if new_chart:
		chart_revision = session.chart_revision
		start_fret = goal_fret
		span = goal_span
	else:
		# Pan and zoom both reach 95% in about 250 ms, regardless of frame rate.
		var response := 1.0 - exp(-RESPONSE * maxf(0.0, delta))
		start_fret = lerpf(start_fret, goal_fret, response)
		span = lerpf(span, goal_span, response)
		if absf(start_fret - goal_fret) < 0.001: start_fret = goal_fret
		if absf(span - goal_span) < 0.001: span = goal_span
	if pressed.y > 0:
		# A sudden seek or a very wide grip must still show every active contact.
		span = maxf(span, pressed.y - pressed.x + 1.0)
		var first := maxf(0.0, pressed.y - span)
		var last := minf(pressed.x - 1.0, maxi(36, session.max_fret) - span)
		start_fret = clampf(start_fret, first, maxf(first, last))


func _update_goal(session: GuitarFeelLab, focus: Array[Dictionary], slides: Array[Dictionary],
		visible_strings: Vector2i, pressed: Vector2i, new_chart: bool) -> void:
	var highest := pressed.y
	var lowest := pressed.x
	var focus_due := -1
	for note: Dictionary in focus:
		focus_due = maxi(focus_due, int(note.due_usec))
	# A slide may need a wider window than an ordinary four-fret hand position.
	for state: Dictionary in slides:
		if not _visible_string(int(state.string), visible_strings): continue
		for endpoint: int in [state.from_fret, state.to_fret]:
			if endpoint > 0:
				highest = maxi(highest, endpoint)
				lowest = mini(lowest, endpoint)
		if focus_due < 0: focus_due = state.origin_due_usec
	var now := session.playhead_usec
	var visible_until := now + lookahead_usec(session, now)
	if not session.waiting_for_input:
		# Frame the next grip before it arrives. This lookahead never adds tiles.
		var transition_end := now + TRANSITION_USEC if highest > 0 else visible_until
		var next_due := -1
		for note: Dictionary in session.target_notes:
			var due := int(note.due_usec)
			if due <= now: continue
			if due > transition_end: break
			var fret := _scheduled_fret(note, now + 1, transition_end, visible_strings)
			if fret <= 0: continue
			if next_due < 0: next_due = due
			if pressed.y == 0 and due != next_due: break
			highest = maxi(highest, fret)
			lowest = mini(lowest, fret)
		if focus_due < 0: focus_due = next_due
	if highest == 0: return

	# Keep one hand position through a fast run without snapping to a distant jump.
	var near_until := focus_due + HAND_LOOKAHEAD_USEC
	var hand_span := maxi(highest - lowest, int(MIN_SPAN) - 1)
	var upcoming_position_change := false
	for note: Dictionary in session.target_notes:
		var fret := _scheduled_fret(note, focus_due, near_until, visible_strings)
		if fret <= 0: continue
		if maxi(highest, fret) - mini(lowest, fret) <= hand_span:
			lowest = mini(lowest, fret)
			highest = maxi(highest, fret)
		else:
			upcoming_position_change = true
	# Reserve normal width for the upcoming change while an older note is held.
	for note: Dictionary in session.target_notes:
		var fret := _scheduled_fret(note, focus_due, visible_until, visible_strings)
		if fret > 0 and (fret < lowest or fret > highest):
			upcoming_position_change = true
			break

	var hand_range := Vector2i(lowest, highest)
	if hand_range != _hand_range:
		_hand_range = hand_range
		_range_since = now
	var maximum_fret := maxi(36, session.max_fret)
	var desired_span := clampf(highest - lowest + 3.0, MIN_SPAN, maximum_fret)
	if upcoming_position_change: desired_span = maxf(desired_span, DEFAULT_SPAN)
	var shrink := desired_span < goal_span - 1.0 and now - _range_since >= SHRINK_DELAY_USEC
	if new_chart or desired_span > goal_span or shrink:
		goal_span = desired_span
	# Pan only as far as necessary. The nut or last fret can clip the padding.
	var minimum_start := clampf(highest - 0.5 + 0.65 - goal_span, 0.0, maximum_fret - goal_span)
	var maximum_start := clampf(lowest - 0.5 - 0.65, 0.0, maximum_fret - goal_span)
	if new_chart:
		goal_fret = clampf((lowest + highest) * 0.5 - 0.5 - desired_span * 0.5, 0.0, maximum_fret - desired_span)
	else:
		goal_fret = clampf(goal_fret, minimum_start, maximum_start)


static func _scheduled_fret(note: Dictionary, first: int, last: int, visible_strings: Vector2i) -> int:
	if not _visible_string(int(note.string), visible_strings): return 0
	var due := int(note.due_usec)
	return int(note.fret) if due >= first and due <= last else 0


static func _visible_string(index: int, visible_strings: Vector2i) -> bool:
	return index >= visible_strings.x and index < visible_strings.y
