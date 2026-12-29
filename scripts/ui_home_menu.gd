extends VBoxContainer
const GlowStroke = preload("res://scripts/ui_glow.gd")
const ButtonFeedback = preload("res://scripts/ui_button_feedback.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const Rehearsal = preload("res://scripts/ui_rehearsal_home.gd")
## Home menu container. The artwork follows reference geometry while the
## buttons and their captions stay bound to the real navigation actions.

@export var style_id := "ticket":
	set(value):
		if style_id == value:
			return
		if uses_rehearsal_layout():
			for child in get_children():
				if child is Label: child.self_modulate = Color.WHITE
		style_id = value
		_rehearsal.pressed_slot = -1
		if style_id == "external":
			$Title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			for button in _buttons():
				for state in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"]:
					button.remove_theme_stylebox_override(state)
			_sync_ticket_layers()
		var glass := get_node_or_null("LaminatedPlates") as Node2D
		if glass != null: glass.visible = style_id == "laminated"
		_rehearsal_selection.fill(0.0)
		if is_inside_tree() and get_parent() is Container:
			get_parent().queue_sort()
		queue_sort()
		queue_redraw()
		_queue_ticket_refresh()

const RECORD_TEXTURE_PATH := "res://assets/ui/record.png"
# The transparent image includes a small margin outside its visible rim.
const RECORD_RIM_PIXELS := 1180.0
const TICKET_FADE_SECONDS := 0.22
const TICKET_IDLE_DIM := 1.0
const VINYL_REFERENCE_SIZE := Vector2(1672.0, 941.0)
# The generated reference uses slightly eccentric circles. Measure each visible
# contour instead of forcing every ring through an inaccurate common centre.
const VINYL_REFERENCE_CENTER := Vector2(46.853, 515.537)
const VINYL_REFERENCE_TRACK_CENTERS := [Vector2(55.354, 513.424), Vector2(61.566, 515.395), VINYL_REFERENCE_CENTER, Vector2(138.652, 507.233)]
const VINYL_REFERENCE_RADII := [143.610, 213.918, 318.883, 437.634]
const VINYL_REFERENCE_BADGE_CENTER := Vector2(33.486, 521.720)
const VINYL_REFERENCE_BADGE_RADIUS := 376.146
const VINYL_REFERENCE_ROWS := [278.0, 354.5, 431.5, 511.0, 591.0, 671.0]
const VINYL_REFERENCE_PINS := [Vector2(263.0, 281.0), Vector2(325.5, 358.0), Vector2(355.0, 432.0), Vector2(365.0, 510.0), Vector2(357.5, 587.0), Vector2(330.5, 665.0)]
var _layout_pending := false
var _ticket_refresh_pending := false
var _record_art: RecordArtwork
var _vinyl_focus := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _rehearsal := Rehearsal.new()
var _rehearsal_selection := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _rehearsal_disabled: Array[bool] = [false, false, false, false, false, false]
var _rehearsal_base_font: Font
var _rehearsal_typeface: FontVariation
var _windows_caption_font: SystemFont
var _rehearsal_text_scale := 1.0
var _rehearsal_default_font := true


class RecordArtwork extends Node2D:
	var texture: Texture2D
	var texture_rect := Rect2()

	func _draw() -> void:
		if texture != null: draw_texture_rect(texture, texture_rect, false)


class TicketLayer extends Control:
	var box: StyleBox

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		show_behind_parent = true

	func _draw() -> void:
		if box != null:
			draw_style_box(box, Rect2(Vector2.ZERO, size))


func _ready() -> void:
	# Material belongs to the record alone. Its transparent outer ring, active
	# annular slice, text and badges are drawn independently above it.
	_record_art = RecordArtwork.new()
	_record_art.show_behind_parent = true
	add_child(_record_art, false, Node.INTERNAL_MODE_BACK)
	var shader := Shader.new()
	shader.code = """
shader_type canvas_item;
uniform vec4 record_accent : source_color = vec4(0.914, 0.667, 0.380, 1.0);
uniform bool recolor_record = false;
void fragment() {
	vec2 radial = (UV - vec2(0.5)) / (590.0 / 1240.0);
	vec2 position = radial * 318.883 + vec2(46.853, 515.537);
	float outer_distance = length(position - vec2(46.853, 515.537));
	float hole_distance = length(position - vec2(55.354, 513.424));
	float inside = max(hole_distance - 143.610, 0.0);
	float outside = max(318.883 - outer_distance, 0.0);
	float surface = inside / max(inside + outside, 0.001);
	// Sample only the groove surface. The source image's outer gold rim
	// would otherwise become a second, displaced outline below our track.
	float source_radius = mix(0.240, 0.965, clamp(surface, 0.0, 1.0));
	vec2 direction = normalize(radial + vec2(0.0001));
	vec2 sample_uv = vec2(0.5) + direction * source_radius * (590.0 / 1240.0);
	COLOR = texture(TEXTURE, sample_uv);
	// Remove the source's broad decorative rings; measured contours below
	// own the bright tracks and meet the selected slice without a seam.
	for (int i = 0; i < 3; i++) {
		float track = i == 0 ? 0.335 : (i == 1 ? 0.525 : 0.812);
		float blend = 1.0 - smoothstep(0.005, 0.020, abs(source_radius - track));
		vec2 step_uv = direction * 0.025 * (590.0 / 1240.0);
		vec4 nearby = (texture(TEXTURE, sample_uv - step_uv) + texture(TEXTURE, sample_uv + step_uv)) * 0.5;
		COLOR = mix(COLOR, nearby, blend);
	}
	if (recolor_record) {
		float value = max(COLOR.r, max(COLOR.g, COLOR.b));
		float tint_peak = max(record_accent.r, max(record_accent.g, record_accent.b));
		vec3 tint = record_accent.rgb / max(tint_peak, 0.001);
		COLOR.rgb = value * mix(vec3(1.0), tint, 0.86);
	}
	float edge = smoothstep(143.0, 144.2, hole_distance) * (1.0 - smoothstep(318.3, 319.5, outer_distance));
	float downward = clamp((position.y - 196.654) / 637.766, 0.0, 1.0);
	float fade = mix(0.92, 0.008, smoothstep(0.16, 0.87, downward));
	// The upper-left vinyl falls almost into black. Its grooves emerge
	// gradually toward the lit right edge, rather than a bright full disc.
	COLOR.rgb *= mix(0.12, 1.0, smoothstep(25.0, 200.0, position.x));
	COLOR.a *= edge * fade;
}
"""
	var record_material := ShaderMaterial.new()
	record_material.shader = shader
	_record_art.material = record_material
	# A parent re-sort can move this container after its children were laid
	# out (for example on resize or language change). Re-align the buttons to
	# the same record geometry after that move.
	if get_parent() is Container:
		get_parent().sort_children.connect(_queue_layout)


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		_queue_layout()
		_queue_ticket_refresh()
	elif what == NOTIFICATION_THEME_CHANGED:
		queue_redraw()
		_queue_ticket_refresh()


func _process(delta: float) -> void:
	if not is_visible_in_tree(): return
	if uses_rehearsal_layout():
		_update_rehearsal_selection(delta)
		return
	if style_id == "vinyl":
		var buttons := _buttons()
		for i in range(buttons.size()):
			var button := buttons[i]
			var active := UISelection.is_selected(button)
			var next := move_toward(_vinyl_focus[i], 1.0 if active else 0.0, delta / TICKET_FADE_SECONDS)
			if not is_equal_approx(next, _vinyl_focus[i]):
				_vinyl_focus[i] = next
				queue_redraw()
		return
	if style_id not in ["ticket", "staff"]:
		return
	var layer_prefix := "_Ticket" if style_id == "ticket" else "_Staff"
	for button in _buttons():
		var selected := button.get_node_or_null(layer_prefix + "Selected") as TicketLayer
		var idle := button.get_node_or_null(layer_prefix + "Idle") as TicketLayer
		if selected == null or idle == null:
			continue
		var active := UISelection.is_selected(button)
		var target := 1.0 if active else 0.0
		var progress := move_toward(float(button.get_meta("selection_progress", selected.modulate.a)), target, delta / TICKET_FADE_SECONDS)
		button.set_meta("selection_progress", progress)
		selected.modulate.a = smoothstep(0.0, 1.0, progress)
		var idle_opacity := 1.0 - selected.modulate.a if style_id == "staff" else 1.0
		idle.modulate.a = idle_opacity * (0.5 if button.disabled else 1.0)
		if style_id == "staff" and not is_equal_approx(float(button.get_meta("staff_caption_mix", -1.0)), selected.modulate.a):
			button.set_meta("staff_caption_mix", selected.modulate.a)
			button.add_theme_constant_override("outline_size", 3)
			button.add_theme_color_override("font_outline_color", Color(1.0, 0.20, 0.025, 0.18 * selected.modulate.a))
			apply_caption_color(button, selected.modulate.a)


func apply_caption_color(button: Button, amount: float = 0.0) -> void:
	var states := ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]
	if style_id == "pedalboard":
		var index := clampi(int(button.get_meta("string_shortcut", 1)) - 1, 0, 5)
		var blend := smoothstep(0.0, 1.0, _rehearsal_selection[index])
		var normal := get_theme_color("font_color", "HomeButton")
		var active := get_theme_color("selected_ink", "RehearsalHome")
		for state in states: button.add_theme_color_override(state, normal.lerp(active, blend))
		return
	if style_id != "staff":
		for state in states: button.remove_theme_color_override(state)
		return
	var ink := get_theme_color("font_color", "Button").lerp(get_theme_color("font_focus_color", "HomeButton"), amount)
	for state in states: button.add_theme_color_override(state, ink)


