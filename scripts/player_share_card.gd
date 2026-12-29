extends Control
## A fixed-resolution print surface. Nothing outside this scene is captured.
const Glow = preload("res://scripts/ui_glow.gd")
const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")

var _style := ""
var _colors: Dictionary
var _frame: StyleBox
var _accent: Color


func choose_layout(kind: String) -> void:
	# Hidden containers have no measured column width until they are shown.
	%Overview.visible = kind == "career"
	%Music.visible = not %Overview.visible


func display(card: Dictionary, style: String, colors: Dictionary, frame: StyleBox) -> void:
	_style = style
	_colors = colors
	_frame = frame
	_accent = colors.accent
	var paper := Color(colors.panel, 1.0)
	if style == "laminated":
		paper = ThemeLibrary.RehearsalStyle.settings_glass_color(colors.panel, colors.ink)
	if absf(paper.get_luminance() - _accent.get_luminance()) < 0.28:
		_accent = _accent.lerp(colors.ink, 0.76)
	$Paper.color = paper.lerp(Color(colors.background, 1.0), 0.24)
	var portrait: Control = %CareerPortrait if %Overview.visible else %SongPortrait
	portrait.get_node("Record").visible = style == "vinyl"
	portrait.get_node("Record").material.set_shader_parameter("tint", _accent)
	portrait.get_node("Ring").color = _accent
	portrait.get_node("Avatar").texture = card.avatar
	portrait.get_node("Initial").visible = card.avatar == null
	_set_label(portrait.get_node("Initial"), card.player.left(1).to_upper(), 142, _accent)
	if %Overview.visible:
		_set_label(%CareerName, card.player, 78, colors.ink)
		_metrics(%CareerMetrics, card.stats, 88, _accent)
	else:
		_set_label(%Player, card.player, 58, colors.ink, 2)
		_set_label(%Context, card.context, 38, _accent)
		_set_label(%Date, card.date, 38, colors.muted)
		_set_label(%Song, card.title, 74, colors.ink, 2)
		_set_credits(card.author, card.track)
		_metrics(%TrackMetrics, card.stats, 96, _accent)
		_metrics(%Conditions, card.conditions, 78, colors.ink)
	queue_redraw()


func _set_credits(author: String, track: String) -> void:
	# Share the line by actual text width, leaving room for either long credit.
	%Author.visible = not author.is_empty()
	if author.is_empty():
		%Part.offset_left = %Author.offset_left
		%Part.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_set_label(%Part, track, 44, _accent, 2)
		return
	var font: Font = %Author.get_theme_font("font")
	var author_width := font.get_string_size(author, HORIZONTAL_ALIGNMENT_LEFT, -1, 44).x
	var track_width := font.get_string_size(track, HORIZONTAL_ALIGNMENT_LEFT, -1, 44).x
	var width: float = %Part.offset_right - %Author.offset_left - 32.0
	var share := clampf(author_width / maxf(1.0, author_width + track_width), 0.32, 0.68)
	%Author.offset_right = %Author.offset_left + roundf(width * share)
	%Part.offset_left = %Author.offset_right + 32.0
	%Part.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_set_label(%Author, author, 44, _accent, 2)
	_set_label(%Part, track, 44, _accent, 2)


func _metrics(row: HBoxContainer, values: Array, points: int, ink: Color) -> void:
	for i in values.size():
		var cell := row.get_child(i)
		_set_label(cell.get_node("Value"), values[i][0], points, ink)
		_set_label(cell.get_node("Caption"), values[i][1], 42, _colors.ink.lerp(_colors.muted, 0.54), 2)


