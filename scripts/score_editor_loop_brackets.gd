extends Control
## A written loop can be adjusted without selecting notes or seeking on every
## mouse move. The audition options own the live range until the user releases.

const Paper := preload("res://scripts/midi_fingering_paper.gd")
const Options := preload("res://scripts/score_editor_audition_options.gd")
const COLOR := Color("#825192")
const HIT_RADIUS := 14.0

var _corners := [Vector2.INF, Vector2.INF]
var _edge := -1
var _hover := -1
var _bounds := Vector2i(-1, -1)
var _trim := Vector2.ZERO
var _offset := Vector2.ZERO

@onready var _paper: Paper = get_parent()
@onready var _options: Options = %AuditionOptions
@onready var _scroll: ScrollContainer = %Scroll


func _ready() -> void:
	_options.loop_changed.connect(refresh)
	_paper.draw.connect(queue_redraw)
	_scroll.get_v_scroll_bar().value_changed.connect(queue_redraw.unbind(1))
	mouse_exited.connect(_set_hover.bind(-1))


func refresh() -> void:
	_edge = -1
	_bounds = _options.audition_range()
	_trim = _options.loop_trim
	visible = _bounds.x >= 0 and _bounds.y < _paper.bars.size()
	_set_hover(-1)
	queue_redraw()


func dragging() -> bool:
	return _edge >= 0


func _edge_at(point: Vector2) -> int:
	var start := point.distance_squared_to(_corners[0])
	var end := point.distance_squared_to(_corners[1])
	if minf(start, end) > HIT_RADIUS * HIT_RADIUS: return -1
	return 0 if start <= end else 1


func _has_point(point: Vector2) -> bool:
	# Leave the entire staff, including the colored vertical lines, available
	# to regular note selection. Only the small bottom handles catch the mouse.
	return _edge_at(point) >= 0


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not dragging(): _set_hover(_edge_at(event.position))


func _set_hover(edge: int) -> void:
	if _hover == edge: return
	_hover = edge
	queue_redraw()


func _get_tooltip(_point: Vector2) -> String:
	return tr("editor.audition.drag_loop")


func begin_drag(point: Vector2) -> bool:
	if not visible: return false
	_edge = _edge_at(point)
	if _edge < 0: return false
	_offset = point - _corners[_edge]
	queue_redraw()
	return true


func move_edge(point: Vector2) -> void:
	if not dragging(): return
	var target := point - _offset
	var bar := _paper.nearest_measure(target)
	if bar < 0: return
	# Stop at the last playable interval before the opposite end. The loops
	# use inclusive bars with a trim on each side, even over a system break.
	if _edge == 0 and bar > _bounds.y:
		bar = _bounds.y
		target.x = _paper.bar_region(bar).end.x
	elif _edge == 1 and bar < _bounds.x:
		bar = _bounds.x
		target.x = _paper.bar_region(bar).position.x
	var length := float(_paper.bars[bar].length_beats)
	var region := _paper.bar_region(bar)
	var remaining := length - _trim[1 - _edge] if bar == _bounds[1 - _edge] else length
	var trim := 0.0
	var distance := absf(target.x - (region.position.x if _edge == 0 else region.end.x))
	for event: Dictionary in _paper.bars[bar].events:
		if event.get("grace_before", 0) > 0: continue
		var beat := float(event.beat)
		if beat <= 0.0 or beat >= length: continue
		var candidate := beat if _edge == 0 else length - beat
		if candidate >= remaining - 0.00001: continue
		var gap := absf(_paper.loop_boundary_x(bar, beat) - target.x)
		if gap < distance:
			trim = candidate
			distance = gap
	# The shared barline belongs to the following bar for a start and to
	# the preceding bar for an end. Store both as zero trim.
	var adjacent := bar + (1 if _edge == 0 else -1)
	var far := region.end.x if _edge == 0 else region.position.x
	if bar != _bounds[1 - _edge] and absf(target.x - far) < distance:
		bar = adjacent
		trim = 0.0
	if _bounds[_edge] == bar and is_equal_approx(_trim[_edge], trim): return
	_bounds[_edge] = bar
	_trim[_edge] = trim
	queue_redraw()


func finish_drag(commit: bool) -> void:
	if not dragging(): return
	_edge = -1
	if commit and (_bounds != _options.audition_range() or not _trim.is_equal_approx(_options.loop_trim)):
		_options.toggle_selection(_bounds, _trim)
	else:
		refresh()


func _draw() -> void:
	_corners[0] = Vector2.INF
	_corners[1] = Vector2.INF
	if _bounds.x < 0 or _bounds.y >= _paper.bars.size() or _paper.pages.is_empty(): return
	# This overlay is independent of the playhead. Repaint visible systems
	# only when the viewport, layout or the loop itself changes.
	var width := clampf(1.8 * _paper.sheet_scale, 2.0, 4.0)
	var top := _scroll.scroll_vertical - _paper.position.y
	var first_page := _paper.page_at(top)
	var last_page := _paper.page_at(top + _scroll.size.y)
	for page in range(first_page, mini(last_page + 1, _paper.pages.size())):
		for row: Dictionary in _paper.pages[page]:
			var start := maxi(row.start, _bounds.x)
			var end := mini(row.end - 1, _bounds.y)
			if start > end: continue
			var area := _paper.bar_region(start).merge(_paper.bar_region(end))
			if start == _bounds.x and _trim.x > 0.0:
				var left := _paper.loop_boundary_x(start, _trim.x)
				area.size.x = area.end.x - left
				area.position.x = left
			if end == _bounds.y and _trim.y > 0.0:
				var beat := float(_paper.bars[end].length_beats) - _trim.y
				area.size.x = _paper.loop_boundary_x(end, beat) - area.position.x
			if area.size.x <= 0.0: continue
			area.size.y -= width * 2.0
			draw_rect(area, Color(COLOR, 0.065))
			draw_line(area.position, Vector2(area.end.x, area.position.y), Color(COLOR, 0.63), width * 0.6)
			if start == _bounds.x: _draw_end(area, 0, width)
			if end == _bounds.y: _draw_end(area, 1, width)


func _draw_end(area: Rect2, edge: int, width: float) -> void:
	var corner := Vector2(area.position.x if edge == 0 else area.end.x, area.end.y)
	_corners[edge] = corner
	var inward := Vector2.RIGHT if edge == 0 else Vector2.LEFT
	var active := edge == _edge or (not dragging() and edge == _hover)
	var color := COLOR.darkened(0.23) if active else COLOR
	var side := (13.0 if active else 10.0) * minf(width / 2.0, 1.3)
	var extent := minf(side, area.size.x * 0.48)
	draw_line(corner, Vector2(corner.x, area.position.y), color, width)
	draw_colored_polygon(PackedVector2Array([corner, corner + inward * extent, corner + Vector2.UP * side]), color)
