extends RefCounted
## PDF path sink for the same drawing calls used by the staff and TAB renderer.
const Glyphs = preload("res://scripts/score_editor_pdf_glyphs.gd")
const CIRCLE_HANDLE := 0.55228475

var glyphs := Glyphs.new()
var _commands := PackedStringArray()


func take_page() -> PackedByteArray:
	var commands := "".join(_commands).to_ascii_buffer()
	_commands.clear()
	return commands


func draw_line(start: Vector2, end: Vector2, color: Color, width := -1.0, _antialiased := false) -> void:
	_commands.append("%s %.4f w %s m %s l S\n" % [_paint(color, false), maxf(width, 0.5), _point(start), _point(end)])


func draw_polyline(points: PackedVector2Array, color: Color, width := -1.0, _antialiased := false) -> void:
	if points.size() < 2: return
	_commands.append("%s %.4f w %s m\n" % [_paint(color, false), maxf(width, 0.5), _point(points[0])])
	for i in range(1, points.size()): _commands.append("%s l\n" % _point(points[i]))
	_commands.append("S\n")


func draw_rect(rect: Rect2, color: Color, filled := true, width := -1.0, _antialiased := false) -> void:
	_commands.append("%s %.4f w %s %s re %s\n" % [_paint(color, filled), maxf(width, 0.5),
		_point(rect.position), _point(rect.size), "f" if filled else "S"])


func draw_circle(center: Vector2, radius: float, color: Color, filled := true, width := -1.0, _antialiased := false) -> void:
	var axes := [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP, Vector2.RIGHT]
	_commands.append("%s %.4f w %s m\n" % [_paint(color, filled), maxf(width, 0.5), _point(center + radius * Vector2.RIGHT)])
	for i in 4:
		var from: Vector2 = axes[i] * radius
		var to: Vector2 = axes[i + 1] * radius
		_commands.append("%s %s %s c\n" % [_point(center + from + CIRCLE_HANDLE * to),
			_point(center + to + CIRCLE_HANDLE * from), _point(center + to)])
	_commands.append("h f\n" if filled else "h S\n")


func draw_string(font: Font, pos: Vector2, value: String, align := HORIZONTAL_ALIGNMENT_LEFT,
		width := -1.0, size := 16, color := Color.BLACK) -> void:
	_commands.append(_paint(color, true) + "\n" + glyphs.text(font, pos, value, align, width, size))


func draw_char(font: Font, pos: Vector2, value: String, size: int, color: Color) -> void:
	draw_string(font, pos, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


static func _paint(color: Color, filled: bool) -> String:
	return "%.4f %.4f %.4f %s" % [color.r, color.g, color.b, "rg" if filled else "RG"]


static func _point(point: Vector2) -> String:
	return "%.4f %.4f" % [point.x, point.y]