func _queue_ticket_refresh() -> void:
	if _ticket_refresh_pending or not is_inside_tree():
		return
	_ticket_refresh_pending = true
	_sync_ticket_layers.call_deferred()


func _make_ticket_layer(button: Button, layer_name: String) -> TicketLayer:
	var layer := TicketLayer.new()
	layer.name = layer_name
	button.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return layer


func _sync_ticket_layers() -> void:
	_ticket_refresh_pending = false
	if not is_inside_tree():
		return
	for button in _buttons():
		# Remove the previous skin's painters before adding the new ones. The
		# actual Button remains the only input, text and accessibility owner.
		for skin in ["ticket", "staff"]:
			if style_id == skin:
				continue
			var old_prefix := "_Ticket" if skin == "ticket" else "_Staff"
			for suffix in ["Idle", "Selected"]:
				var old_layer := button.get_node_or_null(old_prefix + suffix)
				if old_layer != null:
					old_layer.queue_free()
			var old_meta: String = skin + "_fade_styles"
			if button.has_meta(old_meta):
				for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
					button.remove_theme_stylebox_override(state)
				button.remove_meta(old_meta)
			if skin == "staff" and button.has_meta("staff_caption_mix"):
				button.remove_theme_constant_override("outline_size")
				button.remove_theme_color_override("font_outline_color")
				for state in ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
					button.remove_theme_color_override(state)
				button.remove_meta("staff_caption_mix")
		if style_id == "external": continue
		if style_id not in ["ticket", "staff"]:
			_align_caption(button)
			continue
		var prefix := "_Ticket" if style_id == "ticket" else "_Staff"
		var idle := button.get_node_or_null(prefix + "Idle") as TicketLayer
		var selected := button.get_node_or_null(prefix + "Selected") as TicketLayer
		if idle == null:
			idle = _make_ticket_layer(button, prefix + "Idle")
			idle.modulate = Color(TICKET_IDLE_DIM, TICKET_IDLE_DIM, TICKET_IDLE_DIM, 1.0)
		if selected == null:
			selected = _make_ticket_layer(button, prefix + "Selected")
			selected.modulate.a = 1.0 if UISelection.is_selected(button) else 0.0
			button.set_meta("selection_progress", selected.modulate.a)
		idle.box = get_theme_stylebox("normal", "Button")
		selected.box = get_theme_stylebox("hover" if style_id == "ticket" else "focus", "Button")
		if style_id == "staff":
			idle.modulate.a = (1.0 - selected.modulate.a) * (0.5 if button.disabled else 1.0)
		idle.queue_redraw()
		selected.queue_redraw()
		var meta := style_id + "_fade_styles"
		button.set_meta(meta, true)
		_align_caption(button)


