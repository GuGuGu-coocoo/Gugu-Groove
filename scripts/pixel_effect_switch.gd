@tool
extends "res://scripts/hardware_parts/switch.gd"
## The generated pixel part stays separate from the input state and focus feedback.


func _draw() -> void:
	if housing_texture == null: return
	var pixel := maxf(1, minf(size.x, size.y) / 20.0)
	var box := _fit(housing_texture, Rect2(Vector2.ZERO, size), 0.82)
	if is_pressed(): box.position.y += pixel
	draw_texture_rect(housing_texture, box, false)
	if UISelection.is_selected(self): draw_rect(box.grow(pixel), Color("#f8cc61"), false, pixel)
