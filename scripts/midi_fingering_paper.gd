@tool
extends "res://scripts/score_paper.gd"
## Adds note selection and editing targets to the paper used by the song preview.

signal note_selected(index: int)
signal fingering_selected(string_index: int, fret: int)

const SELECTED := Color("#12678e")
const SELECTED_FILL := Color("#dbeef4")
const ALTERNATIVE := Color("#777166")
const STAFF_HEAD := 1
const TAB_HEAD := 2
const MOVE_GRID := 1.0 / 16.0

@export var selection_enabled := true
@export var select_on_press := true

var _selected_note := -1
var _selected_heads: Dictionary = {}
var _selected_rest := Vector2i(-1, -1)
var _selected_rest_voice := -1
var marked_bars: Array[int] = []
var _selected_span := Vector2(-1.0, -1.0)
var _choices: Array[Dictionary] = []
var _restricted_heads: Dictionary = {}
var _restrict_heads := false
var _note_hits: Array[Dictionary] = []
var _rest_hits: Array[Dictionary] = []
var _choice_hits: Array[Dictionary] = []
var _hovered_choice := Rect2()
var _hover_frame: ReferenceRect
var _pointer_viewport := Vector2.INF
var _entry_cursor: Node2D
var _entry_duration := 0.0
var _entry_voice := -1
var _entry_rhythm := Vector3i(4, 0, 0)
var _moving_origin := {}
var _keyboard_target := {}
var _cursor_kind := STAFF_HEAD
var _staff_top_from_cursor := 0.0
var _editor_surface_enabled := false
var _surface_bars: Dictionary = {}


func _ready() -> void:
	super()
	# Keep pointer movement on a small overlay. Redrawing every staff of a
	# dense score just to highlight a note would interrupt editing and playback.
	_hover_frame = ReferenceRect.new()
	_hover_frame.editor_only = false
	_hover_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_frame.border_color = Color(SELECTED, 0.78)
	_hover_frame.border_width = 1.25
	_hover_frame.hide()
	add_child(_hover_frame)
	_entry_cursor = Node2D.new()
	_entry_cursor.hide()
	_entry_cursor.draw.connect(_draw_entry_cursor)
	add_child(_entry_cursor)
	mouse_exited.connect(_clear_hover)


func set_selection_enabled(enabled: bool) -> void:
	if selection_enabled == enabled: return
	selection_enabled = enabled
	set_selection(-1, [])
	_clear_hover()


func set_editor_surface_enabled(enabled: bool) -> void:
	if _editor_surface_enabled == enabled: return
	_editor_surface_enabled = enabled
	if not enabled: _clear_hover()
	_surface_bars.clear()
	queue_redraw()


func set_entry_cursor(duration: float, origin: Dictionary) -> void:
	# Grace notes have no duration on the timeline. They still need a visible
	# cursor and a pitch target while lifted. This only sets the cursor glyph.
	if duration <= 0.0 and not origin.is_empty(): duration = 0.5
	if is_equal_approx(duration, _entry_duration) and origin == _moving_origin: return
	_entry_duration = duration
	_moving_origin = origin
	_keyboard_target.clear()
	if duration > 0.0: _entry_rhythm = Written.rhythm({"duration_beats": duration})
	if is_instance_valid(_entry_cursor): _entry_cursor.queue_redraw()
	queue_redraw()
	_refresh_pointer_feedback()


func set_entry_voice(voice: int) -> void:
	_entry_voice = voice


func set_visible_region(top: float, height: float) -> void:
	super(top, height)
	if _pointer_viewport.is_finite(): _refresh_pointer_feedback.call_deferred()


func set_track(song: Dictionary, track: Dictionary, changed: bool) -> void:
	if changed:
		_note_hits.clear()
		_choice_hits.clear()
		_surface_bars.clear()
	super(song, track, changed)


func set_selection(note_index: int, choices: Array[Dictionary]) -> void:
	_selected_note = note_index
	_selected_rest = Vector2i(-1, -1)
	_selected_span = Vector2(-1.0, -1.0)
	_choices = choices
	# The heads have not moved. Keep their hit areas available between the
	# first and second clicks, even if both arrive before the next draw.
	_choice_hits.clear()
	_hovered_choice = Rect2()
	queue_redraw()


func set_rest_selection(anchor: Vector2i, voice := -1) -> void:
	if _selected_rest == anchor and _selected_rest_voice == voice: return
	_selected_rest_voice = voice
	_selected_rest = anchor
	queue_redraw()


func set_selected_heads(heads: Dictionary) -> void:
	_selected_heads = heads
	queue_redraw()


func set_selection_span(span: Vector2) -> void:
	_selected_span = span
	queue_redraw()


func selection_contains_beat(beat: float) -> bool:
	return beat >= _selected_span.x - 0.00001 and beat < _selected_span.y - 0.00001


