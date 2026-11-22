extends Range
## Plain circular control; audio processing lives in the native monitor branch.
const UISelection = preload("res://scripts/ui_selection.gd")
var default_value := 0.0
var _dragging := false


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	UISelection.bind_pointer(self)
	value_changed.connect(func(_value: float): queue_redraw())


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if event.pressed:
				grab_focus()
				if event.double_click: value = default_value
			accept_event()
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			value += (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1) * maxf(step, (max_value - min_value) / 100.0)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var fine := 0.15 if event.shift_pressed else 1.0
		value -= event.relative.y * (max_value - min_value) / 140.0 * fine
		accept_event()
	elif event is InputEventKey and event.pressed:
		if event.keycode in [KEY_UP, KEY_RIGHT, KEY_DOWN, KEY_LEFT]:
			value += (1 if event.keycode in [KEY_UP, KEY_RIGHT] else -1) * maxf(step, (max_value - min_value) / 100.0)
			accept_event()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_RESIZED, NOTIFICATION_THEME_CHANGED, NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT]: queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.42
	var ink := get_theme_color("font_color", "Label")
	var fill := ink
	fill.a = 0.12
	draw_circle(center, radius, fill)
	draw_arc(center, radius, 0, TAU, 48, ink, 1.5, true)
	var angle := lerpf(PI * 0.75, PI * 2.25, ratio)
	draw_line(center + Vector2.from_angle(angle) * radius * 0.36, center + Vector2.from_angle(angle) * radius * 0.83, ink, 2.2, true)
	if UISelection.is_selected(self): draw_arc(center, radius + 3, 0, TAU, 48, ink, 1, true)
