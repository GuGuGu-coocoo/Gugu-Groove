extends RefCounted
## Short, local glass feedback for a hit on a charted hammer-on or pull-off.
## Center/extent are in the caller's canvas coordinates, for either view.

const SHATTER_USEC := 360000
const REBOUND_USEC := 500000
const CUT_POINTS := [
	Vector2(-0.46, -0.43), Vector2(-0.10, -0.50), Vector2(0.42, -0.46),
	Vector2(0.50, -0.21), Vector2(0.48, 0.37), Vector2(0.28, 0.47),
	Vector2(-0.22, 0.48), Vector2(-0.45, 0.37), Vector2(-0.50, -0.12),
	Vector2(-0.12, -0.08), Vector2(0.12, 0.17), Vector2(0.22, -0.19),
]
# Adjacent fragments share cut edges, so the first frame fits the notehead.
const SHARDS := [
	[0, 1, 9, 8], [1, 2, 11, 9], [2, 3, 11], [3, 4, 10, 11],
	[4, 5, 6, 10], [6, 7, 9, 10], [7, 8, 9], [9, 11, 10],
]


static func draw_shatter(canvas: Control, center: Vector2, extent: Vector2, tint: Color, age_usec: int) -> void:
	if age_usec < 0 or age_usec >= SHATTER_USEC: return
	var t := float(age_usec) / SHATTER_USEC
	var flight := 1.0 - pow(1.0 - t, 2.5)
	var opacity := 1.0 - smoothstep(0.33, 1.0, t)
	var pigment := Color.from_hsv(tint.h, minf(1.0, tint.s * 1.7), tint.v)
	var shine := pigment.lerp(Color.WHITE, 0.80)
	for i in SHARDS.size():
		var face: Array = SHARDS[i]
		var pivot := Vector2.ZERO
		for vertex: int in face:
			pivot += Vector2(CUT_POINTS[vertex])
		pivot /= float(face.size())
		var outward := (pivot - Vector2(-0.08, 0.06)).normalized()
		var distance := (0.53 + 0.09 * (i % 4)) * flight
		var translation := extent.y * (outward * distance + Vector2(0, 0.15 * t * t))
		var spin := flight * (0.35 if i % 2 == 0 else -0.52) * (1.0 + i * 0.11)
		var points := PackedVector2Array()
		var colors := PackedColorArray()
		for j in face.size():
			var local: Vector2 = CUT_POINTS[face[j]]
			var offset := ((local - pivot) * extent).rotated(spin) * (1.0 - 0.22 * t)
			points.append(center + pivot * extent + translation + offset)
			var tone := pigment.darkened(0.32) if j % 2 == 0 else pigment.lerp(Color.WHITE, 0.35)
			colors.append(Color(tone, opacity * (0.70 if j % 2 == 0 else 0.94)))
		canvas.draw_polygon(points, colors)
		canvas.draw_line(points[0], points[1], Color(shine, opacity * 0.98), 1.35, true)
		canvas.draw_line(points[1], points[2], Color(pigment, opacity * 0.80), 1.0, true)


static func hit_flex(age_usec: int) -> float:
	if age_usec <= 0 or age_usec >= REBOUND_USEC: return 0.0
	var t := age_usec / 1000000.0
	var settle := 1.0 - smoothstep(0.34, float(REBOUND_USEC) / 1000000.0, t)
	return -1.80 * sin(21.0 * t) * exp(-5.0 * t) * settle


static func _flex_u(x: float, width: float, height: float) -> float:
	return clampf(x / maxf(1.0, minf(width, 3.2 * height)), 0.0, 1.0)


static func flex_offset(flex: float, x: float, width: float, height: float) -> float:
	# Keep the number and the afterimage on the centreline of note_glass.gdshader.
	var u := _flex_u(x, width, height)
	var arm := 1.0 - u
	return height * 0.37 * flex * arm * arm * (1.0 - 2.4 * u)


static func draw_rebound(canvas: Control, center: Vector2, extent: Vector2, tint: Color, age_usec: int, draw_body: bool = true) -> void:
	if age_usec < 0 or age_usec >= REBOUND_USEC: return
	var seconds := age_usec / 1000000.0
	var flex := hit_flex(age_usec if draw_body else age_usec - 28000)
	var opacity := 1.0 - smoothstep(0.17, float(REBOUND_USEC) / 1000000.0, seconds)
	var pigment := Color.from_hsv(tint.h, minf(1.0, tint.s * 1.65), tint.v)
	var ice := pigment.lerp(Color.WHITE, 0.80)
	var upper := PackedVector2Array()
	var lower := PackedVector2Array()
	var radius := minf(extent.x * 0.40, extent.y * 0.33)
	# Use more samples round the shoulders, so their reflections curve smoothly.
	for i in 21:
		var u := (1.0 - cos(PI * float(i) / 20.0)) * 0.5
		var x := u * extent.x
		var corner := maxf(0.0, radius - minf(x, extent.x - x))
		var cap := radius - sqrt(maxf(0.0, radius * radius - corner * corner))
		var arm := 1.0 - _flex_u(x, extent.x, extent.y)
		var height := (extent.y * 0.5 - cap) * (1.0 + 0.34 * flex * arm)
		var lift := flex_offset(flex, x, extent.x, extent.y)
		var midpoint := center + Vector2(x - extent.x * 0.5, lift)
		upper.append(midpoint - Vector2(0, height))
		lower.append(midpoint + Vector2(0, height))
	if not draw_body:
		# The live glass already bends. Show only the recent position of its
		# moving shoulder, strongest while that edge is travelling fastest.
		var movement := absf(flex - hit_flex(age_usec))
		var trace := lower.slice(0, 4)
		trace.reverse()
		trace.append_array(upper.slice(0, 10))
		canvas.draw_polyline(trace, Color(ice, opacity * minf(0.35, movement * 0.55)), 1.4, true)
		return
	var outline := upper.duplicate()
	lower.reverse()
	outline.append_array(lower)
	var colors := PackedColorArray()
	for i in outline.size():
		var body := pigment.darkened(0.46) if i < upper.size() else pigment
		colors.append(Color(body, opacity * 0.75))
	canvas.draw_polygon(outline, colors)
	canvas.draw_polyline(upper, Color(ice, opacity), 1.65, true)
	canvas.draw_polyline(lower, Color(pigment.lightened(0.34), opacity * 0.75), 1.15, true)
	canvas.draw_line(upper[0], lower[-1], Color(ice, opacity * 0.7), 1.15, true)
