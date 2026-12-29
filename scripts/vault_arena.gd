@tool
extends Node2D

const Art = preload("res://scripts/vault_art.gd")

const Pad = preload("res://scripts/vault_input.gd")
# Keep combat floor IDs and checkpoints unchanged. The approach has solid
# ground all the way to x = 0, so every practice jump is optional.
const PRACTICE_FLOOR := 7
const LEFT_EDGE := -1680.0
const SPAWN := Vector2(-1448, 614)
const LEDGES := [Rect2(0, 614, 390, 82), Rect2(320, 492, 290, 36),
	Rect2(540, 370, 336, 36), Rect2(770, 614, 390, 82),
	Rect2(1090, 492, 300, 36), Rect2(1320, 370, 310, 36),
	Rect2(1530, 614, 1270, 82),
	Rect2(LEFT_EDGE, 614, -LEFT_EDGE, 82), Rect2(-1100, 510, 330, 36),
	Rect2(-830, 388, 300, 36), Rect2(-470, 500, 235, 36)]
var _pigeon := Art.texture("pigeon")
var _birds := {
	0: Art.texture("cardinal"),
	2: Art.texture("raven"),
	3: Art.texture("kingfisher"),
	5: Art.texture("hoopoe"),
	6: Art.texture("owl")
}
var _pinion := Art.texture("pinion")
var _blade := Art.texture("blade")
var _heart := Art.texture("heart")
var _flask := Art.texture("flask")
var _glow := Art.texture("glow")
const GOLD := Color("ffdb9a")
const WORLD_OFFSET := Vector2(0, 108)
const WORLD_WIDTH := 2800.0
const MINT := Color("92f6dd")
const RED := Color("ff956e")
const WHITE := Color("edf2f5")
const INK := Color("121823")
var pad := Pad.new()
var source := ""
var frozen := false
var result := ""
var hero := SPAWN
var floor_id := PRACTICE_FLOOR
var speed_y := 0.0
enum Slam { IDLE, RISING, DIVING }
var slam_state := Slam.IDLE
var face := 1
var health := 8
var bottles := 0
var enemies: Array[Dictionary] = []
var attack := ""
var flash := 0.0
var safe := 0.0
var dash := 0.0
var counter := 0.0
var shield := false
var camera_x := LEFT_EDGE
var grace := 0.0
var checkpoint := 0
var clock := 0.0
var landing := 0.0
var sparks: Array[Dictionary] = []
var running := false
@onready var scenery = $Scenery


func _ready() -> void:
	reset()


func reset() -> void:
	clock = 0
	landing = 0
	running = false
	sparks.clear()
	hero = SPAWN
	floor_id = PRACTICE_FLOOR
	face = 1
	health = 8
	bottles = 0
	speed_y = 0
	flash = 0
	safe = 0
	dash = 0
	counter = 0
	frozen = false
	camera_x = LEFT_EDGE
	grace = 0
	checkpoint = 0
	shield = false
	result = ""
	pad.release()
	slam_state = Slam.IDLE
	enemies.clear()
	for index in [0, 2, 3, 5, 6]:
		var ledge: Rect2 = LEDGES[index]
		var boss: bool = index == 6
		var hp := 18 if boss else 3
		enemies.append({"at": Vector2(ledge.end.x - (380 if boss else 116), ledge.position.y), "floor":index,
			"hp":hp, "max_hp":hp, "boss":boss, "wind":0.0, "rest":0.65, "hit":0.0, "facing":-1, "swing":0.0, "step":0.0})
	scenery.update_view(WORLD_OFFSET - Vector2(camera_x, 0), clock, LEDGES)
	queue_redraw()


