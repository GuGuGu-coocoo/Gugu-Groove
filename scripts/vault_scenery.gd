@tool
extends Node2D

const Art = preload("res://scripts/vault_art.gd")
## The view moves in world pixels. Only the platforms use the full camera offset.

var _shade := Art.texture("shade")
var _water := Art.texture("reservoir")
var _bramble := Art.texture("bramble")
var _sky := Art.texture("moonrise")
var _tower := Art.texture("belfry")
var _arch := Art.texture("arch")
var _lamp := Art.texture("lantern")
var _ivy := Art.texture("ivy")
var _glow := Art.texture("glow")
var _ledge := Art.texture("ledge")
const GOLD := Color("ffbf65")
const TEAL := Color("a1ffeb")
var origin := Vector2.ZERO
var camera := 0.0
var time := 0.0
var platforms: Array = []


func update_view(offset: Vector2, clock: float, ledges: Array) -> void:
	origin = offset
	camera = -offset.x
	time = clock
	platforms = ledges
	queue_redraw()


func _halo(at: Vector2, radius: float, color: Color) -> void:
	draw_texture_rect(_glow, Rect2(at - Vector2.ONE * radius, Vector2.ONE * radius * 2), false, color)


func _draw() -> void:
	draw_texture(_sky, Vector2(-130 - camera * 0.072, 0))
	for i in 96:
		var star := Vector2(fposmod(i * 391.34 - camera * 0.12, 1510), fmod(i * i * 5.31, 327) + 15)
		var pulse := 0.64 + 0.33 * sin(time * 1.6 + i)
		draw_circle(star, 0.6 + fmod(i * 2.37, 1.4), Color(TEAL, pulse))
		if i % 7 == 0:
			_halo(star, 13, Color(TEAL, pulse * 0.36))
			draw_line(star - Vector2(0, 6), star + Vector2(0, 6), Color(TEAL, pulse))
	for i in 7:
		var flight := Vector2(fposmod(time * 26 + 730 - camera * 0.09 - i * 36, 1650) - 40,
			202 - 16 * sin(i * 1.47) + i * 9 + sin(time + i) * 4)
		var tip := sin(time * 4 + i) * 6
		var span := 6.0 + (i % 3) * 2.2
		for side in [-1, 1]:
			draw_colored_polygon(PackedVector2Array([flight, flight + Vector2(side * 4, -4),
				flight + Vector2(side * span, tip - 4), flight + Vector2(side * 4, -2)]), Color("183360bf"))
	_city()
	_gallery()
	for ledge: Rect2 in platforms:
		if ledge.end.x < camera - 10 or ledge.position.x > camera + 1410: continue
		_platform(ledge)
	draw_set_transform(Vector2.ZERO)
	for i in range(-11, 17):
		var x := i * 190 - 60 - camera * 1.14
		if x > 1410 or x < -300: continue
		var h := 72 + 21 * sin(i * 7.2)
		draw_texture_rect(_bramble, Rect2(x, 846 - h, 230, h), false)
	draw_texture(_shade, Vector2.ZERO)
	for i in 16:
		var glint := Vector2(fposmod(i * 311 - camera * 1.14, 1480) - 40, 805 + sin(i * 2.83) * 16)
		_halo(glint, 14, Color(TEAL, 0.2 + 0.14 * sin(time * 2 + i)))
	for i in 55:
		var mote := Vector2(fposmod(i * 197.3 - camera * 0.8 + time * 7, 1500) - 50,
			810 - fposmod(i * 221.7 + time * 12, 620))
		mote.x += 15 * sin(time + i)
		var light := GOLD if i % 3 else TEAL
		var pulse := 0.52 + 0.44 * sin(time * 2.1 + i * 4)
		_halo(mote, 12, Color(light, pulse * 0.45))
		draw_circle(mote, 1.8, Color(light, pulse))