func rest_beat_at(point: Vector2, bar: int) -> float:
	for hit in _rest_hits:
		if hit.bar == bar and hit.rect.has_point(point): return hit.beat
	return -1.0


## A context click can be between the staves. Match the entry grid by its
## horizontal position, without requiring a target pitch or TAB string.
func context_beat_at(point: Vector2, bar: int) -> float:
	var rest := rest_beat_at(point, bar)
	if rest >= 0.0: return rest
	if not _surface_bars.has(bar): return 0.0
	var transform: Transform2D = _surface_bars[bar].transform
	return _beat_at_surface_x(bar, (transform.affine_inverse() * point).x - 4.0)


func selectable_head_at(position: Vector2) -> int:
	return _note_at(position)


func selection_hit(point: Vector2, nearest := false) -> Dictionary:
	var head := _note_hit_at(point, false)
	if not head.is_empty(): return head
	var bar := nearest_measure(point) if nearest else bar_at_position(point)
	if bar < 0: return {}
	var best := {}
	var distance := INF
	for targets: Array in [_rest_hits, _note_hits]:
		for hit: Dictionary in targets:
			if hit.bar != bar: continue
			if hit.rect.has_point(point): return hit
			if not nearest: continue
			# Prefer the same beat when crossing the gap between staff and TAB.
			var offset: Vector2 = hit.paper_position - point
			var rank := absf(offset.x) + absf(offset.y) * 0.03
			if rank < distance:
				distance = rank
				best = hit
	return best


## Dragging into a margin or a system break still selects up to the nearest
## visible measure, including the last bar of a page.
func nearest_measure(point: Vector2) -> int:
	var bar := bar_at_position(point)
	if bar >= 0: return bar
	var closest := INF
	for index: int in _surface_bars:
		var region := bar_region(index)
		var gap := point.distance_squared_to(point.clamp(region.position, region.end))
		if gap < closest:
			closest = gap
			bar = index
	return bar


func contains_selected_head(head: int) -> bool:
	return head >= 0 and (head == _selected_note or _selected_heads.has(head))


func restrict_selection_to(heads: Dictionary, restricted: bool) -> void:
	_restrict_heads = restricted
	_restricted_heads = heads
	_note_hits.clear()
	queue_redraw()


func adjacent_note(direction: int, by_measure := false) -> Dictionary:
	if not selection_enabled or direction == 0 or bars.is_empty(): return {}
	var step := 1 if direction > 0 else -1
	var origin := _selected_location()
	if origin.is_empty() and _selected_rest.x in range(bars.size()):
		origin = {"bar": _selected_rest.x, "column": Vector2i(_selected_rest.y, 0),
			"string": -1, "midi": -1, "staff": 0, "voice": 0}
	var start := int(origin.get("bar", 0 if step > 0 else bars.size() - 1))
	if by_measure and not origin.is_empty(): start += step
	var end := bars.size() if step > 0 else -1
	var onset_order := 1 if by_measure else step
	for bar_index in range(start, end, step):
		var best := _find_in_bar(bar_index, onset_order, origin)
		if not best.is_empty(): return best
	return {}


func first_note_in_bar(bar_index: int) -> Dictionary:
	if not selection_enabled or bar_index < 0 or bar_index >= bars.size(): return {}
	return _find_in_bar(bar_index, 1, {})


func _find_in_bar(bar_index: int, onset_order: int, origin: Dictionary) -> Dictionary:
	var best := {}
	var nearest := INF
	var best_rank := -1
	for event: Dictionary in bars[bar_index].events:
		var column := _column(event)
		if column.y < 0 or int(event.get("grace_type", 0)) > 0: continue
		var position := column.x * onset_order
		if bar_index == int(origin.get("bar", -1)) and position <= origin.column.x * onset_order: continue
		if position > nearest: continue
		for note: Dictionary in event.notes:
			if not _visible_head(note) or bool(note.get("tie_in", false)): continue
			var index := int(note.note_index)
			var rank := _navigation_rank(origin, event, note)
			if position == nearest and (rank < best_rank or (rank == best_rank and index >= int(best.index))): continue
			nearest = position
			best_rank = rank
			best = {"index": index, "bar": bar_index, "beat": float(event.beat)}
	return best


func adjacent_chord_tone(direction: int) -> Dictionary:
	if not selection_enabled or direction == 0: return {}
	var origin := _selected_location()
	if origin.is_empty(): return {}
	var step := 1 if direction > 0 else -1
	var level := _tone_level(origin.midi, origin.string)
	var best := {}
	var nearest := INF
	for event: Dictionary in bars[origin.bar].events:
		if int(event.get("staff", 0)) != int(origin.staff) or _column(event) != origin.column: continue
		for note: Dictionary in event.notes:
			if not _visible_head(note): continue
			var distance := (_tone_level(int(note.midi), int(note.get("string", -1))) - level) * step
			if distance <= 0 or distance >= nearest: continue
			nearest = distance
			best = {"index": int(note.note_index), "bar": int(origin.bar), "beat": float(event.beat)}
	return best