func act(action: String) -> void:
	if frozen or result != "" or source == "vault.quiet": return
	match action:
		"jump", "slam_jump":
			if floor_id >= 0 or grace > 0:
				grace = 0
				slam_state = Slam.RISING if action == "slam_jump" else Slam.IDLE
				speed_y = -750
				floor_id = -1
		"slam_drop":
			if slam_state == Slam.RISING and floor_id < 0:
				slam_state = Slam.DIVING
				speed_y = 1050
		"drop":
			slam_state = Slam.IDLE
			if floor_id >= 0 and LEDGES[floor_id].size.y < 82:
				grace = 0
				hero.y += 2
				floor_id = -1
			if floor_id < 0: speed_y = 740
		"heal":
			if bottles > 0 and health < 8:
				bottles -= 1
				health = mini(8, health + 3)
				_effect(action)
		"dodge":
			dash = 0.19
			safe = maxf(safe, 0.36)
		"parry": counter = 0.28
		"light", "heavy", "flurry", "slam":
			_effect(action)
			if hero.x < 0: return
			var radius := reach()
			for enemy in enemies.duplicate():
				var offset: Vector2 = enemy.at - hero
				if absf(offset.y) > 100 or absf(offset.x) > radius: continue
				if attack != "slam" and offset.x * face < -35: continue
				_damage(enemy, {"light":1, "heavy":2, "flurry":1, "slam":5}[action])


func _effect(action: String) -> void:
	attack = action
	flash = 0.24 if attack in ["heavy", "slam"] else 0.13


func reach() -> float:
	return {"light":112, "flurry":135, "heavy":155, "slam":370}.get(attack, 0)


func _damage(enemy: Dictionary, amount: int) -> void:
	_burst(enemy.at - Vector2(0, 70 if enemy.boss else 38), GOLD, 12 if amount >= enemy.hp else 6)
	queue_redraw()
	enemy.hp -= amount
	enemy.hit = 0.14
	if enemy.hp > 0: return
	enemies.erase(enemy)
	if enemy.boss: result = "vault.won"
	else: bottles += 1


func _physics_process(dt: float) -> void:
	if Engine.is_editor_hint(): return
	if frozen or result != "" or source == "vault.quiet": return
	queue_redraw()
	clock += dt
	landing -= dt
	for i in range(sparks.size() - 1, -1, -1):
		sparks[i].life -= dt
		if sparks[i].life <= 0: sparks.remove_at(i)
	_move_hero(dt)
	scenery.update_view(WORLD_OFFSET - Vector2(camera_x, 0), clock, LEDGES)
	if result != "": return
	for enemy in enemies.duplicate():
		_enemy_tick(enemy, dt)
		if result != "": break


func _move_hero(dt: float) -> void:
	flash -= dt
	safe -= dt
	dash -= dt
	counter -= dt
	shield = pad.guarding or Input.is_key_pressed(KEY_F)
	var move := pad.direction
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT): move = -1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT): move = 1
	if move != 0 and dash <= 0: face = move
	running = move != 0
	hero.x += (face * 880 if dash > 0 else move * 314) * dt
	hero.x = clampf(hero.x, LEFT_EDGE + 24, WORLD_WIDTH - 24)
	grace -= dt
	if floor_id >= 0: grace = 0.09
	var old_y := hero.y
	speed_y += 1760 * dt
	hero.y += speed_y * dt
	floor_id = -1
	for i in LEDGES.size():
		var ledge: Rect2 = LEDGES[i]
		if hero.x < ledge.position.x or hero.x > ledge.end.x: continue
		if speed_y >= 0 and old_y <= ledge.position.y and hero.y >= ledge.position.y:
			if speed_y > 300:
				landing = 0.15
				_burst(Vector2(hero.x, ledge.position.y), MINT, 6)
			hero.y = ledge.position.y
			speed_y = 0
			floor_id = i
			if slam_state == Slam.DIVING: act("slam")
			slam_state = Slam.IDLE
			break
	if floor_id in [0, 3, 6]: checkpoint = floor_id
	if hero.y > 725:
		slam_state = Slam.IDLE
		health -= 1
		hero = LEDGES[checkpoint].position + Vector2(96, 0)
		speed_y = 0
		safe = 1.0
		if health <= 0: result = "vault.lost"
	camera_x = clampf(hero.x - 490, LEFT_EDGE, WORLD_WIDTH - 1400)