func content_center_y(button: Button) -> float:
	# Both pairs of C's lines share this axis. Derive every row from it rather
	# than preserving tiny per-row offsets in the generated reference.
	if style_id == "pedalboard":
		# Keep text and string shortcuts aligned to the horizontal face when
		# the focus shoulder rises, inside a stable maximum-sized hit area.
		return (button.size.y + Rehearsal.PEDAL_SHOULDER * reference_scale()) * 0.5
	return button.size.y * 0.5


func _align_caption(button: Button) -> void:
	var base := StyleBoxEmpty.new()
	base.set_content_margin_all(12.0)
	if uses_rehearsal_layout():
		var index := clampi(int(button.get_meta("string_shortcut", 1)) - 1, 0, 5)
		var slot: Rect2 = Rehearsal.SLOTS[style_id][index]
		base.set_content_margin(SIDE_TOP, 1.0)
		base.set_content_margin(SIDE_BOTTOM, 1.0)
		base.set_content_margin(SIDE_LEFT, (float(Rehearsal.LABEL_X[style_id]) - slot.position.x) * reference_scale())
		var unused_width := 78.0 if style_id == "wayfinding" else 15.0
		base.set_content_margin(SIDE_RIGHT, unused_width * reference_scale())
	elif style_id == "ticket":
		var library = preload("res://scripts/ui_theme_library.gd")
		var inset: float = library.ticket_button_geometry(button.size, library.ticket_badge_diameter(button.size)).text_start
		base.set_content_margin(SIDE_LEFT, inset)
		base.set_content_margin(SIDE_RIGHT, inset)
	elif style_id == "staff":
		var badge := button.get_node("StringBadge") as Control
		base.set_content_margin(SIDE_LEFT, badge.get_rect().end.x + 22.0 * reference_scale())
	elif style_id == "vinyl":
		var geometry := _vinyl_geometry(_buttons())
		var badge := button.get_node("StringBadge") as Control
		var layout_scale: float = geometry.scale
		var outer_center: Vector2 = geometry.outer_center
		var radius: float = geometry.outer_radius
		var y := button.position.y + button.size.y * 0.5
		var right := outer_center.x + sqrt(maxf(0.0, radius * radius - pow(y - outer_center.y, 2.0)))
		base.set_content_margin(SIDE_LEFT, badge.position.x + badge.size.x + 12.0 * layout_scale)
		base.set_content_margin(SIDE_RIGHT, button.position.x + button.size.x - right + 12.0 * layout_scale)
	var empty := ButtonFeedback.caption_style(button, base, content_center_y(button) - button.size.y * 0.5)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, empty)


func _queue_layout() -> void:
	if _layout_pending:
		return
	_layout_pending = true
	_apply_arc_layout.call_deferred()


func _buttons() -> Array[Button]:
	var buttons: Array[Button] = []
	for child in get_children():
		if child is Button and child.visible:
			buttons.append(child)
	return buttons


func reference_scale() -> float:
	var viewport := get_viewport_rect().size
	if uses_rehearsal_layout(): return Rehearsal.reference_scale(viewport)
	# Preserve the selected 16:9 composition, while keeping the complete menu
	# within taller windows instead of scaling it from their height alone.
	return minf(viewport.y / VINYL_REFERENCE_SIZE.y, viewport.x / 1400.0)


func _vinyl_geometry(buttons: Array[Button]) -> Dictionary:
	if buttons.is_empty():
		return {}
	var layout_scale := reference_scale()
	return {"center": VINYL_REFERENCE_CENTER * layout_scale - global_position,
		"radius": VINYL_REFERENCE_RADII[2] * layout_scale,
		"outer_center": VINYL_REFERENCE_TRACK_CENTERS[3] * layout_scale - global_position,
		"outer_radius": VINYL_REFERENCE_RADII[3] * layout_scale,
		"badge_center": VINYL_REFERENCE_BADGE_CENTER * layout_scale - global_position,
		"badge_radius": VINYL_REFERENCE_BADGE_RADIUS * layout_scale, "scale": layout_scale}


