@tool
extends VBoxContainer
## A silent comparison with a single timeline and the real chart spacing map.

const Spacing = preload("res://scripts/performance_spacing.gd")
const NoteHighway = preload("res://scripts/note_highway.gd")
const SIXTEENTH_SECONDS := 0.12
const BAR_COUNT := 4
const SIXTEENTHS_PER_BAR := 16
const BAR_SECONDS := SIXTEENTHS_PER_BAR * SIXTEENTH_SECONDS
const LOOP_SECONDS := BAR_COUNT * BAR_SECONDS
const BASE_SPEED := 86.0
const BRICK_WIDTH := 17.0
const COLUMN_PADDING := 7.0
const REFERENCE_WIDTH := 380.0
const REDRAW_INTERVAL := 1.0 / 30.0
# Sixteenth offset, string index, and fret. Two bars of sixteenths
# between quarter-note bars make the change in spacing easy to follow.
const NOTES := [
	[0, 4, 3], [4, 3, 2], [8, 2, 0], [12, 1, 1],
	[16, 4, 0], [17, 4, 2], [18, 4, 3], [19, 3, 0],
	[20, 3, 2], [21, 3, 3], [22, 2, 0], [23, 2, 2],
	[24, 2, 4], [25, 1, 0], [26, 1, 1], [27, 1, 3],
	[28, 0, 0], [29, 0, 1], [30, 0, 3], [31, 0, 5],
	[32, 0, 3], [33, 0, 1], [34, 0, 0], [35, 1, 3],
	[36, 1, 1], [37, 1, 0], [38, 2, 4], [39, 2, 2],
	[40, 2, 0], [41, 3, 3], [42, 3, 2], [43, 3, 0],
	[44, 4, 3], [45, 4, 2], [46, 4, 0], [47, 5, 3],
	[48, 3, 2], [52, 3, 0], [56, 4, 3], [60, 4, 0],
]

@onready var _fixed: Control = %FixedHighway
@onready var _adaptive: Control = %AdaptiveHighway
var _curve = Spacing.new()
var _fixed_speed := BASE_SPEED
var _playhead := 1.35
var _redraw_age := 0.0
var _selected_mode := "fixed"


func _ready() -> void:
	var columns: Array[Dictionary] = []
	# Analyze adjacent copies as well, so the moving example wraps seamlessly.
	for cycle in range(-1, 3):
		for note in NOTES:
			columns.append({"seconds": cycle * LOOP_SECONDS + note[0] * SIXTEENTH_SECONDS,
				"left_px": 0.0, "right_px": BRICK_WIDTH})
	_curve.configure(columns, COLUMN_PADDING, BASE_SPEED)
	_fixed_speed = maxf(BASE_SPEED, Spacing.minimum_speed(columns, COLUMN_PADDING))
	_fixed.draw.connect(_draw_highway.bind(_fixed, false))
	_adaptive.draw.connect(_draw_highway.bind(_adaptive, true))
	_fixed.resized.connect(_queue_highways)
	_adaptive.resized.connect(_queue_highways)
	visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func set_selected_mode(mode: String) -> void:
	if _selected_mode == mode: return
	_selected_mode = mode
	if is_node_ready(): _queue_highways()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready(): _queue_highways()


func _sync_visibility() -> void:
	set_process(is_visible_in_tree() and not Engine.is_editor_hint())
	if is_visible_in_tree(): _queue_highways()


func _process(delta: float) -> void:
	_playhead = fposmod(_playhead + delta, LOOP_SECONDS)
	_redraw_age += delta
	if _redraw_age < REDRAW_INTERVAL: return
	_redraw_age = fmod(_redraw_age, REDRAW_INTERVAL)
	_queue_highways()


func _queue_highways() -> void:
	_fixed.queue_redraw()
	_adaptive.queue_redraw()


func _distance(seconds: float, adaptive: bool) -> float:
	return _curve.distance_at(seconds) if adaptive else seconds * _fixed_speed


func _draw_highway(canvas: Control, adaptive: bool) -> void:
	var area := Rect2(Vector2.ZERO, canvas.size)
	var accent := canvas.get_theme_color("caret_color", "LineEdit").lerp(Color.WHITE, 0.20)
	var ink := canvas.get_theme_color("font_color", "Label").lerp(Color.WHITE, 0.58)
	var selected := (_selected_mode == "adaptive") == adaptive
	canvas.draw_rect(area, Color("1c1415").lerp(accent.darkened(0.82), 0.24))
	var hit_x := 48.0
	var scale_x := clampf(canvas.size.x / REFERENCE_WIDTH, 0.8, 1.7)
	var scale_y := (canvas.size.y - 30.0) / 5.0
	var now_distance := _distance(_playhead, adaptive)
	var font := canvas.get_theme_font("font", "Label")
	for string_index in range(6):
		var y := 15.0 + string_index * scale_y
		canvas.draw_line(Vector2(10.0, y), Vector2(area.end.x - 10.0, y), Color(ink, 0.28), 1.0, true)
	# Bar lines show the same source beats in both views.
	for cycle in range(2):
		for bar in range(BAR_COUNT):
			var seconds := cycle * LOOP_SECONDS + bar * BAR_SECONDS
			var x := hit_x + (_distance(seconds, adaptive) - now_distance) * scale_x
			if x >= hit_x and x < area.end.x:
				canvas.draw_line(Vector2(x, 10.0), Vector2(x, area.end.y - 10.0), Color(ink, 0.19))
	var most_recent := -LOOP_SECONDS
	for cycle in range(2):
		for note in NOTES:
			var seconds: float = cycle * LOOP_SECONDS + note[0] * SIXTEENTH_SECONDS
			if seconds < _playhead:
				most_recent = seconds
				continue
			var x := hit_x + (_distance(seconds, adaptive) - now_distance) * scale_x
			if x >= area.end.x: break
			var string_index := int(note[1])
			var tint: Color = NoteHighway.COLORS[string_index]
			var brick := Rect2(x, 15.0 + string_index * scale_y - 6.0, BRICK_WIDTH * scale_x, 12.0)
			canvas.draw_rect(brick, tint.darkened(0.22))
			canvas.draw_line(brick.position, Vector2(brick.end.x, brick.position.y), tint.lightened(0.38), 1.0, true)
			var text := str(note[2])
			var text_x := brick.get_center().x - font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x * 0.5
			canvas.draw_string(font, Vector2(text_x, brick.end.y - 2.52), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("160f14"))
	var glow := 1.0 - clampf((_playhead - most_recent) / 0.16, 0.0, 1.0)
	canvas.draw_line(Vector2(hit_x, 7.0), Vector2(hit_x, area.end.y - 7.0), Color(accent, 0.18 + 0.25 * glow), 6.0, true)
	canvas.draw_line(Vector2(hit_x, 7.0), Vector2(hit_x, area.end.y - 7.0), Color(accent, 0.79 + 0.21 * glow), 1.6, true)
	canvas.draw_rect(area.grow(-0.5), Color(accent, 0.85 if selected else 0.28), false, 1.0)