func _enemy_tick(enemy: Dictionary, dt: float) -> void:
	enemy.step = 0.0
	enemy.hit -= dt
	enemy.rest -= dt
	enemy.swing -= dt
	var gap: Vector2 = hero - enemy.at
	var radius := 145.0 if enemy.boss else 82.0
	if enemy.wind > 0:
		enemy.wind -= dt
		if enemy.wind > 0: return
		enemy.swing = 0.22
		enemy.rest = 0.63 if enemy.boss else 1.1
		if hero.x < 0: return
		if gap.x * enemy.facing < -16 or absf(gap.x) > radius or absf(gap.y) > 82 or safe > 0: return
		if counter > 0:
			_damage(enemy, 3)
			enemy.rest = 1.55
			counter = 0
			_effect("parry")
		elif not shield:
			_burst(hero - Vector2(0, 40), RED, 8)
			health -= 2 if enemy.boss else 1
			safe = 0.74
			if health <= 0: result = "vault.lost"
	elif floor_id == enemy.floor and absf(gap.x) < 650:
		enemy.facing = 1 if gap.x > 0 else -1
		if absf(gap.x) > (96 if enemy.boss else 57):
			enemy.step = sin(enemy.at.x * 0.15)
			enemy.at.x += signf(gap.x) * dt * (126 if enemy.boss else 68)
		elif enemy.rest <= 0:
			enemy.wind = 0.68 if enemy.boss else 0.53


func _label(x: float, y: float, text: String, color := WHITE, px := 22, width := -1.0) -> void:
	draw_string(ThemeDB.fallback_font, Vector2(x, y), text,
		HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT, width, px, color)


func _burst(at: Vector2, color: Color, count: int) -> void:
	for i in count:
		var velocity := Vector2.from_angle(-PI * (i + 0.5) / count) * (95 + 90 * absf(sin(i * 3.83)))
		sparks.append({"start":at, "velocity":velocity, "life":0.36, "color":color})


func _draw() -> void:
	var origin := WORLD_OFFSET - Vector2(camera_x, 0)
	for enemy in enemies:
		var pos: Vector2 = origin + enemy.at
		if pos.x < -220 or pos.x > 1620: continue
		var scale_factor := 2.04 if enemy.boss else 0.86
		var wind := 0.0
		var swing := maxf(0, enemy.swing / 0.22)
		if enemy.wind > 0: wind = 1.0 - enemy.wind / (0.68 if enemy.boss else 0.53)
		var blade := -0.42 - 1.29 * wind + 0.94 * swing
		var action := -wind * 0.22 + swing * 0.24
		_bird(_birds[enemy.floor], pos, enemy.facing, scale_factor, blade, enemy.step, action, enemy.hit > 0)
		if not enemy.boss and enemy.hp < enemy.max_hp:
			_health_bar(pos - Vector2(0, 134 * scale_factor), enemy)

	var point := origin + hero
	var tilt := -0.44 + 0.045 * sin(clock * 4)
	if flash > 0 and attack != "heal":
		tilt = 0.72 - 1.9 * flash / (0.24 if attack in ["heavy", "slam"] else 0.13)
	if shield or counter > 0: tilt = -1.32
	if dash > 0:
		for i in 4:
			var start := point - Vector2(face * 15, 20 + 13 * i)
			draw_line(start, start - Vector2(face * (93 + 28 * sin(i * 5)), 0), Color(MINT, 0.6), 3, true)
	var lean := 0.34 if dash > 0 else (0.09 if running else 0.0)
	if flash > 0 and attack != "heal": lean += 0.18
	_bird(_pigeon, point, face, 0.94, tilt, sin(hero.x * 0.105) if running else 0.0, lean, false)
	if shield or counter > 0:
		var center := point - Vector2(0, 49)
		draw_circle(center, 61, Color(MINT, 0.15))
		draw_arc(center, 61, 0, TAU, 64, WHITE if counter > 0 else MINT, 3, true)
	if flash > 0 and attack == "heal": _label(point.x - 12, point.y - 103, "+", MINT, 38)
	for particle in sparks:
		var age: float = 0.36 - particle.life
		var p: Vector2 = origin + particle.start + particle.velocity * age + Vector2.DOWN * (240 * age * age)
		var color := Color(particle.color, particle.life / 0.36)
		draw_line(p, p + particle.velocity * 0.055, color, 3, true)
		draw_texture_rect(_glow, Rect2(p - Vector2(9, 9), Vector2(18, 18)), false, color)
	_hud()


