@tool
extends "res://scripts/effects_knob.gd"
## Original pixel hardware; the live pointer follows the same Range as the inspector.
@export var scale_color := Color("#fff0cf")
@export var cap_texture: Texture2D:
	set(texture):
		cap_texture = texture
		queue_redraw()
const DIGITS := ["111101101101111", "010110010010111", "111001111100111", "111001111001111", "101101111001001", "111100111001111", "111100111101111", "111001001001001", "111101111101111", "111101111001111"]


func _draw() -> void:
	var unit := minf(size.x, size.y) / 64.0
	var center := size * 0.5
	for i in 11:
		var angle := lerpf(PI * 0.75, PI * 2.25, i / 10.0)
		var point := center + Vector2.from_angle(angle) * unit * 24
		draw_rect(Rect2(point.round(), Vector2.ONE * maxf(1, 2 * unit)), scale_color)
		if i % 2 == 0:
			var number := str(i)
			var origin := (center + Vector2.from_angle(angle) * unit * 29 - Vector2(number.length() * 2.0, 2.5) * unit).round()
			for digit in number.length(): _digit(int(number[digit]), origin + Vector2(digit * 4 * unit, 0), unit)
	if cap_texture != null:
		var extent := Vector2.ONE * unit * 38
		draw_texture_rect(cap_texture, Rect2(center - extent * 0.5, extent), false)
	var direction := Vector2.from_angle(lerpf(PI * 0.75, PI * 2.25, ratio))
	for i in range(5, 14, 2):
		var point := (center + direction * unit * i).round()
		draw_rect(Rect2(point, Vector2.ONE * maxf(2, 3 * unit)), Color("#f8cc61"))
	if UISelection.is_selected(self): draw_rect(Rect2(center - Vector2.ONE * 20 * unit, Vector2.ONE * 40 * unit), scale_color, false, maxf(1, unit))


func _digit(number: int, origin: Vector2, unit: float) -> void:
	var bits: String = DIGITS[number]
	for i in 15:
		# The 3-column bitmap needs an integer row index.
		@warning_ignore("integer_division")
		if bits[i] == "1": draw_rect(Rect2(origin + Vector2(i % 3, i / 3) * unit, Vector2.ONE * maxf(1, unit)), scale_color)
