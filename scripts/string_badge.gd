extends Control
const GlowStroke = preload("res://scripts/ui_glow.gd")
const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const RehearsalHome = preload("res://scripts/ui_rehearsal_home.gd")
## Reusable circular hint for an open-string menu shortcut.

const DIAMETER := 30.0
const SHORTCUT_GROUP := &"open_string_shortcut_badges"
const SELECTION_SECONDS := 0.22
var number := 1
var disabled := false
static var _rehearsal_fonts: Dictionary[String, SystemFont] = {}
var use_rehearsal_numerals := false
static var _caption_spacer: Texture2D
var _button_style := "ticket"
var home_style := false
var _last_disabled := false
var _last_selected := false
var _selection_mix := 0.0
var _number_font: Font
var _number_font_size := 0
var _number_value := 0
var _number_bounds := Rect2()


func _init() -> void:
	custom_minimum_size = Vector2(DIAMETER, DIAMETER)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	add_to_group(SHORTCUT_GROUP)


func set_number(value: int) -> void:
	number = clampi(value, 1, 6)
	queue_redraw()


func set_disabled(value: bool) -> void:
	if disabled == value: return
	disabled = value
	queue_redraw()


func show_on_button(string_number: int, style: String, on_home_menu: bool) -> void:
	_button_style = style
	home_style = on_home_menu
	set_number(string_number)
	show()
	var button := get_parent() as Button
	var reserve_icon: bool = home_style and style not in ["vinyl", "staff"] and not _uses_ticket_shape(button) \
		and not button.get_parent().uses_rehearsal_layout()
	if reserve_icon and _caption_spacer == null:
		var image := Image.create(80, 44, false, Image.FORMAT_RGBA8)
		image.fill(Color.TRANSPARENT)
		_caption_spacer = ImageTexture.create_from_image(image)
	button.icon = _caption_spacer if reserve_icon else null
	position_in_button()


func hide_on_button() -> void:
	hide()
	var button := get_parent() as Button
	if button.icon == _caption_spacer: button.icon = null


func _uses_ticket_shape(button: Button) -> bool:
	return _button_style == "ticket" and button.theme_type_variation not in ["SettingsButton", "OnboardingPrimary"]


func position_in_button() -> void:
	var button := get_parent() as Button
	if home_style and button.get_parent().uses_rehearsal_layout():
		button.get_parent().position_rehearsal_badge(button, self)
		return
	var diameter := button.size.y * 0.616 + 2.0
	var left := 12.0
	var center_y := button.size.y * 0.5
	var is_ticket := _uses_ticket_shape(button)
	if is_ticket:
		diameter = ThemeLibrary.ticket_badge_diameter(button.size)
		var geometry := ThemeLibrary.ticket_button_geometry(button.size, diameter)
		left = geometry.badge_center_x - diameter * 0.5
		center_y = geometry.center_y
	elif home_style:
		var menu := button.get_parent()
		var reference_scale: float = menu.reference_scale()
		diameter = 72.0 * 0.616 * reference_scale + 2.0
		center_y = menu.content_center_y(button)
		if _button_style == "vinyl": left = 36.0 * reference_scale - diameter * 0.5
		if _button_style == "staff": left = 33.0 * reference_scale - diameter * 0.5
	custom_minimum_size = Vector2(diameter, diameter)
	size = custom_minimum_size
	var top := center_y - diameter * 0.5
	position = Vector2(left, top if is_ticket else maxf(0.0, top))


func _effective_disabled() -> bool:
	var button := get_parent() as BaseButton
	return disabled or (button != null and button.disabled)


func _effective_selected() -> bool:
	var button := get_parent() as Button
	return not _effective_disabled() and UISelection.is_selected(button)


func _process(delta: float) -> void:
	# BaseButton has no disabled-changed signal, so follow its state when used
	# directly as a child without requiring every caller to mirror that state.
	var current := _effective_disabled()
	if current != _last_disabled:
		_last_disabled = current
		queue_redraw()
	var selected := _effective_selected()
	if selected != _last_selected:
		_last_selected = selected
		queue_redraw()
	var next := move_toward(_selection_mix, 1.0 if selected else 0.0, delta / SELECTION_SECONDS)
	if not is_equal_approx(next, _selection_mix):
		_selection_mix = next
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_number_font = null
		queue_redraw()


func _style_id() -> String:
	var ancestor := get_parent()
	while ancestor != null:
		if "style_id" in ancestor: return str(ancestor.get("style_id"))
		if "ui_style" in ancestor: return str(ancestor.get("ui_style"))
		ancestor = ancestor.get_parent()
	return "ticket"


func _selection_amount() -> float:
	return smoothstep(0.0, 1.0, _selection_mix)