## Resolve on the current written projection, not the last saved song. Separate
## voices on the same staff keep independent note and chord previews.
func selected_pitches(whole_chord: bool) -> Array[int]:
	var pitches: Array[int] = []
	if _draft_instrument == "drums": return pitches
	var origin := _selected_location()
	if origin.is_empty(): return pitches
	if not whole_chord: return [int(origin.midi)]
	for event: Dictionary in bars[origin.bar].events:
		if int(event.get("staff", 0)) != origin.staff or event.voice != origin.voice or _column(event) != origin.column: continue
		for member: Dictionary in event.notes:
			if member.midi not in pitches: pitches.append(member.midi)
	return pitches


func _tone_level(midi: int, string: int) -> int:
	if not _show_staff: return string
	var tab_order := string + 1 if _show_tab and string >= 0 and string < _strings else 0
	return midi * (_strings + 1) + tab_order


func _selected_location() -> Dictionary:
	if _selected_note < 0: return {}
	for bar_index in bars.size():
		for event: Dictionary in bars[bar_index].events:
			for note: Dictionary in event.notes:
				if int(note.get("note_index", -1)) == _selected_note:
					return {"bar": bar_index, "column": _column(event), "string": int(note.get("string", -1)),
						"midi": int(note.midi), "staff": int(event.get("staff", 0)), "voice": int(event.voice)}
	return {}


func _navigation_rank(origin: Dictionary, event: Dictionary, note: Dictionary) -> int:
	if origin.is_empty(): return 0
	var rank := 0
	if _show_tab and int(origin.string) >= 0 and int(note.get("string", -1)) == int(origin.string): rank += 4
	if int(note.midi) == int(origin.midi): rank += 2
	if int(event.get("staff", 0)) == int(origin.staff) and int(event.voice) == int(origin.voice): rank += 1
	return rank


func _visible_head(note: Dictionary) -> int:
	var index := int(note.get("note_index", -1))
	if index < 0 or (_restrict_heads and not _restricted_heads.has(index)): return 0
	if Markings.head_on_middle_line(note, _rhythm_staff):
		return STAFF_HEAD if _editor_surface_enabled and _show_staff and note.written_notehead in ["slash", "diamond"] else 0
	var visible := 0
	if _show_staff and note.get("written_notehead", "") != "none": visible |= STAFF_HEAD
	var string := int(note.get("string", -1))
	if _show_tab and string >= 0 and string < _strings: visible |= TAB_HEAD
	return visible


func fingering_region(bar_index: int, beat: float) -> Rect2:
	var bar := bar_region(bar_index)
	if not bar.has_area(): return Rect2()
	var page := page_at(bar.position.y)
	for row: Dictionary in pages[page]:
		if bar_index < int(row.start) or bar_index >= int(row.end): continue
		var x := preview_cursor_x(bar_index, beat)
		var staff_top := float(row.y) + float(row.above)
		var top := page_top(page) + maxf(float(row.y), staff_top - 14.0) * sheet_scale
		var tab_bottom := staff_top + float(row.tab_y) + (_strings - 1) * TAB_SPACE
		var bottom := page_top(page) + (tab_bottom + 8.0) * sheet_scale
		return Rect2(x - 15.0 * sheet_scale, top, 30.0 * sheet_scale, bottom - top)
	return Rect2()


func _draw() -> void:
	_note_hits.clear()
	_rest_hits.clear()
	_choice_hits.clear()
	_surface_bars.clear()
	super()
	_refresh_pointer_feedback()


func editor_measure_at_viewport(origin: Vector2) -> int:
	if pages.is_empty(): return -1
	var point := origin / sheet_scale
	for page: int in range(page_at(origin.y), pages.size()):
		for row: Dictionary in pages[page]:
			var first := int(row.start)
			if _bar_regions[first].end.y <= point.y: continue
			for index: int in range(first, int(row.end)):
				if _bar_regions[index].end.x > point.x: return index
			return first
	return bars.size() - 1


## The playback line marks the exact attack. Selection and loop brackets
## belong in the preceding gap so they cannot cover the fret or notehead.
func _boundary_x(index: int, beat: float) -> float:
	var tick := roundi(beat * 960.0)
	var positions: Dictionary = _layouts[index].columns
	if not positions.has(Vector2i(tick, 0)): return _playhead_x(index, beat)
	var x := float(positions[Vector2i(tick, 0)]) + 4.0
	var previous := _playhead_start_x(index) + 4.0
	for column: Vector2i in positions:
		if column.y == 0 and column.x < tick: previous = maxf(previous, float(positions[column]) + 4.0)
	return maxf(x - 15.0, (x + previous) * 0.5)


func loop_boundary_x(index: int, beat: float) -> float:
	return page_origin(bar_page(index)).x + _boundary_x(index, beat) * sheet_scale