func _set_label(label: Label, value: String, preferred: int, ink: Color, lines := 1) -> void:
	label.text = value.replace("\n", " ").replace("\r", " ")
	label.add_theme_color_override("font_color", ink)
	var font := label.get_theme_font("font")
	var points := preferred
	var available := label.size.x - 4.0
	while points > 20:
		var extent := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, points)
		if extent.x <= available and extent.y <= label.size.y: break
		if lines > 1 and font.get_height(points) * lines + label.get_theme_constant("line_spacing") + 6 <= label.size.y:
			var wrapped := font.get_multiline_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, available, points)
			if wrapped.x <= available and wrapped.y + 6 <= label.size.y: break
		points -= 1
	label.add_theme_font_size_override("font_size", points)


func _draw() -> void:
	if _colors.is_empty(): return
	var area := Rect2(36, 36, 1368, 1008)
	var career: bool = %Overview.visible
	var split := 676.0 if career else 748.0
	if _frame != null: draw_style_box(_frame, area)
	if _style == "staff":
		_draw_staff(career)
	elif _style == "ticket":
		draw_rect(area.grow(-15), Color(_accent, 0.62), false, 1.6, true)
		for i in 65:
			draw_circle(Vector2(80 + i * 20, split), 2.9, Color(_accent, 0.6), true, -1, true)
	elif _style == "wayfinding":
		draw_rect(Rect2(36, 72, 20, 934), _accent)
		draw_rect(Rect2(80, 67, 216, 12), _accent)
	elif _style == "pedalboard":
		for x in [76.0, 1364.0]:
			for y in [99.0, 1000.0]:
				var point := Vector2(x, y)
				draw_circle(point, 10.0, Color(_colors.ink, 0.7), true, -1, true)
				draw_line(point - Vector2(4, 4), point + Vector2(4, 4), _colors.background, 2.0, true)
	elif _style == "clipboard":
		draw_line(Vector2(91, 87), Vector2(91, 996), Color(_accent, 0.38), 2.0, true)
	elif _style == "laminated":
		draw_rect(area.grow(-18), Color(Color.WHITE, 0.72), false, 2, true)
	if _style != "ticket": _rule(split)
	if not career: _rule(281.0)
	var metrics: HBoxContainer = %CareerMetrics if career else %TrackMetrics
	for i in range(1, 4 if career else 3):
		var x: float = metrics.position.x + metrics.get_child(i).position.x
		var y := metrics.position.y + 93
		draw_line(Vector2(x, y - 60), Vector2(x, y + 60), Color(_accent, 0.36), 2.0, true)
	if career and _style != "staff":
		for dir in [-1, 1]:
			var start: float = 720.0 + dir * (225 if _style == "vinyl" else 180)
			for j in range(-1, 2):
				var y: float = %CareerPortrait.get_rect().get_center().y + j * 14.0
				draw_line(Vector2(start, y), Vector2(start + dir * (200 - abs(j) * 55), y), Color(_accent, 0.54), 2.0, true)


func _rule(y: float) -> void:
	draw_line(Vector2(125, y), Vector2(1315, y), Color(_accent, 0.54), 2.0, true)
	if _style == "staff":
		Glow.draw(get_canvas_item(), PackedVector2Array([Vector2(125, y), Vector2(1315, y)]), _accent, 0.75)
		draw_line(Vector2(125, y + 9), Vector2(1315, y + 9), Color(_accent, 0.68), 2.0, true)


func _draw_staff(career: bool) -> void:
	var center: float = %CareerPortrait.get_rect().get_center().y if career else 1000.0
	for line in range(-2, 3):
		var y := center + line * (28.0 if career else 8.0)
		var tone := Color(_accent, 0.46 if career else 0.19)
		if career:
			var span := sqrt(178.0 * 178.0 - (y - center) * (y - center))
			draw_line(Vector2(94, y), Vector2(720.0 - span, y), tone, 2, true)
			draw_line(Vector2(720.0 + span, y), Vector2(1346, y), tone, 2, true)
		else:
			draw_line(Vector2(125, y), Vector2(1315, y), tone, 1.5, true)
	if career:
		draw_arc(Vector2(720, center), 163, 0, TAU, 160, Color(_accent, 0.55), 2, true)