func _apply_arc_layout() -> void:
	_layout_pending = false
	if not is_inside_tree():
		return
	if style_id == "external":
		if is_instance_valid(_record_art): _record_art.hide()
		return
	if uses_rehearsal_layout():
		_apply_rehearsal_layout()
		if is_instance_valid(_record_art): _record_art.hide()
		queue_redraw()
		return
	if style_id != "vinyl" and get_parent() is CenterContainer:
		var parent := get_parent() as CenterContainer
		var buttons := _buttons()
		var row_offset := buttons[0].position.x if not buttons.is_empty() else 0.0
		var target := 0.263 if style_id == "ticket" else 0.171
		position.x = clampf(parent.size.x * target - row_offset, 0.0, maxf(0.0, parent.size.x - size.x))
		var rise := 0.067 if style_id == "ticket" else 0.05
		position.y = maxf(0.0, (parent.size.y - size.y) * 0.5 - parent.size.y * rise)
		for child in get_children():
			if child is Label:
				child.position.x = row_offset
				child.position.y = 8.0 if style_id == "ticket" else -8.0
				child.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				child.add_theme_font_size_override("font_size", 44)
				break
		# Match the selected compositions directly instead of inheriting the
		# VBox's default row spacing, which compressed A and stretched C.
		var layout_scale := reference_scale()
		for i in range(buttons.size()):
			var button := buttons[i]
			var reference_x := 457.0 if style_id == "ticket" else 308.0
			var reference_y := 241.0 + 77.5 * i if style_id == "ticket" else 255.0 + (430.0 / 6.0) * i
			var reference_height := 72.0 if style_id == "ticket" else 430.0 / 6.0
			button.custom_minimum_size.y = reference_height * layout_scale
			button.size.y = reference_height * layout_scale
			button.position = Vector2(reference_x * layout_scale, reference_y * layout_scale) - global_position
			var font_size := maxi(1, floori(24.0 * layout_scale))
			if button.get_theme_font_size("font_size") != font_size: button.add_theme_font_size_override("font_size", font_size)
		for child in get_children():
			if child is Label:
				child.position = Vector2(460.0 if style_id == "ticket" else 313.0, 151.0 if style_id == "ticket" else 149.0) * layout_scale - global_position
				child.add_theme_font_size_override("font_size", maxi(1, roundi((46.0 if style_id == "ticket" else 39.0) * layout_scale)))
				break
	if style_id == "vinyl":
		if get_parent() is CenterContainer:
			var parent := get_parent() as CenterContainer
			var centered_x := maxf(0.0, (parent.size.x - size.x) * 0.5)
			position.x = maxf(0.0, centered_x - minf(120.0, parent.size.x * 0.10))
			var centered_y := maxf(0.0, (parent.size.y - size.y) * 0.5)
			position.y = maxf(0.0, centered_y - 30.0)
		var buttons := _buttons()
		var geometry := _vinyl_geometry(buttons)
		if not geometry.is_empty():
			var layout_scale: float = geometry.scale
			var badge_radius: float = geometry.badge_radius
			var badge_center: Vector2 = geometry.badge_center
			for i in range(buttons.size()):
				var button := buttons[i]
				button.custom_minimum_size.y = 70.0 * layout_scale
				button.size.y = 70.0 * layout_scale
				var y: float = VINYL_REFERENCE_ROWS[i] * layout_scale - global_position.y
				var dy := y - badge_center.y
				var badge_x := badge_center.x + sqrt(maxf(0.0, badge_radius * badge_radius - dy * dy))
				var badge := button.get_node("StringBadge") as Control
				button.position = Vector2(badge_x - badge.get_rect().get_center().x, y - button.size.y * 0.5)
				var circle: Vector2 = geometry.outer_center
				var right: float = circle.x + sqrt(maxf(0, pow(float(geometry.outer_radius), 2) - pow(y - circle.y, 2)))
				var available: float = right - button.position.x - badge.position.x - badge.size.x - 24.0 * layout_scale
				var font := button.get_theme_font("font")
				var font_size := maxi(1, floori(20.0 * layout_scale))
				while font_size > 1 and font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > available - 2.0:
					font_size -= 1
				if button.get_theme_font_size("font_size") != font_size: button.add_theme_font_size_override("font_size", font_size)
				_align_caption(button)
		# Keep the title with the record/menu cluster instead of centering it
		# in the wide container that leaves room for the stage on the right.
		for child in get_children():
			if child is Label:
				var layout_scale: float = geometry.scale
				child.position = Vector2(187.0 * layout_scale - global_position.x, 170.0 * layout_scale - global_position.y)
				child.size.x = 420.0 * layout_scale
				child.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				child.add_theme_font_size_override("font_size", maxi(1, roundi(35.0 * layout_scale)))
				break
	if is_instance_valid(_record_art):
		_record_art.visible = style_id == "vinyl"
	queue_redraw()