func _draw_selection_span(index: int, x: float, width: float, top: float, tab: float) -> void:
	var start := bar_start_beat(index)
	var length := float(bars[index].length_beats)
	var first := _selected_span.x - start
	var last := _selected_span.y - start
	if first >= length - 0.00001 or last <= 0.00001: return
	var left := x if first <= 0.00001 else _boundary_x(index, first)
	var right := x + width if last >= length - 0.00001 else _boundary_x(index, last)
	var upper := (top if _show_staff else tab) - SPACE * 1.5
	var lower := (tab + (_strings - 1) * TAB_SPACE if _show_tab else top + 4 * SPACE) + SPACE * 1.5
	if right > left: draw_rect(Rect2(left, upper, right - left, lower - upper), Color(SELECTED, 0.09))


func _draw_bar(index: int, x: float, width: float, top: float, tab: float, number_y: float,
		pending_ties: Dictionary, anchors: Dictionary, columns: Dictionary) -> void:
	if _editor_surface_enabled and selection_enabled:
		if marked_bars.has(index):
			var upper := (top if _show_staff else tab) - SPACE * 1.65
			var lower := (tab + (_strings - 1) * TAB_SPACE if _show_tab else top + 4 * SPACE) + SPACE * 1.65
			var area := Rect2(x + 1.0, upper, width - 2.0, lower - upper)
			draw_rect(area, Color(SELECTED, 0.14))
			draw_rect(area, Color(SELECTED, 0.85), false, 1.6, true)
		elif marked_bars.is_empty() and _selected_span.x >= 0.0:
			_draw_selection_span(index, x, width, top, tab)
	if _editor_surface_enabled and selection_enabled and _entry_duration > 0.0 and _moving_origin.is_empty():
		_draw_entry_grid(index, top, tab)
	super(index, x, width, top, tab, number_y, pending_ties, anchors, columns)
	if not selection_enabled: return
	if _editor_surface_enabled:
		var header: Dictionary = _layouts[index].header
		_surface_bars[index] = {"left": x + float(header.inset), "right": x + width,
			"staff_y": top, "tab_y": tab, "transform": _page_transform}
	var mark_beat := _selected_rest.x == index
	for event: Dictionary in bars[index].events:
		if _editor_surface_enabled and _show_staff and event.notes.is_empty() and columns[index].has(_column(event)):
			var rest_x := float(columns[index][_column(event)])
			var rest_y := top + ((1.0 if event.voice == 0 else 3.0) if _layouts[index].voices.size() > 1 else 2.0) * SPACE
			if event.duration_beats >= bars[index].length_beats and not bars[index].get("pickup", false):
				rest_x = (x + float(_layouts[index].header.inset) + x + width) * 0.5
				rest_y -= SPACE
			var center := Vector2(rest_x + 3.0, rest_y)
			var active: bool = _entry_voice >= 0 and event.voice == _entry_voice
			if active:
				_rest_hits.append({"head": -1, "bar": index, "beat": event.beat, "paper_position": _page_transform * center,
					"rect": _page_transform * Rect2(center - Vector2(7, 10), Vector2(14, 20))})
			var beat := bar_start_beat(index) + float(event.beat)
			var in_range := active and selection_contains_beat(beat)
			if in_range or (_selected_rest == Vector2i(index, _column(event).x) and (_selected_rest_voice < 0 or event.voice == _selected_rest_voice)):
				mark_beat = false
				draw_arc(center, 9.0, 0, TAU, 24, SELECTED, 1.2, true)
		for note: Dictionary in event.notes:
			var visible := _visible_head(note)
			if not visible: continue
			var note_index := int(note.note_index)
			var anchor: Dictionary = anchors.get(note_index, {})
			if anchor.is_empty() or int(anchor.bar) != index: continue
			var staff_center := Vector2(float(anchor.x), float(anchor.staff_y))
			var tab_center := Vector2(float(anchor.x), float(anchor.y))
			if visible & STAFF_HEAD: _register_note_hit(index, event, note, staff_center, STAFF_HEAD)
			if visible & TAB_HEAD: _register_note_hit(index, event, note, tab_center, TAB_HEAD)
			if note_index != _selected_note and not _selected_heads.has(note_index): continue
			if visible & STAFF_HEAD: draw_arc(staff_center, 8, 0, TAU, 24, SELECTED, 1.2, true)
			if visible & TAB_HEAD:
				if _choices.is_empty() or note_index != _selected_note: draw_rect(Rect2(tab_center - Vector2(8, 7), Vector2(16, 14)), SELECTED, false, 1.0)
				else: _draw_fingering_choices(note, tab_center.x, tab)
	if mark_beat and _editor_surface_enabled:
		var caret := _playhead_x(index, _selected_rest.y / 960.0) + 4.0
		var from_y := top if _show_staff else tab
		var to_y := tab + (_strings - 1) * TAB_SPACE if _show_tab else top + 4.0 * SPACE
		draw_line(Vector2(caret, from_y - 3.0), Vector2(caret, to_y + 3.0), Color(SELECTED, 0.78), 1.4, true)


