@tool
extends TextureRect
@export var lit := false:
	set(value):
		lit = value
		queue_redraw()


func _draw() -> void:
	var unit := minf(size.x, size.y) / 10.0
	var center := size * 0.5
	draw_rect(Rect2(center - Vector2.ONE * 4 * unit, Vector2.ONE * 8 * unit), Color("#132136"))
	draw_rect(Rect2(center - Vector2.ONE * 3 * unit, Vector2.ONE * 6 * unit), Color("#6af0a1") if lit else Color("#294f49"))
	if lit: draw_rect(Rect2(center - Vector2.ONE * 2 * unit, Vector2.ONE * 2 * unit), Color("#d8ffd6"))