func _health_bar(at: Vector2, enemy: Dictionary) -> void:
	var w := 560 if enemy.boss else 54
	var box := Rect2(at.x - w * 0.5, at.y, w, 12 if enemy.boss else 4)
	draw_rect(box.grow(3), Color("100f29"))
	if enemy.boss:
		draw_rect(box.grow(4), GOLD, false, 1)
		for side in [-1, 1]:
			var tip := at + Vector2(side * (w * 0.5 + 9), box.size.y * 0.5)
			draw_colored_polygon(PackedVector2Array([tip + Vector2(-7,0), tip + Vector2(0,-7),
				tip + Vector2(7,0), tip + Vector2(0,7)]), GOLD)
	box.size.x *= float(enemy.hp) / enemy.max_hp
	draw_rect(box, Color("ff6453"))


func _hud() -> void:
	for enemy in enemies:
		if enemy.boss and hero.x >= LEDGES[enemy.floor].position.x:
			_health_bar(Vector2(700, 786), enemy)
	for i in 8:
		var color := Color.WHITE if i < health else Color("48506a")
		draw_texture_rect(_heart, Rect2(42 + i * 32, 39, 30, 33), false, color)
	draw_texture_rect(_flask, Rect2(312, 35, 31, 40), false)
	_label(352, 65, str(bottles), GOLD, 25)
	_label(44, 117, tr("vault.title"), Color("fff2cf"), 29)
	var message := result if result != "" else ("vault.pause" if frozen else source)
	if message == "vault.keys":
		_label(46, 149, tr(message), Color("f7bf98"), 17)
	elif message != "":
		draw_rect(Rect2(0, 0, 1400, 840), Color("07092591"))
		draw_rect(Rect2(314, 290, 772, 180), Color("0c112deb"))
		for y in [290, 470]:
			draw_line(Vector2(314, y), Vector2(1086, y), GOLD, 1)
			draw_colored_polygon(PackedVector2Array([Vector2(685,y), Vector2(700,y-8),
				Vector2(715,y), Vector2(700,y+8)]), GOLD)
			draw_circle(Vector2(700, y), 4, INK)
		for side in [-1, 1]:
			var hinge := Vector2(700 + side * 325, 380)
			draw_texture_rect(_glow, Rect2(hinge - Vector2(64,64), Vector2(128,128)), false, Color(GOLD, 0.19))
			for i in 4:
				var tip := hinge + Vector2((54 - i * 8) * side, -28 + i * 14)
				draw_colored_polygon(PackedVector2Array([hinge + Vector2(0, i*6 - 4), tip,
					hinge + Vector2(15 * side, i*9 - 4)]), GOLD)
		_label(0, 365 if frozen else 394, tr(message), GOLD, 36, 1400)
		if frozen: _label(503, 422, "%.1f dB" % pad.gate, WHITE, 21)