func _draw_entry_grid(index: int, top: float, tab: float) -> void:
	var length := float(bars[index].length_beats)
	for tick in ceili(length / _entry_duration - 0.000001):
		var x := _playhead_x(index, tick * _entry_duration) + 4.0
		var ink := Color(SELECTED, 0.38)
		if _show_staff:
			draw_dashed_line(Vector2(x, top - SPACE), Vector2(x, top + 5 * SPACE), ink, 1.0, 2.5, true, true)
		if _show_tab:
			draw_dashed_line(Vector2(x, tab - 3), Vector2(x, tab + (_strings - 1) * TAB_SPACE + 3), ink, 1.0, 2.5, true, true)


func _register_note_hit(bar: int, event: Dictionary, note: Dictionary, center: Vector2, kind: int) -> void:
	var radius := Vector2(10, 6 if kind == STAFF_HEAD else 5)
	var hit := {"head": int(note.note_index), "kind": kind, "paper_position": _page_transform * center,
		"rect": _page_transform * Rect2(center - radius, radius * 2.0), "bar": bar,
		"beat": float(event.beat), "staff": int(event.get("staff", 0)), "voice": int(event.voice),
		"midi": int(note.midi), "string": int(note.get("string", -1)), "fret": int(note.get("fret", -1))}
	if _editor_surface_enabled and kind == STAFF_HEAD:
		if Markings.head_on_middle_line(note, _rhythm_staff): hit.rhythm_attack = true
		var pitch := _spelling(note, Written.key_at(bars[bar], hit.beat))
		if bool(note.tie_in): pitch = _tied_spellings.get(hit.head, pitch)
		hit.duration_beats = float(event.duration_beats)
		hit.staff_step = pitch.x
		hit.written_step = posmod(pitch.x, 7)
		hit.written_alter = pitch.y
	_note_hits.append(hit)


func context_position() -> Vector2:
	if not marked_bars.is_empty(): return bar_region(marked_bars[0]).get_center()
	for hit: Dictionary in _note_hits:
		if hit.head == _selected_note: return hit.paper_position
	for hit: Dictionary in _rest_hits:
		if hit.bar == _selected_rest.x and roundi(hit.beat * 960) == _selected_rest.y: return hit.paper_position
	return Vector2.INF


func selected_tab_position() -> Vector2:
	for hit: Dictionary in _note_hits:
		if hit.head == _selected_note and hit.kind == TAB_HEAD:
			return hit.paper_position
	return Vector2.INF


func editor_fingering_context(head: int) -> Dictionary:
	for hit: Dictionary in _note_hits:
		if int(hit.head) != head: continue
		var blocked := {}
		for event: Dictionary in bars[int(hit.bar)].events:
			if not is_equal_approx(float(event.beat), float(hit.beat)): continue
			for note: Dictionary in event.notes:
				if int(note.note_index) != head:
					blocked[int(note.get("string", -1))] = true
		return {"midi": int(hit.midi), "string": int(hit.string), "blocked": blocked}
	return {}


func editor_surface_target_at(position: Vector2, placing: bool) -> Dictionary:
	if not _editor_surface_enabled or not selection_enabled: return {}
	if placing and not _keyboard_target.is_empty():
		return _keyboard_target.duplicate() if _surface_bars.has(_keyboard_target.bar) else {}
	var hit := _note_hit_at(position, placing or _entry_duration > 0.0)
	if not hit.is_empty(): return hit.duplicate()
	if placing and not _moving_origin.is_empty():
		var vertical := _lifted_column_target(position)
		if not vertical.is_empty(): return vertical
	var index := bar_at_position(position)
	if not _surface_bars.has(index): return {}
	var surface: Dictionary = _surface_bars[index]
	var transform: Transform2D = surface.transform
	var point := transform.affine_inverse() * position
	var left := float(surface.left)
	if _entry_duration > 0.0: left -= SPACE * 0.5
	if point.x < left or point.x >= float(surface.right): return {}
	var beat := _beat_at_surface_x(index, point.x - 4.0)
	if _entry_duration > 0.0:
		var length := float(bars[index].length_beats)
		var rest := _tuplet_rest_at(index, point.x - 4.0)
		if not rest.is_empty():
			beat = float(rest.beat)
		elif _moving_origin.is_empty():
			# Anchor every bar at its own downbeat, including the bar after a pickup.
			var last := maxi(0, ceili(length / _entry_duration - 0.000001) - 1)
			beat = clampi(roundi(beat / _entry_duration), 0, last) * _entry_duration
		elif index == int(_moving_origin.bar) and absf(point.x - (_playhead_x(index, _moving_origin.beat) + 4.0)) < SPACE:
			# Changing pitch vertically must preserve even an off-grid source onset.
			beat = float(_moving_origin.beat)
		else:
			beat = snappedf(beat, MOVE_GRID)
			if beat >= length: return {}
		point.x = _playhead_x(index, beat) + 4.0
	var target := {"head": -1, "bar": index, "beat": beat, "string": -1, "fret": -1, "midi": -1,
		"staff": 0, "voice": 0, "kind": STAFF_HEAD, "paper_position": position}
	var tab_line := roundi((point.y - float(surface.tab_y)) / TAB_SPACE)
	if _show_tab and tab_line in range(_strings):
		target.kind = TAB_HEAD
		target.string = _strings - 1 - tab_line
		target.paper_position = transform * Vector2(point.x, float(surface.tab_y) + tab_line * TAB_SPACE)
		return target
	var staff_offset := point.y - float(surface.staff_y)
	if not _show_staff or _rhythm_staff or staff_offset < -4.0 * SPACE or staff_offset > 8.0 * SPACE: return {}
	var step := roundi((_note_y(0) - staff_offset) / (SPACE * 0.5))
	_assign_staff_pitch(target, step)
	target.paper_position = transform * Vector2(point.x, float(surface.staff_y) + _note_y(int(target.staff_step)))
	return target


