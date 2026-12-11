extends Control
## Standard chord box, with the low E string at the left.
var shape: Dictionary = {}:
	set(value):
		if shape == value: return
		shape = value
		update_minimum_size()
		queue_redraw()
var tuning := PackedStringArray(["E", "A", "D", "G", "B", "E"]):
	set(value):
		if tuning == value: return
		tuning = value
		update_minimum_size()
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED or what == NOTIFICATION_THEME_CHANGED:
		update_minimum_size()
		queue_redraw()


func _cell_size(font_size: int) -> float:
	# Five string intervals, plus half a cell at either end for the outer fingers.
	return clampf((size.x - _fret_gutter(font_size)) / 6.0, 0.0, font_size * 1.4)


func _fret_gutter(font_size: int) -> float:
	return ceilf(get_theme_font("font", "Label").get_string_size("88", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) + 4.0


func _get_minimum_size() -> Vector2:
	var font_size := get_theme_font_size("font_size", "ChordLabel")
	var font := get_theme_font("font", "Label")
	var line_height := font.get_height(font_size)
	var spacing := 0.0
	var previous_width := 0.0
	for caption in tuning:
		var caption_width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		spacing = maxf(spacing, (previous_width + caption_width) * 0.5 + 3.0)
		previous_width = caption_width
	var width := maxf(font_size * 5.5, 6.0 * spacing + _fret_gutter(font_size))
	return Vector2(ceilf(width), ceilf(2 * (line_height + 2) + _fret_rows() * _cell_size(font_size)))


func _fret_rows() -> int:
	if not shape.has("barres"): return 4
	var first := int(shape.get("start_fret", 1))
	var rows := 4
	for fret: int in shape.get("frets", []):
		rows = maxi(rows, fret - first + 1)
	return rows


func _barres() -> Array[Vector3i]:
	# Source diagrams carry exact barres. The dictionary provides only
	# per-string fingers, so keep its existing inference for those shapes.
	var spans: Array[Vector3i] = []
	if shape.has("barres"):
		for barre: Array in shape.barres:
			spans.append(Vector3i(int(barre[0]), 6 - int(barre[1]), 6 - int(barre[2])))
	else:
		for finger in range(1, 5):
			var start: int = shape.fingers.find(finger)
			var end: int = shape.fingers.rfind(finger)
			if start >= 0 and end != start:
				spans.append(Vector3i(int(shape.frets[start]), start, end))
	return spans


func _draw() -> void:
	if shape.is_empty(): return
	var font := get_theme_font("font", "Label")
	var ink := get_theme_color("font_color", "Label")
	var dot := get_theme_color("caret_color", "LineEdit")
	var digit := Color.BLACK if dot.get_luminance() > 0.4 else Color.WHITE
	var font_size := get_theme_font_size("font_size", "ChordLabel")
	var cell := _cell_size(font_size)
	var left := (size.x - cell * 5.0 + _fret_gutter(font_size)) * 0.5
	var header_row := font.get_height(font_size) + 2
	var top := 2 * header_row
	var radius := cell * 0.46
	var finger_size := mini(font_size, maxi(1, floori(cell * 1.12)))
	var first: int = shape.start_fret
	var unplayed := PackedInt32Array(shape.get("unplayed", []))
	var rows := _fret_rows()
	for row in range(rows + 1):
		var y := top + cell * row
		draw_line(Vector2(left, y), Vector2(left + cell * 5.0, y), ink, 4 if row == 0 and first == 1 else 1, true)
		if row == 0:
			var width := font.get_string_size(str(first), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			_centered(font, left - radius - 3 - width * 0.5, y + cell * 0.5, str(first), font_size, ink)
	for string in range(6):
		var x := left + cell * string
		draw_line(Vector2(x, top), Vector2(x, top + cell * rows), ink, 2.0 if string < 3 else 1.0, true)
		_centered(font, x, header_row * 0.5, tuning[string], font_size, ink)
		var fret: int = shape.frets[string]
		var muted: bool = unplayed.has(6 - string)
		if fret <= 0 or muted:
			var marker := "O" if fret == 0 and not muted else "X"
			_centered(font, x, header_row * 1.5, marker, font_size, ink)
	# Draw the bar before individual fingertips, including frets under a higher finger.
	for barre: Vector3i in _barres():
		var y := top + (barre.x - first + 0.5) * cell
		draw_line(Vector2(left + barre.y * cell, y), Vector2(left + barre.z * cell, y), dot, radius * 1.65, true)
	for string in range(6):
		var fret: int = shape.frets[string]
		if fret <= 0: continue
		var center := Vector2(left + string * cell, top + (fret - first + 0.5) * cell)
		draw_circle(center, radius, dot, true, -1, true)
		var finger: int = shape.fingers[string]
		if finger > 0 or not shape.has("barres"):
			_centered(font, center.x, center.y, str(finger), finger_size, digit)


func _centered(font: Font, x: float, y: float, value: String, font_size: int, color: Color) -> void:
	var baseline := y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	draw_string(font, Vector2(x - font_size, baseline).round(), value, HORIZONTAL_ALIGNMENT_CENTER, font_size * 2, font_size, color)