func _draw() -> void:
	if uses_rehearsal_layout():
		_rehearsal.paint(self, style_id, _rehearsal_selection, _rehearsal_disabled, _rehearsal_default_font)
		return
	if style_id == "ticket":
		_draw_ticket_title_rule()
	if style_id != "vinyl":
		return
	var buttons := _buttons()
	var geometry := _vinyl_geometry(buttons)
	if geometry.is_empty():
		return
	var center: Vector2 = geometry.center
	var radius: float = geometry.radius
	var outer: float = geometry.outer_radius
	var layout_scale: float = geometry.scale
	var accent := get_theme_color("caret_color", "LineEdit")
	var record_material := _record_art.material as ShaderMaterial
	record_material.set_shader_parameter("record_accent", accent)
	record_material.set_shader_parameter("recolor_record", not accent.is_equal_approx(Color("e9aa61")))
	var rule_start := Vector2(187.0, 211.0) * layout_scale - global_position
	var rule_gold := accent.lightened(0.40)
	draw_polyline_colors(PackedVector2Array([rule_start, rule_start + Vector2(65.0 * layout_scale, 0), rule_start + Vector2(95.0 * layout_scale, 0)]),
		PackedColorArray([rule_gold, rule_gold, Color(accent, 0.0)]), 2.0 * layout_scale, true)
	# The texture is the complete transparent record generated from the B
	# reference. Scale by its visible rim rather than transparent padding.
	if _record_art.texture == null: _record_art.texture = load(RECORD_TEXTURE_PATH) as Texture2D
	var image_size := _record_art.texture.get_size()
	var scale_factor := radius * 2.0 / RECORD_RIM_PIXELS
	var target_size := image_size * scale_factor
	var texture_rect := Rect2(center - target_size * 0.5, target_size)
	_record_art.texture_rect = texture_rect
	_record_art.queue_redraw()
	# The fourth track encloses the whole menu; the menu is a transparent
	# annular band of the same record rather than a panel beside the rim.
	_draw_vinyl_band(center, radius, outer, Color(0.025, 0.013, 0.006, 0.38))
	for track in range(4):
		var track_center: Vector2 = VINYL_REFERENCE_TRACK_CENTERS[track] * layout_scale - global_position
		_draw_vinyl_track(track_center, VINYL_REFERENCE_RADII[track] * layout_scale, track, accent, layout_scale)
	_draw_vinyl_upper_arc(accent, layout_scale)
	for i in range(buttons.size()):
		var button := buttons[i]
		var y := button.position.y + button.size.y * 0.5
		if _vinyl_focus[i] > 0.0:
				_draw_vinyl_selection(center, radius, outer, y, layout_scale, accent, smoothstep(0.0, 1.0, _vinyl_focus[i]))
		var pin: Vector2 = VINYL_REFERENCE_PINS[i] * layout_scale - global_position
		draw_circle(pin, 4.2 * layout_scale, Color(accent.lightened(0.35), 1.0), true)
		draw_circle(pin, 2.25 * layout_scale, Color(0.02, 0.014, 0.01, 1.0), true)


func uses_rehearsal_layout() -> bool:
	return style_id in Rehearsal.STYLES


func set_home_press(button: Button, motion: Transform2D) -> void:
	if not uses_rehearsal_layout(): return
	# The plates use the reference frame, while the captions use button-local units.
	_rehearsal.pressed_slot = int(button.get_meta("menu_string")) - 1 if motion != Transform2D.IDENTITY else -1
	var frame := Transform2D(0.0, Vector2.ONE * reference_scale(), 0.0,
		Rehearsal.reference_origin(get_viewport_rect().size) - global_position - button.position)
	_rehearsal.plate_motion = frame.affine_inverse() * motion * frame
	queue_redraw()


func set_rehearsal_typography(scale_factor: float, default_font: bool) -> void:
	if is_equal_approx(_rehearsal_text_scale, scale_factor) and _rehearsal_default_font == default_font: return
	_rehearsal_text_scale = scale_factor
	_rehearsal_default_font = default_font
	if uses_rehearsal_layout(): _queue_layout()


func _rehearsal_font_size(font: Font, text: String, intended: float, bounds: Vector2) -> int:
	var font_size := maxi(1, roundi(intended * _rehearsal_text_scale))
	while font_size > 1 and (font.get_height(font_size) > bounds.y
			or font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > bounds.x):
		font_size -= 1
	return font_size


func _rehearsal_caption_font(base_font: Font) -> Font:
	if not _rehearsal_default_font:
		return base_font
	if OS.has_feature("windows"):
		if TranslationServer.get_locale() != "zh_CN":
			return base_font
		# Use a regular Chinese UI face directly. Emboldening the system fallback
		# made the smaller gaps in Chinese glyphs disappear on Windows.
		if _windows_caption_font == null:
			_windows_caption_font = SystemFont.new()
			_windows_caption_font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI"])
		return _windows_caption_font
	if base_font != _rehearsal_base_font:
		_rehearsal_base_font = base_font
		_rehearsal_typeface = FontVariation.new()
		_rehearsal_typeface.base_font = base_font
	_rehearsal_typeface.variation_embolden = Rehearsal.LABEL_WEIGHT[style_id]
	return _rehearsal_typeface


func _apply_rehearsal_layout() -> void:
	var layout_scale := reference_scale()
	var origin := Rehearsal.reference_origin(get_viewport_rect().size) - global_position
	var base_font := get_theme_default_font()
	var font := _rehearsal_caption_font(base_font)
	for button in _buttons():
		var index := clampi(int(button.get_meta("string_shortcut", 1)) - 1, 0, 5)
		var slot: Rect2 = Rehearsal.SLOTS[style_id][index]
		button.custom_minimum_size = Vector2.ZERO
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_font_override("font", font)
		var text_left := float(Rehearsal.LABEL_X[style_id]) - slot.position.x
		var text_right := 78.0 if style_id == "wayfinding" else 15.0
		var text_area := (slot.size - Vector2(text_left + text_right, 14.0)) * layout_scale
		var font_size := _rehearsal_font_size(font, button.text, float(Rehearsal.LABEL_SIZE[style_id]) * layout_scale, text_area)
		button.add_theme_font_size_override("font_size", font_size)
		_align_caption(button)
		var shoulder := Rehearsal.PEDAL_SHOULDER if style_id == "pedalboard" else 0.0
		button.position = origin + (slot.position - Vector2(0, shoulder)) * layout_scale
		button.size = (slot.size + Vector2(0, shoulder)) * layout_scale
		if style_id == "pedalboard": apply_caption_color(button)
		var badge := button.get_node_or_null("StringBadge") as Control
		if badge != null: position_rehearsal_badge(button, badge)
	for child in get_children():
		if child is Label:
			var title_rect: Rect2 = Rehearsal.TITLE_BOUNDS[style_id]
			child.position = origin + title_rect.position * layout_scale
			child.size = title_rect.size * layout_scale
			child.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			var title_font_size := _rehearsal_font_size(base_font, child.text, 52.0 * layout_scale, title_rect.size * layout_scale)
			child.add_theme_font_size_override("font_size", title_font_size)
			var hand_lettered := _rehearsal_default_font and _rehearsal.title_texture(style_id) != null
			child.self_modulate.a = 0.0 if hand_lettered else 1.0
			break