## Accidentals, seconds and grace notes can push a printed head away from
## the beat's nominal x, including to the left of the first beat of a bar.
func _lifted_column_target(position: Vector2) -> Dictionary:
	for head: Dictionary in _note_hits:
		if head.kind != STAFF_HEAD or head.head != _moving_origin.head or head.bar != _moving_origin.bar: continue
		var offset: Vector2 = position - head.paper_position
		var spacing := SPACE * sheet_scale
		if absf(offset.x) > spacing * 0.55 or absf(offset.y) > 6.0 * spacing: return {}
		var steps := roundi(-offset.y / (0.5 * spacing))
		var target := head.duplicate()
		_assign_staff_pitch(target, int(head.staff_step) + steps)
		target.paper_position = head.paper_position - Vector2(0, steps * spacing * 0.5)
		return target
	return {}


func _tuplet_rest_at(bar: int, x: float) -> Dictionary:
	if _entry_voice < 0: return {}
	var nearest := SPACE * 0.55
	var selected := {}
	for event: Dictionary in bars[bar].events:
		if int(event.voice) != _entry_voice or not event.notes.is_empty() or not event.has("tuplet_numerator"): continue
		var distance := absf(_playhead_x(bar, float(event.beat)) - x)
		if distance >= nearest: continue
		nearest = distance
		selected = event
	return selected


func _assign_staff_pitch(target: Dictionary, step: int) -> void:
	if _draft_instrument == "drums":
		var midi := DrumNotation.drum_at_staff_step(step, int(_moving_origin.get("midi", -1)))
		var drum_step := DrumNotation.drum_staff_step(midi)
		target.merge({"midi": midi, "staff_step": drum_step, "written_step": posmod(drum_step, 7), "written_alter": 0}, true)
		return
	var letter := posmod(step, 7)
	var alter := _alter_at_surface_beat(target.bar, target.beat, step)
	var written := floori(step / 7.0) * 12 + int(NATURAL_PITCHES[letter]) + alter
	var transpose := -12 * _staff_octave_offset
	if _moving_origin.has("staff_step"):
		var source_step := int(_moving_origin.staff_step)
		var source_written := floori(source_step / 7.0) * 12 + int(NATURAL_PITCHES[posmod(source_step, 7)]) + int(_moving_origin.written_alter)
		transpose = int(_moving_origin.midi) - source_written
	target.merge({"midi": written + transpose, "staff_step": step, "written_step": letter, "written_alter": alter}, true)


func adjacent_lifted_pitch(direction: int) -> Dictionary:
	if not _moving_origin.has("staff_step") or int(_moving_origin.bar) not in range(bars.size()): return {}
	var target := _moving_origin.duplicate()
	var step := int(target.staff_step) + direction
	_assign_staff_pitch(target, step)
	target.kind = STAFF_HEAD
	if _surface_bars.has(target.bar):
		var surface: Dictionary = _surface_bars[target.bar]
		target.paper_position = surface.transform * Vector2(_playhead_x(target.bar, target.beat) + 4.0, surface.staff_y + _note_y(int(target.staff_step)))
	return target


func pin_keyboard_target(target: Dictionary) -> void:
	_keyboard_target = target.duplicate()
	if not _surface_bars.has(target.bar): return # Geometry is rebuilt on the next draw.
	_show_entry_cursor(target)
	_entry_cursor.show()
	_hover_frame.hide()