static func ink_bounds(font: Font, font_size: int, text: String) -> Rect2:
	# Advance widths include side bearings; ascent/descent includes unused space
	# above and below digits. Measure the shaped glyphs' visible atlas pixels so
	# the vertical baseline follows the chosen font's ink. Horizontal centering
	# uses the advance width in _draw(), because ink bounds make the "1" stem
	# look off-centre.
	var line := TextLine.new()
	line.add_string(text, font, font_size)
	var server := TextServerManager.get_primary_interface()
	var bounds := Rect2()
	var pen := Vector2.ZERO
	var found := false
	for glyph in server.shaped_text_get_glyphs(line.get_rid()):
		var font_rid: RID = glyph.font_rid
		var glyph_size := Vector2i(glyph.font_size, 0)
		var glyph_index: int = glyph.index
		var rect := Rect2()
		if font_rid.is_valid():
			rect = Rect2(server.font_get_glyph_offset(font_rid, glyph_size, glyph_index),
				server.font_get_glyph_size(font_rid, glyph_size, glyph_index))
		elif not (int(glyph.flags) & TextServer.GRAPHEME_IS_SPACE):
			# An unavailable glyph is drawn by TextServer as a codepoint box,
			# with no font RID. Preserve its space without querying a null font.
			var box_size := server.get_hex_code_box_size(glyph.font_size, glyph_index)
			rect = Rect2(Vector2(0, -box_size.y), box_size)
		if font_rid.is_valid() and rect.has_area():
			var texture_index := server.font_get_glyph_texture_idx(font_rid, glyph_size, glyph_index)
			var atlas := server.font_get_texture_image(font_rid, glyph_size, texture_index)
			var uv := server.font_get_glyph_uv_rect(font_rid, glyph_size, glyph_index)
			if atlas != null and uv.has_area() and not server.font_is_multichannel_signed_distance_field(font_rid):
				var used := atlas.get_region(Rect2i(uv)).get_used_rect()
				var pixel_scale := rect.size / uv.size
				rect.position += Vector2(used.position) * pixel_scale
				rect.size = Vector2(used.size) * pixel_scale
		for repeat_index in range(glyph.repeat):
			if rect.has_area():
				var placed := Rect2(rect.position + glyph.offset + pen, rect.size)
				bounds = bounds.merge(placed) if found else placed
				found = true
			pen.x += glyph.advance
	if not found:
		return Rect2(Vector2(0, -font.get_ascent(font_size)), font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size))
	return bounds


func _tint_reference(color: Color, accent: Color, style: String) -> Color:
	var source: Color = {"ticket": Color("e9bf7b"), "vinyl": Color("e9aa61"), "staff": Color("e7c18c")}[style]
	return Color.from_hsv(fposmod(color.h + accent.h - source.h, 1.0),
		clampf(color.s * accent.s / source.s, 0.0, 1.0), minf(1.0, color.v * accent.v / source.v), color.a)


func _ring_color(angle: float, accent: Color, style: String) -> Color:
	var idle := Color("ffdeb0")
	# All themes share the approved C ring, including its narrow pale-gold core.
	var active := Color("fff5a6").lerp(Color("ffffc6"), (sin(angle) + 1.0) * 0.5)
	if style == "vinyl":
		idle = Color("ffd596")
	elif style == "staff":
		idle = Color("d39c53")
	var color := idle.lerp(active, _selection_amount())
	var reflection := 0.975 + 0.018 * sin(angle * 3.0 + 0.6) + 0.007 * sin(angle * 7.0)
	return _tint_reference(Color(color * reflection, 1.0), accent, style)


func _draw_ring(center: Vector2, radius: float, accent: Color, style: String, ring_scale: float) -> void:
	if home_style and style == "ticket":
		draw_circle(center, radius, Color("100e0c"), true, -1.0, true)
	if _selection_mix > 0.0:
		var ember := _tint_reference(Color(1.0, 0.25, 0.005), accent, style)
		GlowStroke.badge_halo(get_canvas_item(), center, radius, ember, _selection_amount(), ring_scale)
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	for i in range(129):
		var angle := TAU * i / 128.0
		points.append(center + Vector2.from_angle(angle) * radius)
		colors.append(_ring_color(angle, accent, style))
	RenderingServer.canvas_item_add_polyline(get_canvas_item(), points, colors, 2.1 * ring_scale, true)


static func _numeral_font(style: String) -> SystemFont:
	if not _rehearsal_fonts.has(style):
		var face := SystemFont.new()
		face.font_names = PackedStringArray(["Verdana", "Arial"]) if style == "wayfinding" else PackedStringArray(["Arial", "Helvetica Neue"])
		face.font_weight = 700 if style in ["pedalboard", "laminated"] else 500
		_rehearsal_fonts[style] = face
	return _rehearsal_fonts[style]


