extends RefCounted
## The board keeps the written fret under the finger. Only a measured pitch
## moves its string sideways; chart playback alone never pulls the string.

const CURVE_STEPS := 16


static func contact_position(marker: Dictionary, state: Dictionary, max_displacement: float, direction: float) -> Vector2:
	var center: Vector2 = marker.center
	return center + Vector2(_displacement(state, max_displacement, direction), 0.0)


static func draw_board_string(canvas: Control, board: Rect2, string_x: float, marker: Dictionary, state: Dictionary,
		tint: Color, string_width: float, max_displacement: float, direction: float) -> void:
	var contact := contact_position(marker, state, max_displacement, direction)
	if not bool(marker.get("visible", false)): contact.x = string_x
	draw_board_contact(canvas, board, string_x, contact, float(marker.radius), tint, string_width)


static func draw_board_contact(canvas: Control, board: Rect2, string_x: float, contact: Vector2,
		marker_radius: float, tint: Color, string_width: float, span := INF) -> void:
	var top := Vector2(string_x, board.position.y)
	var bottom := Vector2(string_x, board.end.y)
	if is_equal_approx(contact.x, string_x):
		canvas.draw_line(top, bottom, Color(tint, 0.7), string_width, true)
		return
	var start := Vector2(string_x, maxf(top.y, contact.y - span))
	var end := Vector2(string_x, minf(bottom.y, contact.y + span))
	if start.y > top.y: canvas.draw_line(top, start, Color(tint, 0.7), string_width, true)
	if end.y < bottom.y: canvas.draw_line(end, bottom, Color(tint, 0.7), string_width, true)
	var points := _string_path(start, contact, end)
	var ice := tint.lerp(Color.WHITE, 0.72)
	# Keep the unbent lane visible without drawing a second bright string.
	canvas.draw_line(start, end, Color(tint, 0.12), maxf(0.8, string_width * 0.65), true)
	canvas.draw_polyline(points, Color(Color("151a24").lerp(tint, 0.12), 0.9), string_width + 1.8, true)
	canvas.draw_polyline(points, Color(tint, 0.94), string_width, true)
	var reflection := PackedVector2Array()
	for point: Vector2 in points:
		reflection.append(point - Vector2(0.5, 0.0))
	canvas.draw_polyline(reflection, Color(ice, 0.66), maxf(0.65, string_width * 0.38), true)
	# A small reflection hugs the pushed section; the rest of the board stays dark.
	var local := PackedVector2Array()
	var reach := maxf(12.0, marker_radius * 1.8)
	for point: Vector2 in points:
		if absf(point.y - contact.y) <= reach: local.append(point)
	if local.size() >= 2:
		canvas.draw_polyline(local, Color(tint, 0.08), string_width + 7.0, true)
		canvas.draw_polyline(local, Color(ice, 0.54), maxf(0.8, string_width * 0.5), true)
	canvas.draw_circle(contact, 1.5, Color(ice, 0.90), true, -1.0, true)


static func _displacement(state: Dictionary, max_displacement: float, direction: float) -> float:
	if not bool(state.get("has_pitch", false)): return 0.0
	# Use the available half-string cell for this written gesture. The amount
	# still comes only from sound; this is a visual scale, not physical travel.
	var route: Dictionary = state.get("route", {})
	var extent := maxf(absf(float(route.get("min_semitones", 0.0))), absf(float(route.get("max_semitones", 2.0))))
	var amount := float(state.get("amount", 0.0)) / maxf(0.25, extent)
	return max_displacement * direction * clampf(amount, -1.0, 1.0)


static func _string_path(top: Vector2, contact: Vector2, bottom: Vector2) -> PackedVector2Array:
	var points := PackedVector2Array()
	# Zero lateral slope where the two sections meet avoids a V-shaped kink.
	# Their endpoints stay attached to the same string while the finger moves.
	for i in range(CURVE_STEPS + 1):
		var t := float(i) / CURVE_STEPS
		points.append(Vector2(lerpf(top.x, contact.x, smoothstep(0.0, 1.0, t)), lerpf(top.y, contact.y, t)))
	for i in range(1, CURVE_STEPS + 1):
		var t := float(i) / CURVE_STEPS
		points.append(Vector2(lerpf(contact.x, bottom.x, smoothstep(0.0, 1.0, t)), lerpf(contact.y, bottom.y, t)))
	return points
