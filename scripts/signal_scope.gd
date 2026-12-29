extends Control
## Lightweight waveform / trial history drawn with Godot, no audio on the UI thread.
var samples: Array = []
var accent := Color("2869df")
var history := false


func update_samples(values: Array) -> void:
	samples = values
	queue_redraw()


func _draw() -> void:
	var width := size.x
	var height := size.y
	for i in range(1, 5):
		var x := width * i / 5.0
		draw_line(Vector2(x, 0), Vector2(x, height), Color(0.25, 0.4, 0.6, 0.09), 1)
	draw_line(Vector2(0, height / 2), Vector2(width, height / 2), Color(0.25, 0.4, 0.6, 0.20), 1)
	if samples.size() < 2:
		return
	var points := PackedVector2Array()
	var amplitude := 1.0
	if history:
		amplitude = 5.0
		for sample: Variant in samples:
			amplitude = maxf(amplitude, absf(float(sample)) * 1.2)
	else:
		amplitude = 0.02
		for sample: Variant in samples:
			amplitude = maxf(amplitude, absf(float(sample)))
	for i in range(samples.size()):
		var x := float(i) / (samples.size() - 1) * width
		var y := height / 2 - clampf(float(samples[i]) / amplitude, -1, 1) * height * 0.40
		points.append(Vector2(x, y))
	draw_polyline(points, Color(accent, 0.12), 7, true)
	draw_polyline(points, accent, 1.6, true)
	if history:
		for point in points:
			draw_circle(point, 3.5, accent, true, -1, true)