func position_rehearsal_badge(button: Button, badge: Control) -> void:
	var index := clampi(int(button.get_meta("string_shortcut", 1)) - 1, 0, 5)
	var slot: Rect2 = Rehearsal.SLOTS[style_id][index]
	var diameter := float(Rehearsal.BADGE_SIZE[style_id]) * reference_scale()
	var center_x := (Rehearsal.badge_center_x(style_id, index) - slot.position.x) * reference_scale()
	badge.use_rehearsal_numerals = _rehearsal_default_font
	badge.custom_minimum_size = Vector2.ONE * diameter
	badge.size = badge.custom_minimum_size
	badge.position = Vector2(center_x, content_center_y(button)) - badge.size * 0.5
	badge.queue_redraw()


func _update_rehearsal_selection(delta: float) -> void:
	var changed := false
	for button in _buttons():
		var index := clampi(int(button.get_meta("string_shortcut", 1)) - 1, 0, 5)
		var target := 1.0 if UISelection.is_selected(button) else 0.0
		var amount := move_toward(_rehearsal_selection[index], target, delta / TICKET_FADE_SECONDS)
		if not is_equal_approx(amount, _rehearsal_selection[index]) or _rehearsal_disabled[index] != button.disabled:
			changed = true
			_rehearsal_selection[index] = amount
			_rehearsal_disabled[index] = button.disabled
			if style_id == "pedalboard": apply_caption_color(button)
	if changed: queue_redraw()


func _draw_ticket_title_rule() -> void:
	var layout_scale := reference_scale()
	var center := Vector2(622.0, 213.0) * layout_scale - global_position
	var accent := get_theme_color("caret_color", "LineEdit")
	for direction in [-1.0, 1.0]:
		draw_line(center + Vector2(direction * 22.0 * layout_scale, 0), center + Vector2(direction * 155.0 * layout_scale, 0), Color(accent, 0.45), 1.0, true)
	for direction in [-1.0, 1.0]:
		var dot := center + Vector2(direction * 22.0 * layout_scale, 0)
		draw_circle(dot, 1.35 * layout_scale, accent.lightened(0.1), true)
	_draw_ticket_title_record(center, layout_scale, accent)


func _draw_ticket_title_record(center: Vector2, layout_scale: float, accent: Color) -> void:
	# The reference uses a small polished brass spindle, not a black LP.
	# Opposed highlights follow the metal face; its central hole stays clear.
	draw_circle(center, 14.5 * layout_scale, Color(accent, 0.09), true)
	for i in range(96):
		var points := PackedVector2Array([center])
		var colors := PackedColorArray([Color(accent.r * 0.50, accent.g * 0.32, accent.b * 0.12)])
		for step in [i, i + 1]:
			var angle: float = TAU * step / 96.0
			var reflection := pow(absf(cos(angle - 0.62)), 3.5)
			var dark := Color(accent.r * 0.42, accent.g * 0.24, accent.b * 0.08)
			var bright := Color(minf(accent.r * 1.10, 1.0), minf(accent.g * 1.10, 1.0), accent.b * 0.92)
			points.append(center + Vector2.from_angle(angle) * 13.4 * layout_scale)
			colors.append(dark.lerp(bright, reflection))
		draw_polygon(points, colors)
	draw_arc(center, 13.4 * layout_scale, 0, TAU, 96, Color(accent.lightened(0.2), 0.82), 0.8 * layout_scale, true)
	draw_circle(center + Vector2(0, 0.4) * layout_scale, 5.1 * layout_scale, Color(0.055, 0.018, 0.005), true)
	draw_arc(center + Vector2(0, 0.4) * layout_scale, 5.1 * layout_scale, 0.2, 2.8, 24, Color(accent, 0.7), 0.65 * layout_scale, true)
	draw_circle(center + Vector2(-1.1, -1.1) * layout_scale, 1.45 * layout_scale, Color(accent.lightened(0.65), 0.8), true)


func _vinyl_opacity(y: float, center: Vector2, radius: float) -> float:
	return lerpf(0.92, 0.008, smoothstep(0.16, 0.87, clampf((y - center.y + radius) / (radius * 2.0), 0.0, 1.0)))


func _draw_vinyl_track(center: Vector2, radius: float, track: int, accent: Color, layout_scale: float) -> void:
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	var golden := Color(minf(accent.r * 1.06, 1.0), minf(accent.g * 1.09, 1.0), accent.b * 1.12)
	for i in range(513):
		var point := center + Vector2.from_angle(TAU * i / 512.0) * radius
		var reference := (point + global_position) / layout_scale
		var reflected := smoothstep(55.0, 205.0, reference.x)
		var alpha := 1.0
		match track:
			0:
				alpha = reflected * lerpf(1.0, 0.26, smoothstep(540.0, 645.0, reference.y))
			1:
				alpha = reflected * (0.28 + 0.48 * exp(-pow((reference.y - 402.0) / 88.0, 2.0)))
			2:
				alpha = reflected * (0.83 + 0.12 * sin(reference.y * 0.025))
			3:
				alpha = (0.15 + 0.58 * exp(-pow((reference.y - 326.0) / 62.0, 2.0)))
				alpha *= smoothstep(235.0, 239.0, reference.y)
				# The first row now has a complete idle outer rim. Fade only this
				# short section away beneath its independently traced selected rim.
				var first_section := 1.0 - smoothstep(309.0, 312.0, reference.y)
				alpha *= 1.0 - first_section * smoothstep(0.0, 1.0, _vinyl_focus[0])
		alpha *= 1.0 - smoothstep(706.0 if track == 0 else 724.0, 750.0 if track == 0 else 776.0, reference.y)
		points.append(point)
		colors.append(Color(golden, alpha))
	draw_polyline_colors(points, colors, (1.35 if track == 2 else 1.0) * layout_scale, true)


