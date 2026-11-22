@tool
extends BaseButton
## Each switch exposes BaseButton.toggled; adapt it to the effect parameter at the owner.

const UISelection = preload("res://scripts/ui_selection.gd")
enum Kind { LEVER, SLIDE, FOOT }
@export var kind: Kind = Kind.LEVER
@export var housing_texture: Texture2D
@export var moving_texture: Texture2D
@export var focus_color := Color("#e3d1aa")
var _slide_held := false
var _slide_began_on_thumb := false
var _slide_initial_state := false
var _slide_start_x := 0.0
var _slide_moved := false


func _ready() -> void:
	UISelection.bind_pointer(self)
	toggled.connect(func(_state: bool): queue_redraw())


func _notification(what: int) -> void:
	if what in [NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT]: queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if disabled: return
	if kind == Kind.SLIDE and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_slide_held = true
			_slide_moved = false
			_slide_initial_state = button_pressed
			_slide_start_x = event.position.x
			_slide_began_on_thumb = _slide_thumb().has_point(event.position)
		elif _slide_held:
			_slide_held = false
			_slide_moved = _slide_moved or absf(event.position.x - _slide_start_x) > 3.0
			button_pressed = (event.position.x >= size.x * 0.5) if _slide_moved or not _slide_began_on_thumb else not _slide_initial_state
		accept_event()
	elif kind == Kind.SLIDE and event is InputEventMouseMotion and _slide_held:
		_slide_moved = _slide_moved or absf(event.position.x - _slide_start_x) > 3.0
		if _slide_moved: button_pressed = event.position.x >= size.x * 0.5
		accept_event()
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_LEFT, KEY_RIGHT, KEY_DOWN, KEY_UP]:
		button_pressed = event.keycode in [KEY_RIGHT, KEY_UP]
		accept_event()


func _draw() -> void:
	if housing_texture == null: return
	var box := Rect2(Vector2.ZERO, size)
	var center := box.get_center()
	var short_side := minf(size.x, size.y)
	var housing: Rect2
	match kind:
		Kind.LEVER:
			housing = _fit(housing_texture, box, 0.73)
			draw_texture_rect(housing_texture, housing, false)
			if moving_texture:
				var length := short_side * 0.56
				var width := length * moving_texture.get_width() / moving_texture.get_height()
				draw_set_transform(center, PI if button_pressed else 0.0)
				draw_texture_rect(moving_texture, Rect2(-width * 0.5, -length * 0.13, width, length), false)
				draw_set_transform(Vector2.ZERO)
		Kind.SLIDE:
			housing = _fit(housing_texture, box, 0.91)
			draw_texture_rect(housing_texture, housing, false)
			if moving_texture:
				draw_texture_rect(moving_texture, _slide_thumb(), false)
		Kind.FOOT:
			housing = _fit(housing_texture, box, 0.68 if is_pressed() else 0.71)
			draw_texture_rect(housing_texture, housing, false)
	if UISelection.is_selected(self):
		draw_rect(housing.grow(4), focus_color, false, 1.25, true)


func _fit(part: Texture2D, box: Rect2, factor: float) -> Rect2:
	var texture_size := part.get_size()
	var scale_factor := minf(box.size.x / texture_size.x, box.size.y / texture_size.y) * factor
	var extent := texture_size * scale_factor
	return Rect2(box.get_center() - extent * 0.5, extent)


func _slide_thumb() -> Rect2:
	if housing_texture == null or moving_texture == null: return Rect2()
	var track := _fit(housing_texture, Rect2(Vector2.ZERO, size), 0.91)
	var height := track.size.y * 0.79
	var width := height * moving_texture.get_width() / moving_texture.get_height()
	var inset := track.size.x * 0.055
	var x := track.end.x - inset - width if button_pressed else track.position.x + inset
	return Rect2(x, track.get_center().y - height * 0.5, width, height)
