extends RefCounted
## The engravings belong to the chart. Only the measured cursor and destination
## reflection represent played sound. Coordinates come from the current board.

const ARRIVAL_USEC := 300000


static func arrival_strength(state: Dictionary, wall_usec: int) -> float:
	var started := int(state.get("arrival_usec", -1))
	if started < 0: return 0.0
	var age := wall_usec - started
	if age < 0 or age >= ARRIVAL_USEC: return 0.0
	return pow(1.0 - float(age) / ARRIVAL_USEC, 1.7)


static func draw_connector(canvas: Control, start: Vector2, finish: Vector2, tint: Color, contact: bool) -> void:
	var highlight := tint.lerp(Color.WHITE, 0.80 if contact else 0.50)
	canvas.draw_line(start, finish, Color(tint, 0.26 if contact else 0.12), 7.0, true)
	canvas.draw_line(start, finish, Color(tint, 0.42 if contact else 0.24), 4.0, true)
	canvas.draw_line(start, finish, Color(tint, 1.0 if contact else 0.92), 2.3, true)
	canvas.draw_line(start, finish, Color(highlight, 1.0 if contact else 0.90), 1.1, true)


static func draw_board(canvas: Control, state: Dictionary, source: Dictionary, target: Dictionary, tint: Color) -> void:
	var start: Vector2 = source.center
	var finish: Vector2 = target.center
	var axis := start.direction_to(finish)
	var distance := start.distance_to(finish)
	var radius := minf(source.radius, target.radius)
	var ink := Color("151a24").lerp(tint, 0.20)
	var ice := tint.lerp(Color.WHITE, 0.80)
	# A narrow inlaid strip with an upper-left edge and a darker cut edge.
	canvas.draw_line(start, finish, Color(ink, 0.95), 7.0, true)
	canvas.draw_line(start, finish, Color(tint, 0.72), 3.4, true)
	canvas.draw_line(start - Vector2(1.2, 0), finish - Vector2(1.2, 0), Color(ice, 0.52), 1.0, true)
	if distance > radius * 4.5:
		var mid := start.lerp(finish, 0.60)
		canvas.draw_polyline(PackedVector2Array([mid - axis * 2.3 - Vector2(3, 0), mid + axis * 2.2,
			mid - axis * 2.3 + Vector2(3, 0)]), Color(ice, 0.85), 1.45, true)

	var has_pitch: bool = state.has_pitch
	var progress := clampf(float(state.progress), 0.0, 1.0)
	var head := start.lerp(finish, progress)
	if has_pitch and progress > 0.0:
		_draw_sounding_path(canvas, start, head, tint, int(state.get("audio_usec", 0)))


static func _draw_sounding_path(canvas: Control, start: Vector2, head: Vector2, tint: Color, audio_usec: int) -> void:
	# The bright path reaches only as far as the measured pitch. Its moving
	# highlights use audio time, so an interrupted signal leaves them still.
	var ice := tint.lerp(Color.WHITE, 0.68)
	for layer: Vector2 in [Vector2(22, 0.025), Vector2(16, 0.045), Vector2(10, 0.09), Vector2(6, 0.24)]:
		canvas.draw_line(start, head, Color(tint, layer.y), layer.x, true)
	canvas.draw_line(start, head, Color(tint, 0.98), 3.2, true)
	canvas.draw_line(start, head, Color(ice, 0.92), 1.15, true)
	var length := start.distance_to(head)
	if length < 10.0: return
	var direction := start.direction_to(head)
	var phase := fposmod(float(audio_usec) / 1000000.0 * 0.65, 1.0)
	for i in 3:
		var center := fposmod(phase + float(i) / 3.0, 1.0) * length
		var half_length := minf(14.0, length * 0.14)
		for part in 7:
			var offset := float(part - 3) / 3.0
			var a := clampf(center + offset * half_length, 0.0, length)
			var b := clampf(a + half_length / 3.0, 0.0, length)
			var strength := (1.0 - absf(offset)) * 0.72
			canvas.draw_line(start + direction * a, start + direction * b, Color(ice, strength), 2.8, true)
