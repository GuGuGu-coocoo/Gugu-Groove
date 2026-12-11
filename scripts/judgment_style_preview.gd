@tool
extends Control
## Preview the live judgment treatment over the current settings background.

const JudgmentText = preload("res://scripts/judgment_text.gd")
const EXAMPLES := [["PERFECT", 0.0], ["GOOD", -1.0], ["MISS", 0.0]]

@export var style_id := JudgmentText.DEFAULT_STYLE:
	set(value):
		style_id = JudgmentText.normalize_style(value)
		queue_redraw()
var contrast_color := JudgmentText.DARK_CONTRAST:
	set(value):
		if contrast_color == value: return
		contrast_color = value
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED or what == NOTIFICATION_THEME_CHANGED:
		queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	var font_size := mini(get_theme_font_size("font_size"), floori(size.y * 0.53))
	if font_size <= 0 or size.x <= 8.0: return
	var widest := font.get_string_size("PERFECT", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var slot := Vector2(size.x / EXAMPLES.size(), size.y)
	var stacked := slot.x - 4.0 < (widest + font_size * 1.32) * 0.8
	if stacked:
		# Keep all three grades in the same setting row on narrow layouts.
		slot = Vector2(size.x, size.y / EXAMPLES.size())
		font_size = maxi(1, mini(font_size, floori(slot.y * 0.74)))
		widest = font.get_string_size("PERFECT", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var fit := minf(1.0, (slot.x - 4.0) / (widest + font_size * 1.32))
	font_size = maxi(1, floori(font_size * fit))
	var baseline_y := (slot.y + font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	var step := Vector2(0.0, slot.y) if stacked else Vector2(slot.x, 0.0)
	for index in EXAMPLES.size():
		var caption: String = EXAMPLES[index][0]
		var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var point := Vector2((slot.x - width) * 0.5, baseline_y) + step * index
		JudgmentText.draw_text(self, font, point, caption, font_size,
			JudgmentText.grade_color(caption, EXAMPLES[index][1]), style_id, width, contrast_color)