func _beat_at_surface_x(index: int, x: float) -> float:
	var start_x := _playhead_start_x(index)
	var end_beat := float(bars[index].length_beats)
	if x <= start_x or end_beat <= 0.0: return 0.0
	var end_tick := roundi(end_beat * 960.0)
	var positions: Dictionary = _layouts[index].columns
	var previous_beat := 0.0
	var previous_x := start_x
	for column: Vector2i in positions:
		if column.y != 0 or column.x <= 0 or column.x > end_tick: continue
		var next_x := float(positions[column])
		var next_beat := float(column.x) / 960.0
		if x <= next_x and next_x > previous_x:
			return minf(remap(x, previous_x, next_x, previous_beat, next_beat), end_beat - 1.0 / 960.0)
		previous_x = next_x
		previous_beat = next_beat
	return maxf(0.0, end_beat - 1.0 / 960.0)


func _alter_at_surface_beat(index: int, beat: float, step: int) -> int:
	var bar: Dictionary = bars[index]
	var key := Written.key_at(bar, beat)
	var alter := PitchSpelling.key_alter(posmod(step, 7), key)
	var key_start := 0.0
	for change: Dictionary in bar.get("key_changes", Written.NO_KEY_CHANGES):
		if float(change.beat) > beat: break
		key_start = float(change.beat)
	for event: Dictionary in bar.events:
		if float(event.beat) > beat + 0.0001: break
		if float(event.beat) < key_start: continue
		for note: Dictionary in event.notes:
			if bool(note.tie_in) or not bool(note.get("pitch_required", true)): continue
			if note.get("written_notehead", "") == "none" or Markings.head_on_middle_line(note, _rhythm_staff): continue
			var pitch := _spelling(note, key)
			if pitch.x == step: alter = pitch.y
	return alter


func _draw_fingering_choices(note: Dictionary, x: float, tab_top: float) -> void:
	for choice: Dictionary in _choices:
		var string_index := int(choice.string)
		var fret := int(choice.fret)
		var y := tab_top + (_strings - 1 - string_index) * TAB_SPACE
		var label := str(fret)
		var width := _fret_width(label)
		var current := string_index == int(note.get("string", -1)) and fret == int(note.get("fret", -1))
		var hit := _page_transform * Rect2(x - 10.0, y - 5.0, 20.0, 10.0)
		var highlighted := current or hit.is_equal_approx(_hovered_choice)
		var ink := Rect2(x - width / 2.0 - 2.0, y - 5.0, width + 4.0, 10.0)
		draw_rect(ink, SELECTED_FILL if highlighted else PAPER)
		_text(label, x - width / 2.0, y + 4.5, 12, -1, HORIZONTAL_ALIGNMENT_LEFT, SELECTED if highlighted else ALTERNATIVE)
		if not current:
			_choice_hits.append({"string": string_index, "fret": fret, "rect": hit})


func _gui_input(event: InputEvent) -> void:
	if not selection_enabled: return
	# Changing the system cursor during a button event can interrupt the
	# event bubbling to the score's ScrollContainer on macOS.
	if event is InputEventMouseMotion:
		if event.button_mask == 0 and Rect2(Vector2.ZERO, size).has_point(event.position):
			update_editor_pointer(event.position)
		else:
			_clear_hover()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Keyboard and remote input can place a click without a preceding motion.
		_keyboard_target.clear()
		_pointer_viewport = get_global_transform_with_canvas() * event.position
		_refresh_pointer_feedback.call_deferred()
	if not select_on_press or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed: return
	if activate_selection_at(event.position): accept_event()


func update_editor_pointer(point: Vector2) -> void:
	var viewport_point := get_global_transform_with_canvas() * point
	if _pointer_viewport.is_finite() and _pointer_viewport.is_equal_approx(viewport_point): return
	_keyboard_target.clear()
	_pointer_viewport = viewport_point
	_update_hover(point)


func _refresh_pointer_feedback() -> void:
	# Remote clicks can be delivered to this window with the OS pointer elsewhere.
	# A redraw or scroll must follow the point delivered with the last event.
	if _pointer_viewport.is_finite():
		_update_hover(get_global_transform_with_canvas().affine_inverse() * _pointer_viewport)


func _update_hover(point: Vector2) -> void:
	var moving := not _moving_origin.is_empty()
	var choice := {} if moving else _choice_at(point)
	var note := {}
	var show_entry := false
	if choice.is_empty():
		if _editor_surface_enabled and _entry_duration > 0.0:
			var target := editor_surface_target_at(point, moving)
			if not target.is_empty():
				if not moving and int(target.head) >= 0:
					note = target
				elif not moving or int(target.kind) == STAFF_HEAD:
					_show_entry_cursor(target)
					show_entry = true
		else:
			note = _note_hit_at(point, false)
	_entry_cursor.visible = show_entry
	_set_hovered_choice(choice.get("rect", Rect2()))
	if _entry_cursor.visible: mouse_default_cursor_shape = CURSOR_CROSS
	elif not choice.is_empty() or not note.is_empty(): mouse_default_cursor_shape = CURSOR_POINTING_HAND
	else: mouse_default_cursor_shape = CURSOR_ARROW
	_hover_frame.visible = not note.is_empty()
	if _hover_frame.visible:
		var rect: Rect2 = note.rect
		_hover_frame.position = rect.position
		_hover_frame.size = rect.size


