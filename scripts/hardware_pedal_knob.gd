@tool
extends "res://scripts/effects_knob.gd"
## A fixed, lit cap, independent pointer and stationary normalized 0–10 scale.

@export var cap_texture: Texture2D:
	set(texture):
		cap_texture = texture
		_fit_cap()
		queue_redraw()
@export var pointer_color := Color("#ffe4a7"):
	set(color):
		pointer_color = color
		queue_redraw()
@export var handle: Texture2D
@export_range(0.1, 1.0) var handle_pivot_y := 0.64
@export var numbered_scale := true:
	set(v):
		numbered_scale = v
		_fit_cap()
		queue_redraw()
@export var scale_color := Color("#f7e8bf"):
	set(v):
		scale_color = v
		queue_redraw()


func _ready() -> void:
	super._ready()
	_fit_cap()


func _fit_cap() -> void:
	var cap := get_node_or_null("Cap") as TextureRect
	if cap == null: return
	if cap_texture != null: cap.texture = cap_texture
	var inset := 0.19 if numbered_scale else 0.04
	cap.anchor_left = inset
	cap.anchor_top = inset
	cap.anchor_right = 1.0 - inset
	cap.anchor_bottom = 1.0 - inset


func cap_radius() -> float:
	return minf(size.x, size.y) * (0.31 if numbered_scale else 0.46)


func _draw_scale(center: Vector2) -> void:
	if not numbered_scale: return
	var extent := minf(size.x, size.y)
	var font := get_theme_font("font", "Label")
	var font_size := clampi(roundi(extent * 0.15), 8, 15)
	var arc_color := scale_color
	arc_color.a *= 0.35
	draw_arc(center, extent * 0.355, PI * 0.75, PI * 2.25, 64, arc_color, 0.7, true)
	for i in 21:
		var direction := Vector2.from_angle(lerpf(PI * 0.75, PI * 2.25, float(i) / 20.0))
		var major := i % 4 == 0
		draw_line(center + direction * extent * 0.35,
			center + direction * extent * (0.39 if major else 0.375), scale_color, 1.0, true)
		if not major: continue
		var label := str(floori(i * 0.5))
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var baseline := center + direction * extent * 0.47
		baseline += Vector2(-width * 0.5, font.get_ascent(font_size) - font.get_height(font_size) * 0.5)
		draw_string(font, baseline, label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, scale_color)


func _draw() -> void:
	var center := size * 0.5
	var radius := cap_radius()
	_draw_scale(center)
	var angle := lerpf(PI * 0.75, PI * 2.25, ratio)
	if handle:
		var h := radius * 0.91 / handle_pivot_y
		var w := h * handle.get_width() / handle.get_height()
		draw_set_transform(center, angle + PI * 0.5)
		draw_texture_rect(handle, Rect2(-w * 0.5, -h * handle_pivot_y, w, h), false)
		draw_set_transform(Vector2.ZERO)
	else:
		var direction := Vector2.from_angle(angle)
		draw_line(center + direction * radius * 0.52, center + direction * radius * 0.86, pointer_color, 2.4, true)
	if UISelection.is_selected(self):
		draw_arc(center, radius + 1.5, 0, TAU, 56, Color("#f3cc80"), 1.5, true)