func _city() -> void:
	draw_set_transform(Vector2(-camera * 0.24, 0))
	for i in range(-3, 15):
		var height := 210 + 95 * sin(i * 2.31)
		draw_texture_rect(_tower, Rect2(i * 140 - 120, 554 - height, height * 0.57, height), false, Color(0.69, 0.9, 1, 0.53))
	for tower in [Rect2(-422, 202, 276, 452), Rect2(-110, 97, 362, 566), Rect2(185, 191, 261, 452), Rect2(438, 285, 216, 355),
			Rect2(925, 343, 196, 314), Rect2(1150, 150, 313, 512), Rect2(1520, 237, 260, 421)]:
		draw_texture_rect(_tower, tower, false, Color(0.92, 1, 1, 0.88))
	for i in range(-3, 14):
		var x := 146 * i
		draw_rect(Rect2(x, 562, 38, 310), Color("294870"))
		draw_arc(Vector2(x + 92, 571), 73, PI, TAU, 32, Color("294870"), 27, true)
		draw_rect(Rect2(x, 469, 146, 43), Color("294870"))
		draw_rect(Rect2(x, 470, 146, 4), Color("548db0"))
		draw_rect(Rect2(x, 482, 146, 2), Color("497297"))
		for j in 5:
			draw_rect(Rect2(x + 7 + 28 * j, 489, 24, 15), Color("254066"))
		draw_rect(Rect2(x + 3, 505, 33, 69), Color("294870"))
		draw_line(Vector2(x + 8, 470), Vector2(x + 8, 439), Color("23365b"), 4)
		_halo(Vector2(x + 8, 439), 22, Color(GOLD, 0.52))
		draw_circle(Vector2(x + 8, 439), 3, GOLD)
	for x in [-264, 133, 615, 1046, 1510, 1752]:
		draw_rect(Rect2(x, 471, 47, 380), Color("7ce7ed66"))
		for i in 14:
			var streak := Rect2(x + fmod(7.9 * i, 45), 470 + fposmod(i * 97 + time * (110 + i * 9), 365), 2, 58)
			draw_rect(streak, Color("c7fff644"))
		_halo(Vector2(x + 20, 689), 164, Color("85e4fa77"))
	for i in range(-2, 8):
		_halo(Vector2(i * 260, 620), 271, Color("80e4ea66"))
	if camera < 0:
		draw_texture_rect(_water, Rect2(-1950, 596, 1950, 248), false)
	draw_texture_rect(_water, Rect2(0, 596, 1950, 248), false)
	for i in 96:
		var x := fmod(i * 113.6, 1860) + 9 * sin(time + i)
		draw_rect(Rect2(x, 648 + fmod(i * 35.7, 176), 23 + 16 * sin(i), 2), Color("8ae5ec59"))


func _gallery() -> void:
	draw_set_transform(Vector2(-camera * 0.46, 0))
	for i in range(-3, 4):
		var x := 495 + i * 584
		draw_texture_rect(_arch, Rect2(x, -6, 584, 857), false)
		for j in 4:
			var h := 105.0 + 54.0 * sin(i * 5 + j * 3.62)
			draw_texture_rect(_ivy, Rect2(x - 70 + 45 * j, 3, 89, h), false, Color("438a97"))
		draw_texture_rect(_ivy, Rect2(x - 50, 326, 112, 157), false, Color("739fb4"))
		_lantern(x + 111, 232 + i % 2 * 30)
		_lantern(x + 527, 178 - i % 2 * 26)
	for x in [-760, -180, 0, 385, 978, 1532, 2010]:
		draw_texture_rect(_ivy, Rect2(x, -6, 124, 132), false, Color("294560"))


func _lantern(x: float, length: float) -> void:
	draw_set_transform(Vector2(x - camera * 0.46, 0), sin(time * 1.12 + x) * 0.026)
	draw_line(Vector2.ZERO, Vector2(0, length), Color("12182d"), 3)
	for y in range(10, int(length), 23):
		draw_circle(Vector2(0, y), 3, Color("906040"))
	var flame := Vector2(0, length + 35)
	_halo(flame, 106 + 7 * sin(3 * time + x), Color("ff872b94"))
	draw_texture_rect(_lamp, Rect2(-17, length, 34, 73), false)
	_halo(flame, 28, Color("fff18bb0"))
	draw_set_transform(Vector2(-camera * 0.46, 0))


func _platform(ledge: Rect2) -> void:
	draw_set_transform(ledge.position + origin)
	var w := ledge.size.x
	if ledge.size.y > 40:
		draw_rect(Rect2(0, 15, w, 124), Color("0a0e24"))
		var spans := roundi(w / 90)
		var span := w / spans
		for i in spans:
			draw_rect(Rect2(i * span + 4, 27, span - 8, 119), Color("18213d"))
			draw_circle(Vector2((i + 0.5) * span, 96), span * 0.39, Color("0c122b"))
			draw_rect(Rect2(i * span + span * 0.11, 96, span * 0.78, 80), Color("0c122b"))
	var count := maxi(1, roundi(w / 320))
	for i in count:
		draw_texture_rect(_ledge, Rect2(i * w / count, 0, w / count, 64), false)
		_halo(Vector2((i + 0.5) * w / count, 28), 21, Color("6efcec66"))
	for i in range(0, int(w) - 12, 9):
		var sway := 3 * sin(time * 1.5 + i)
		var h := 4.0 + 9 * sin(i * 0.36)
		if h < 1: continue
		var p := Vector2(i + 8, 1)
		draw_line(p, p + Vector2(sway - 4, -h), Color("347586"), 2, true)
		draw_line(p, p + Vector2(sway + 2, -h * 0.7), Color("7ccfc8"), 2, true)
		if i % 5 == 0:
			draw_circle(p + Vector2(sway - 4, -h), 2.4, GOLD)
	for i in range(0, int(w) - 50, 94):
		var h := 55 + 17 * sin(i * 0.55 + w)
		draw_texture_rect(_ivy, Rect2(i, -2, 0.74 * h, h), false)