func _draw_vinyl_upper_arc(accent: Color, layout_scale: float) -> void:
	# This short crown ends at the first cut. It is not an extra full circle
	# across the screen above the reference's title.
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	for i in range(97):
		var angle := lerpf(-PI * 0.55, -0.74, i / 96.0)
		var reference := Vector2(79.355, 477.847) + Vector2.from_angle(angle) * 351.907
		points.append(reference * layout_scale - global_position)
		colors.append(Color(accent, smoothstep(65.0, 175.0, reference.x) * 0.72))
	draw_polyline_colors(points, colors, 0.9 * layout_scale, true)


func _vinyl_outer_center(center: Vector2, layout_scale: float) -> Vector2:
	return center + (VINYL_REFERENCE_TRACK_CENTERS[3] - VINYL_REFERENCE_CENTER) * layout_scale


func _draw_vinyl_band(center: Vector2, inner: float, outer: float, color: Color) -> void:
	var layout_scale := reference_scale()
	var outer_center := _vinyl_outer_center(center, layout_scale)
	# Both edges are sampled at a common height. The quiet material begins
	# below the top cut and fades away along the lower arc.
	for i in range(96):
		var y0 := (240.0 + (775.0 - 240.0) * i / 96.0) * layout_scale - global_position.y
		var y1 := (240.0 + (775.0 - 240.0) * (i + 1) / 96.0) * layout_scale - global_position.y
		var points := PackedVector2Array()
		for side in [[center, inner, y0], [outer_center, outer, y0], [outer_center, outer, y1], [center, inner, y1]]:
			var circle: Vector2 = side[0]
			var r: float = side[1]
			var y: float = side[2]
			var x := circle.x + sqrt(maxf(0.0, r * r - pow(y - circle.y, 2.0)))
			if circle == center:
				var top_cut_x := ((269.3 - (y + global_position.y) / layout_scale) / 0.0664) * layout_scale - global_position.x
				x = maxf(x, top_cut_x)
			points.append(Vector2(x, y))
		var colors := PackedColorArray()
		for point in points:
			colors.append(Color(color, color.a * _vinyl_opacity(point.y, center, inner)))
		draw_polygon(points, colors)


func _vinyl_cut_angle(center: Vector2, radius: float, slope: float, intercept: float) -> float:
	return atan(slope) + asin(clampf((slope * center.x + intercept - center.y) / (radius * sqrt(1.0 + slope * slope)), -1.0, 1.0))


func _vinyl_top_y(x: float, row_y: float, layout_scale: float) -> float:
	var reference_x := (x + global_position.x) / layout_scale
	var reference_row := (row_y + global_position.y) / layout_scale
	# Interior separators stay parallel. Reusing the crown's slanted cut on
	# every row made the gap after row one pinch into a sharp wedge.
	if absf(reference_row - VINYL_REFERENCE_ROWS[0]) >= 1.0:
		return row_y - 32.0 * layout_scale
	# The lit upper cut has a shallow bow (about 1.5 px), measurable in the
	# approved image. A straight chord misses its centre even at equal size.
	var reference_y := 0.000119282891 * reference_x * reference_x - 0.146760305 * reference_x + 280.695935
	return (reference_y + reference_row - VINYL_REFERENCE_ROWS[0]) * layout_scale - global_position.y


func _vinyl_top_angle(center: Vector2, radius: float, row_y: float, layout_scale: float) -> float:
	var low := -PI * 0.5
	var high := PI * 0.5
	for step in range(24):
		var middle := (low + high) * 0.5
		var point := center + Vector2.from_angle(middle) * radius
		if point.y > _vinyl_top_y(point.x, row_y, layout_scale):
			high = middle
		else:
			low = middle
	return (low + high) * 0.5


func _vinyl_selection_geometry(center: Vector2, inner: float, outer: float, y: float, layout_scale: float) -> Dictionary:
	# The reference's first selected cut is inset from the main disc rim.
	# Its two lit arcs were traced independently (subpixel fit residuals),
	# instead of falsely snapping them onto the disc's different circles.
	var first_row_y := VINYL_REFERENCE_ROWS[0] * layout_scale - global_position.y
	if absf(y - first_row_y) < layout_scale:
		return {"inner_center": Vector2(61.725, 506.852) * layout_scale - global_position,
			"inner_radius": 313.480 * layout_scale,
			"outer_center": Vector2(233.136, 450.079) * layout_scale - global_position,
			"outer_radius": 328.836 * layout_scale}
	return {"inner_center": center, "inner_radius": inner + 11.0 * layout_scale,
		"outer_center": _vinyl_outer_center(center, layout_scale), "outer_radius": outer}