func _draw_rehearsal_ring(center: Vector2, radius: float, style: String, ink: Color) -> Color:
	var selected := _selection_amount()
	var accent := get_theme_color("accent", "RehearsalHome")
	var fill := Color.TRANSPARENT
	var rim := ink
	match style:
		"pedalboard":
			if home_style:
				var dark := Color("2a261f")
				var cream := Color("f1e4c9")
				fill = dark.lerp(cream, selected)
				ink = cream.lerp(dark, selected)
				rim = Color("ede9df").lerp(Color("cfb893"), selected)
		"laminated":
			fill = Color("e5e9e0").lerp(accent.lightened(0.19), selected)
			fill.a = lerpf(0.27, 0.40, selected)
			rim = Color("526058", 0.56).lerp(Color(accent.darkened(0.4), 0.62), selected)
		"wayfinding":
			fill = Color("333534")
			ink = Color("f6e9d4")
			rim = Color.TRANSPARENT
	if not home_style:
		# Outside the home assembly the shortcut sits directly on the control.
		# Its ink and outline follow that live control instead of the badge plate.
		fill = Color.TRANSPARENT
		rim = ink if style == "pedalboard" else ink.lerp(accent, selected * 0.62)
	if fill.a > 0.0: draw_circle(center, radius, fill, true, -1.0, true)
	if rim.a > 0.0:
		var ring_width := radius * (0.05 if style == "pedalboard" and home_style else 0.075)
		draw_circle(center, radius, rim, false, maxf(0.75, ring_width), true)
	if home_style and style == "laminated":
		# Light catches the upper rim of the inset lens and exits at the opposite bevel.
		var unit := radius / 22.0
		draw_arc(center + Vector2(0.5, 0.65) * unit, radius + 0.65 * unit, -0.18, 2.02, 32,
			Color(0.10, 0.19, 0.17, 0.32), maxf(0.7, 1.15 * unit), true)
		draw_arc(center - Vector2(0.45, 0.55) * unit, radius - 0.15 * unit, 2.57, 5.96, 48,
			Color(0.95, 1.0, 0.98, lerpf(0.61, 0.94, selected)), maxf(0.85, 1.35 * unit), true)
		draw_arc(center, radius - 0.65 * unit, 0.49, 1.78, 21,
			Color(0.83, 1.0, 0.94, lerpf(0.30, 0.74, selected)), maxf(0.7, 1.1 * unit), true)
	return ink


func _draw() -> void:
	var button := get_parent() as Button
	var font: Font
	var font_size: int
	var color: Color
	var color_name := "font_disabled_color" if _effective_disabled() else "font_color"
	if button != null:
		font = button.get_theme_font("font")
		font_size = button.get_theme_font_size("font_size")
		color = button.get_theme_color(color_name)
	else:
		font = get_theme_font("font", "Button")
		font_size = get_theme_font_size("font_size", "Button")
		color = get_theme_color(color_name, "Button")
	var diameter := minf(size.x, size.y)
	if diameter <= 0.0 or font == null:
		return
	var center := size / 2.0
	var radius := maxf(0.0, diameter / 2.0 - 1.0)
	font_size = maxi(1, int(diameter * 0.65))
	var style := _style_id()
	var is_rehearsal := style in RehearsalHome.STYLES
	var simple_ring := style == "external" or (button != null and button.theme_type_variation == &"OnboardingPrimary")
	if is_rehearsal and home_style:
		if use_rehearsal_numerals:
			font = _numeral_font(style)
		font_size = maxi(1, roundi(diameter * (0.74 if style == "laminated" or style == "wayfinding" else 0.67)))
	if not _effective_disabled():
		if simple_ring:
			draw_circle(center, radius, color, false, maxf(1.0, diameter * 0.04), true)
		elif is_rehearsal:
			color = _draw_rehearsal_ring(center, radius, style, color)
		else:
			var accent := button.get_theme_color("caret_color", "LineEdit") if button != null else color
			_draw_ring(center, radius, accent, style, diameter / 48.0)
			var idle_number := Color("fff0cf")
			color = _tint_reference(idle_number.lerp(Color("fff4ba"), _selection_amount()), accent, style)
	else:
		draw_arc(center, radius, 0.0, TAU, 64, color, 1.8 if home_style else 1.5, true)
	if font != _number_font or font_size != _number_font_size or number != _number_value:
		_number_font = font
		_number_font_size = font_size
		_number_value = number
		_number_bounds = ink_bounds(font, font_size, str(number))
	# Center digits by their advance width, not their ink bounding box. The "1"
	# glyph's flag/base makes the ink box wider on one side; ink-centering then
	# leaves the vertical stem visibly off-centre. Advance centering puts all
	# tabular digits on the same optical centreline.
	var text := str(number)
	var text_origin := Vector2(0.0, roundf(center.y - _number_bounds.get_center().y))
	if not is_rehearsal and not simple_ring and not _effective_disabled() and _selection_mix > 0.0:
		var accent := button.get_theme_color("caret_color", "LineEdit") if button != null else color
		var ember := _tint_reference(Color(1.0, 0.24, 0.02), accent, style)
		for layer in [[6, 0.04], [4, 0.08], [2, 0.22]]:
			draw_string_outline(font, text_origin, text, HORIZONTAL_ALIGNMENT_CENTER, diameter,
				font_size, maxi(1, roundi(float(layer[0]) * diameter / 48.0)), Color(ember, float(layer[1]) * _selection_amount()))
	draw_string(font, text_origin, text, HORIZONTAL_ALIGNMENT_CENTER, diameter, font_size, color)
