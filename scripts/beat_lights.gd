extends Control
## Cumulative pulse lamps; sound is controlled independently by the metronome.
const COLORS := [Color("e9697c"), Color("d6a72d"), Color("468cde"), Color("39a889")]
var active_beat := -1
var strength := 0.0
var lit_count := 0
var beat_count := 4


func _init() -> void:
	custom_minimum_size = Vector2(200, 54)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_beat(index: int, intensity: float, count := 4) -> void:
	active_beat = index
	strength = 1.0 if intensity > 0 else 0.0
	var next_beat_count := clampi(count, 1, 64)
	var next_lit_count := clampi(index + 1, 0, next_beat_count) if strength > 0 else 0
	if beat_count == next_beat_count and lit_count == next_lit_count: return
	beat_count = next_beat_count
	lit_count = next_lit_count
	queue_redraw()


func _draw() -> void:
	var radius := minf(8.5, size.x / beat_count * 0.22)
	for index in range(beat_count):
		var center := Vector2(size.x * (index + 0.5) / beat_count, size.y / 2)
		var brightness := 1.0 if index < lit_count else 0.0
		var pulse_color: Color = COLORS[index % COLORS.size()]
		var color := Color("46505c").lerp(pulse_color, brightness)
		if brightness > 0:
			draw_circle(center, radius * 1.76, Color(pulse_color, 0.12))
		draw_circle(center, radius * (1.0 + brightness * 0.176), color)
