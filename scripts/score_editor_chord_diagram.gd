extends "res://scripts/chord_diagram.gd"
## A clickable chord box with the same string and fret geometry as the lab.

signal fret_changed(string: int, fret: int)
var enabled := true
var _hover := Vector2i(-1, -1)


func _ready() -> void:
	mouse_exited.connect(_set_hover.bind(Vector2i(-1, -1)))


func _set_hover(cell: Vector2i) -> void:
	if _hover == cell: return
	_hover = cell
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if cell.x >= 0 else CURSOR_ARROW
	queue_redraw()


func _hit(point: Vector2) -> Vector2i:
	var font_size := get_theme_font_size("font_size", "ChordLabel")
	var cell := _cell_size(font_size)
	if cell <= 0.0 or shape.is_empty() or not enabled: return Vector2i(-1, -1)
	var left := (size.x - cell * 5.0 + _fret_gutter(font_size)) * 0.5
	var string := roundi((point.x - left) / cell)
	var top := 2 * (get_theme_font("font", "Label").get_height(font_size) + 2)
	var row := -1 if point.y < top else floori((point.y - top) / cell)
	if string < 0 or string >= 6 or row >= _fret_rows(): return Vector2i(-1, -1)
	return Vector2i(string, row)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_set_hover(_hit(event.position))
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var cell := _hit(event.position)
		if cell.x < 0: return
		var fret := 0 if cell.y < 0 else int(shape.start_fret) + cell.y
		fret_changed.emit(cell.x, -1 if shape.frets[cell.x] == fret else fret)
		accept_event()


func _draw() -> void:
	super()
	if shape.is_empty() or _hover.x < 0 or not enabled: return
	var font_size := get_theme_font_size("font_size", "ChordLabel")
	var cell := _cell_size(font_size)
	var left := (size.x - cell * 5.0 + _fret_gutter(font_size)) * 0.5
	var header := get_theme_font("font", "Label").get_height(font_size) + 2
	var y := header * 1.5 if _hover.y < 0 else 2 * header + cell * (_hover.y + 0.5)
	var center := Vector2(left + cell * _hover.x, y)
	draw_arc(center, cell * 0.48, 0, TAU, 28, get_theme_color("caret_color", "LineEdit"), 2.0, true)