func _clear_hover() -> void:
	_pointer_viewport = Vector2.INF
	_keyboard_target.clear()
	if is_instance_valid(_entry_cursor): _entry_cursor.hide()
	if is_instance_valid(_hover_frame): _hover_frame.hide()
	_set_hovered_choice(Rect2())
	mouse_default_cursor_shape = CURSOR_ARROW


func _show_entry_cursor(target: Dictionary) -> void:
	var surface: Dictionary = _surface_bars[target.bar]
	var transform: Transform2D = surface.transform
	var center: Vector2 = target.paper_position
	if not _keyboard_target.is_empty():
		center = transform * Vector2(_playhead_x(target.bar, target.beat) + 4.0, surface.staff_y + _note_y(target.staff_step))
	var top := float(surface.staff_y) - (transform.affine_inverse() * center).y
	if _cursor_kind != int(target.kind) or not is_equal_approx(_staff_top_from_cursor, top):
		_entry_cursor.queue_redraw()
	_staff_top_from_cursor = top
	_cursor_kind = int(target.kind)
	_entry_cursor.position = center
	_entry_cursor.scale = Vector2.ONE * sheet_scale


func _draw_entry_cursor() -> void:
	# Draw in the same staff-space units and notation face as the printed paper.
	var ink := Color("#167bc0")
	if _cursor_kind == TAB_HEAD:
		# The fret is chosen after clicking. Mark only the selected string and beat.
		var field := Rect2(-7.5, -6, 15, 12)
		_entry_cursor.draw_rect(field, Color(SELECTED, 0.15))
		_entry_cursor.draw_rect(field, ink, false, 1.25)
		return
	var top := _staff_top_from_cursor
	if not _moving_origin.is_empty():
		# Keep the lifted blue head distinct even over the printed black original.
		_entry_cursor.draw_circle(Vector2.ZERO, 7.5, Color(PAPER, 0.94), true, -1, true)
		_entry_cursor.draw_arc(Vector2.ZERO, 8.0, 0.0, TAU, 28, Color(ink, 0.60), 1.0, true)
	for ledger in range(1, 1 + floori(maxf(top, -top - 4.0 * SPACE) / SPACE)):
		var y := top - ledger * SPACE if top > 0.0 else top + (4 + ledger) * SPACE
		_entry_cursor.draw_line(Vector2(-7, y), Vector2(7, y), ink, 1.0, true)
	var glyph := 0xE1D2 # SMuFL's complete whole, half, quarter, ... notes.
	if _entry_rhythm.x > 1:
		var down := -top <= 2.0 * SPACE
		glyph += 2 * roundi(log(_entry_rhythm.x) / log(2.0)) - 1 + int(down)
	_entry_cursor.draw_char(MUSIC, Vector2(-4, 0), String.chr(glyph), MUSIC_SIZE, ink)
	var dot_y := -SPACE * 0.5 if is_zero_approx(fmod(top, SPACE)) else 0.0
	for dot in _entry_rhythm.y:
		_entry_cursor.draw_circle(Vector2(9 + dot * 3.5, dot_y), 1.3, ink, true, -1, true)
	if _entry_rhythm.z > 1:
		_entry_cursor.draw_string(get_theme_default_font(), Vector2(9, -7), str(_entry_rhythm.z),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 9, ink)


func activate_selection_at(position: Vector2) -> bool:
	if not selection_enabled: return false
	if activate_fingering_choice_at(position): return true
	var note_index := _note_at(position)
	if note_index < 0: return false
	note_selected.emit(note_index)
	return true


func activate_fingering_choice_at(position: Vector2) -> bool:
	var choice := _choice_at(position)
	if choice.is_empty() or not selection_enabled: return false
	fingering_selected.emit(choice.string, choice.fret)
	return true


func _set_hovered_choice(rect: Rect2) -> void:
	if rect.is_equal_approx(_hovered_choice): return
	_hovered_choice = rect
	queue_redraw()


func _choice_at(position: Vector2) -> Dictionary:
	for hit: Dictionary in _choice_hits:
		if hit.rect.has_point(position): return hit
	return {}


func _note_at(position: Vector2) -> int:
	return int(_note_hit_at(position, false).get("head", -1))


func _note_hit_at(position: Vector2, placing: bool) -> Dictionary:
	var nearest: Dictionary = {}
	var distance := INF
	for hit: Dictionary in _note_hits:
		if not hit.rect.has_point(position): continue
		var center: Vector2 = hit.paper_position
		# An adjacent staff position is only half a space away from an existing head.
		if placing and hit.kind == STAFF_HEAD and absf(center.y - position.y) > SPACE * sheet_scale * 0.25: continue
		var separation := center.distance_squared_to(position)
		if separation >= distance: continue
		nearest = hit
		distance = separation
	return nearest
