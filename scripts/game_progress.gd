extends ProgressBar
## Shared musical progress for normal practice and latency calibration.
## One painter owns the recessed track, fill, divisions and end fittings.


func _init() -> void:
	min_value = 0.0
	max_value = 1.0
	step = 0.0
	show_percentage = false
	custom_minimum_size = Vector2(480, 18)
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_theme_stylebox_override("background", StyleBoxEmpty.new())
	add_theme_stylebox_override("fill", StyleBoxEmpty.new())
	value_changed.connect(func(_value: float) -> void: queue_redraw())


func _notification(what: int) -> void:
	if what in [NOTIFICATION_THEME_CHANGED, NOTIFICATION_RESIZED]:
		queue_redraw()


func track_rect() -> Rect2:
	return Rect2(Vector2(9, (size.y - 10.0) * 0.5), Vector2(maxf(0.0, size.x - 18.0), 10))


func _ember_color(accent: Color) -> Color:
	return Color.from_hsv(fposmod(accent.h - 0.057, 1.0),
		minf(1.0, accent.s * 2.0), minf(1.0, accent.v * 1.10))


func _draw_completed_glow(lit: Rect2, accent: Color) -> void:
	# The selected string ring's pale core and ember fringe, with a brighter
	# leading edge. The completed tail keeps a quiet glow and never flickers.
	var ember := _ember_color(accent)
	var points := PackedVector2Array()
	var segments := maxi(1, ceili(lit.size.x / 8.0))
	for index in range(segments + 1):
		points.append(Vector2(lerpf(lit.position.x, lit.end.x, index / float(segments)), lit.get_center().y))
	var strength := minf(1.0, lit.size.x / 8.0) * accent.a
	for layer in [[24.0, 0.012], [20.0, 0.025], [16.0, 0.045], [12.0, 0.080], [10.0, 0.140], [8.0, 0.220]]:
		var colors := PackedColorArray()
		for point in points:
			var across := (point.x - lit.position.x) / lit.size.x
			var reflection := 0.96 + 0.03 * sin(across * PI * 3.0 + 0.4)
			var emission := lerpf(0.42, 1.0, across) * reflection
			colors.append(Color(ember, float(layer[1]) * strength * emission))
		draw_polyline_colors(points, colors, float(layer[0]), true)


func _draw_progress_head(lit: Rect2, accent: Color) -> void:
	var head := Vector2(maxf(lit.position.x, lit.end.x - 0.5), lit.get_center().y)
	var strength := smoothstep(0.0, 12.0, lit.size.x) * accent.a
	var ember := _ember_color(accent)
	var core := accent.lightened(0.65)
	# A small fixed star spreads beyond the leading edge; short initial fills
	# fade it in instead of producing a full-sized flash as playback starts.
	for layer in [[9.0, 0.008], [7.0, 0.015], [5.0, 0.030], [3.0, 0.070]]:
		draw_circle(head, float(layer[0]), Color(ember, float(layer[1]) * strength), true)
	for axis: Vector2 in [Vector2(12.0, 0), Vector2(0, 10.0)]:
		var points := PackedVector2Array([head - axis, head, head + axis])
		for layer in [[7.0, 0.020], [4.0, 0.055], [2.0, 0.120]]:
			draw_polyline_colors(points, PackedColorArray([Color(ember, 0), Color(ember, float(layer[1]) * strength), Color(ember, 0)]), float(layer[0]), true)
		var ray := axis * 0.75
		draw_polyline_colors(PackedVector2Array([head - ray, head, head + ray]),
			PackedColorArray([Color(core, 0), Color(core, 0.90 * strength), Color(core, 0)]), 1.0, true)
	for diagonal: Vector2 in [Vector2(3.5, 3.5), Vector2(3.5, -3.5)]:
		draw_polyline_colors(PackedVector2Array([head - diagonal, head, head + diagonal]),
			PackedColorArray([Color(core, 0), Color(core, 0.20 * strength), Color(core, 0)]), 0.75, true)
	draw_circle(head, 1.1, Color(core, 0.85 * strength), true)


func _draw() -> void:
	var track := track_rect()
	if track.size.x <= 0.0: return
	var accent := get_theme_color("caret_color", "LineEdit")
	var panel := get_theme_stylebox("panel", "PanelContainer")
	var background := Color(0.03, 0.025, 0.025, 0.9)
	if panel != null and panel.get("fill") is Color:
		background = Color(panel.get("fill")).darkened(0.16)
	background.a = maxf(background.a, 0.84)
	draw_rect(track, background)
	draw_rect(track, Color(accent, 0.42), false, 1.0)
	var inset := track.grow(-2.0)
	draw_rect(inset, Color(accent.darkened(0.88), 0.70))
	var width := inset.size.x * get_as_ratio()
	if width > 0.0:
		var lit := Rect2(inset.position, Vector2(width, inset.size.y))
		_draw_completed_glow(lit, accent)
		draw_polygon(PackedVector2Array([lit.position, Vector2(lit.end.x, lit.position.y), lit.end, Vector2(lit.position.x, lit.end.y)]),
			PackedColorArray([accent.darkened(0.12), accent.lightened(0.28), accent.lightened(0.06), accent.darkened(0.20)]))
		draw_polyline_colors(PackedVector2Array([lit.position + Vector2(0, 0.5), Vector2(lit.end.x, lit.position.y + 0.5)]),
			PackedColorArray([Color(accent.lightened(0.08), 0.45 * accent.a), Color(accent.lightened(0.45), 0.95 * accent.a)]), 1.0, true)
		_draw_progress_head(lit, accent)
	for index in range(1, 12):
		var x := lerpf(inset.position.x, inset.end.x, index / 12.0)
		var major := index % 3 == 0
		var length := 3.0 if major else 1.5
		draw_line(Vector2(x, track.position.y - length), Vector2(x, track.position.y - 0.5), Color(accent, 0.42 if major else 0.22), 1.0, true)
	for edge in [track.position.x, track.end.x]:
		var direction := -1.0 if edge == track.position.x else 1.0
		draw_line(Vector2(edge + direction * 3.0, track.position.y - 1.5), Vector2(edge + direction * 3.0, track.end.y + 1.5), Color(accent, 0.72), 1.0, true)
		draw_line(Vector2(edge + direction * 6.0, track.position.y + 1.0), Vector2(edge + direction * 6.0, track.end.y - 1.0), Color(accent, 0.32), 1.0, true)
