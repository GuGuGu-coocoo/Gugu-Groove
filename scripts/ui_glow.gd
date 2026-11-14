extends RefCounted
## Soft, warm edge light. Stable variation avoids a uniform glass-like rim.

static func draw(canvas: RID, points: PackedVector2Array, accent: Color, opacity: float = 1.0) -> void:
	if points.size() < 2 or opacity <= 0.0:
		return
	var samples := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		var divisions := maxi(1, int(ceil(points[i - 1].distance_to(points[i]) / 10.0)))
		for j in range(1, divisions + 1):
			samples.append(points[i - 1].lerp(points[i], float(j) / divisions))
	var warm := accent.lerp(Color(0.72, 0.11, 0.035), 0.68)
	for layer in [[24.0, 0.008], [20.0, 0.010], [16.0, 0.014], [13.0, 0.020], [10.0, 0.028], [7.0, 0.038], [5.0, 0.055], [3.0, 0.075]]:
		var width: float = layer[0]
		var tint := warm.lerp(accent, 1.0 - width / 27.0)
		var colors := PackedColorArray()
		for point in samples:
			var uneven := 0.72 + 0.16 * sin(point.x * 0.047 + point.y * 0.081) + 0.09 * sin(point.x * 0.137 - point.y * 0.063)
			colors.append(Color(tint, float(layer[1]) * opacity * uneven))
		RenderingServer.canvas_item_add_polyline(canvas, samples, colors, width, true)


static func badge_halo(canvas: RID, center: Vector2, radius: float, ember: Color, opacity: float, scale: float = 1.0) -> void:
	# The reference's luminous ring has a narrow orange-red fringe around its
	# gold core. Its falloff is much steeper than the broad frame reflection.
	var points := PackedVector2Array()
	for i in range(129):
		points.append(center + Vector2.from_angle(TAU * i / 128.0) * radius)
	var layers := [[22.0, 0.015], [17.0, 0.035], [13.0, 0.070], [10.0, 0.130], [8.0, 0.120], [6.0, 0.23], [4.5, 0.24], [3.0, 0.28]]
	for layer in layers:
		var colors := PackedColorArray()
		for i in range(points.size()):
			var angle := TAU * i / 128.0
			var reflection := 0.88 + 0.07 * sin(angle * 3.0 + 0.4) + 0.05 * sin(angle * 7.0 - 0.8)
			colors.append(Color(ember, float(layer[1]) * opacity * reflection))
		RenderingServer.canvas_item_add_polyline(canvas, points, colors, float(layer[0]) * scale, true)