func _vinyl_slice(center: Vector2, inner: float, outer: float, y: float, layout_scale: float) -> PackedVector2Array:
	var shape := _vinyl_selection_geometry(center, inner, outer, y, layout_scale)
	var inner_center: Vector2 = shape.inner_center
	var outer_center: Vector2 = shape.outer_center
	var inside: float = shape.inner_radius
	var outside: float = shape.outer_radius
	var bottom := y + 32.0 * layout_scale
	var inner_top := _vinyl_top_angle(inner_center, inside, y, layout_scale)
	var outer_top := _vinyl_top_angle(outer_center, outside, y, layout_scale)
	var inner_bottom := _vinyl_cut_angle(inner_center, inside, 0.0, bottom)
	var outer_bottom := _vinyl_cut_angle(outer_center, outside, 0.0, bottom)
	var top_left := inner_center + Vector2.from_angle(inner_top) * inside
	var top_right := outer_center + Vector2.from_angle(outer_top) * outside
	var points := PackedVector2Array()
	for i in range(25):
		var x := lerpf(top_left.x, top_right.x, i / 24.0)
		points.append(Vector2(x, _vinyl_top_y(x, y, layout_scale)))
	for i in range(1, 25):
		points.append(outer_center + Vector2.from_angle(lerpf(outer_top, outer_bottom, i / 24.0)) * outside)
	for i in range(25):
		points.append(inner_center + Vector2.from_angle(lerpf(inner_bottom, inner_top, i / 24.0)) * inside)
	# Numerical circle/curve intersection leaves a microscopic final edge;
	# close it exactly so thick glow joins cannot turn it into a miter spike.
	points[points.size() - 1] = points[0]
	return points


func _vinyl_selection_point(center: Vector2, inner: float, outer: float, y: float, layout_scale: float, across: float, down: float) -> Vector2:
	var shape := _vinyl_selection_geometry(center, inner, outer, y, layout_scale)
	var inside_center: Vector2 = shape.inner_center
	var circle := inside_center.lerp(shape.outer_center, across)
	var radius := lerpf(shape.inner_radius, shape.outer_radius, across)
	var top := _vinyl_top_angle(circle, radius, y, layout_scale)
	var bottom := _vinyl_cut_angle(circle, radius, 0.0, y + 32.0 * layout_scale)
	return circle + Vector2.from_angle(lerpf(top, bottom, down)) * radius


func _vinyl_surface_color(across: float, down: float, accent: Color, opacity: float) -> Color:
	# A black-brown surface with grazing reflection on the right and at the
	# cut edges; a single flat amber polygon loses the reference's depth.
	var reflection := 0.14 + 0.30 * smoothstep(0.25, 0.95, across)
	reflection += 0.14 * exp(-down * 10.0) + 0.04 * exp(-(1.0 - down) * 8.0)
	reflection += 0.008 * sin(across * 37.0 + down * 19.0)
	var tint := Color(accent.r / 0.914, accent.g / 0.667, accent.b / 0.380)
	return Color(reflection * tint.r, reflection * 0.58 * tint.g, reflection * 0.24 * tint.b, opacity * 0.96)


func _draw_vinyl_selection(center: Vector2, inner: float, outer: float, y: float, layout_scale: float, accent: Color, opacity: float) -> void:
	for column in range(20):
		for row in range(8):
			var points := PackedVector2Array()
			var colors := PackedColorArray()
			for offset in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
				var across: float = (column + offset.x) / 20.0
				var down: float = (row + offset.y) / 8.0
				points.append(_vinyl_selection_point(center, inner, outer, y, layout_scale, across, down))
				colors.append(_vinyl_surface_color(across, down, accent, opacity))
			draw_polygon(points, colors)
	var outline := _vinyl_slice(center, inner, outer, y, layout_scale)
	var samples := PackedVector2Array([outline[0]])
	for i in range(1, outline.size()):
		var steps := maxi(1, int(ceil(outline[i - 1].distance_to(outline[i]) / (3.0 * layout_scale))))
		for step in range(1, steps + 1):
			samples.append(outline[i - 1].lerp(outline[i], float(step) / steps))
	GlowStroke.draw(get_canvas_item(), samples, accent, opacity)
	var shape := _vinyl_selection_geometry(center, inner, outer, y, layout_scale)
	var top_right := _vinyl_selection_point(center, inner, outer, y, layout_scale, 1.0, 0.0)
	for layer in [[9.0, 0.12], [5.0, 0.26], [2.7, 0.50], [1.7, 1.0]]:
		var colors := PackedColorArray()
		for point in samples:
			var across := clampf((point.x - outline[0].x) / maxf(top_right.x - outline[0].x, 1.0), 0.0, 1.0)
			var top_y := _vinyl_top_y(point.x, y, layout_scale)
			var down := clampf((point.y - top_y) / maxf(y + 32.0 * layout_scale - top_y, 1.0), 0.0, 1.0)
			var hotspot := exp(-pow((across - lerpf(0.78, 0.90, down)) / 0.30, 2.0))
			var on_arc := absf(point.distance_to(shape.outer_center) - float(shape.outer_radius)) < layout_scale or absf(point.distance_to(shape.inner_center) - float(shape.inner_radius)) < layout_scale
			var irregular := 0.94 + 0.04 * sin(point.x / layout_scale * 0.087) + 0.02 * sin(point.y / layout_scale * 0.173)
			var gold := Color(minf(accent.r * 1.15, 1.0), minf(accent.g * 1.27, 1.0), minf(accent.b * 1.40, 1.0))
			var upper_white := 0.82 * smoothstep(0.48, 0.76, across) * (1.0 - smoothstep(0.94, 1.08, across))
			var lower_white := 0.10 + 0.72 * smoothstep(0.65, 0.90, across)
			var white_reflection := 0.28 * hotspot if on_arc else lerpf(upper_white, lower_white, down)
			# Only the narrow specular core approaches white. A white broad
			# layer reads as glass; the reference's fringe stays orange-red.
			if float(layer[0]) > 2.7:
				gold = accent.lerp(Color(1.0, 0.22, 0.035), 0.65)
			else:
				gold = gold.lerp(Color.WHITE, white_reflection if float(layer[0]) < 2.0 else white_reflection * 0.20)
			colors.append(Color(gold, opacity * float(layer[1]) * (0.86 + 0.14 * hotspot) * irregular))
		draw_polyline_colors(samples, colors, float(layer[0]) * layout_scale, true)