# Each sheet has a body and a loose wing, both at three times design size.
func _bird(sheet: Texture2D, feet: Vector2, facing: int, k: float, blade: float,
		stride: float, lean: float, hit: bool) -> void:
	var player := sheet == _pigeon
	var flying := player and floor_id < 0
	var tint := Color.WHITE
	if hit: tint = Color(1.8, 1.3, 1.1)
	elif player and safe > 0: tint = Color(0.7, 1.4, 1.35, 0.78)
	var bob := 1.8 * sin(clock * 3.8 + k * 9) - absf(stride) * 3
	if player: bob += maxf(0, landing) * 48
	if hit: bob -= 6
	var flip := Vector2(facing * k, k)
	var pivot := feet + Vector2(0, (bob - 50) * k)
	draw_set_transform(feet, 0, flip)
	if not flying:
		draw_set_transform(feet, 0, Vector2(k, 0.17 * k))
		draw_circle(Vector2.ZERO, 49, Color("0607259b"))
		draw_set_transform(feet, 0, flip)
	for side in [-1, 1]:
		var x: float = side * 10.0
		var toe := Vector2(x + side * stride * 12, -3 - maxf(0, side * stride) * 7)
		if flying: toe = Vector2(x - 8, -10 + side * 5)
		var leg := PackedVector2Array([Vector2(x, -23 + bob), toe, toe + Vector2(10, 0)])
		draw_polyline(leg, INK, 8, true)
		draw_polyline(leg, Color("ff9f61") if player else GOLD, 4, true)
	draw_set_transform(pivot, facing * lean, flip)
	if player:
		var flutter := sin(clock * 9) * 4
		var lift := 10 if running or flying else 0
		var cloth := PackedVector2Array([Vector2(-15,-18), Vector2(-46,-21 - lift),
			Vector2(-74,-14 - lift + flutter), Vector2(-89,-19 - lift - flutter),
			Vector2(-77,-7 - lift), Vector2(-86,-1 - lift - flutter),
			Vector2(-68,-3 - lift + flutter), Vector2(-45,-10 - lift), Vector2(-14,-6)])
		draw_colored_polygon(cloth, Color("f63f45"))
		draw_polyline(cloth, Color("721534"), 2, true)
		draw_line(cloth[1], cloth[2], Color("ffb064"), 2, true)
	draw_texture_rect_region(sheet, Rect2(-70,-70,140,128), Rect2(0,0,420,384), tint)
	var wing := 0.07 * sin(clock * 4) + 0.13 * stride
	if flying: wing = 0.68 + 0.55 * sin(clock * 17)
	elif player and shield: wing = -0.48
	elif not player: wing -= lean * 1.7
	var shoulder := Vector2(-19, 20) if sheet == _birds[6] else Vector2(6, 6)
	var joint := pivot + (shoulder * flip).rotated(lean * facing)
	draw_set_transform(joint, facing * (lean + wing), flip)
	draw_texture_rect_region(sheet, Rect2(-85,-78,140,128), Rect2(420,0,420,384), tint)
	var raised := clampf(-blade - 0.52, 0, 1)
	var arm := Vector2(27 + raised * 19, 21 - raised * 21)
	if sheet == _birds[6]: arm.x += 9
	var hand := pivot + arm * flip
	var length := 74.0 if player else (50.0 if k > 1 else 57.0)
	if player and flash > 0 and attack in ["light", "heavy", "flurry"]:
		length = reach() - 32
	draw_set_transform(hand, facing * blade, flip)
	draw_texture_rect(_blade, Rect2(-16, -16, length + 16, 32), false,
		Color.WHITE if player else Color(1.4, 0.74, 0.42))
	var grip := arm - Vector2.from_angle(blade) * 6
	var elbow := Vector2(4, 10)
	draw_set_transform(pivot + elbow * flip, facing * (grip - elbow).angle(), flip)
	draw_texture_rect(_pinion, Rect2(-3, -9, grip.distance_to(elbow) + 11, 18), false,
		tint if player else Color(0.94, 0.7, 0.7))
	draw_set_transform(Vector2.ZERO)
