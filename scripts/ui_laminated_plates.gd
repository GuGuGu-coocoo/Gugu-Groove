extends Node2D
## Draw all six optical surfaces in one layer behind the real home buttons.

var _rows: Array = []
var _selection := PackedFloat32Array()
var _rising := PackedByteArray()
var _disabled: Array[bool] = []


func set_plates(rows: Array, selection: PackedFloat32Array, disabled: Array[bool], panel: Color, active: Color, accent: Color, line: Color) -> void:
	_rows = rows
	_rising.resize(rows.size())
	for i in rows.size():
		var previous := _selection[i] if i < _selection.size() else 0.0
		if selection[i] != previous:
			_rising[i] = int(selection[i] > previous)
	_selection = selection.duplicate()
	_disabled = disabled.duplicate()
	var glass := material as ShaderMaterial
	glass.set_shader_parameter("clear_tint", panel)
	glass.set_shader_parameter("selected_tint", active)
	glass.set_shader_parameter("edge_tint", accent)
	glass.set_shader_parameter("polished_edge", line)
	queue_redraw()


func _draw() -> void:
	for i in _rows.size():
		var row: Rect2 = _rows[i]
		var start := row.position - Vector2(8, 8)
		var end := row.end + Vector2(8, 8)
		var quad := PackedVector2Array([start, Vector2(end.x, start.y), end, Vector2(start.x, end.y)])
		var uv := PackedVector2Array()
		for point in quad:
			uv.append((point - row.position) / row.size)
		var state := Color(_selection[i], _rising[i], i / 5.0, 0.55 if _disabled[i] else 1.0)
		draw_polygon(quad, PackedColorArray([state]), uv)
