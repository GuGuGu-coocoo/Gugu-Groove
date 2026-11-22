extends Control
## Paint button states independently of native focus so their light can fade.
const Badge = preload("res://scripts/string_badge.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
const FADE_SECONDS := 0.22
var _progress := 0.0
var _idle: StateLayer
var _selected: StateLayer
var _disabled_box: StyleBox
var _normal_box: StyleBox
var _caption: MultilineCaption

class StateLayer extends Control:
	var box: StyleBox
	func _draw() -> void:
		if box != null: draw_style_box(box, Rect2(Vector2.ZERO, size))


class MultilineCaption extends Control:
	func _notification(what: int) -> void:
		if what in [NOTIFICATION_RESIZED, NOTIFICATION_THEME_CHANGED]: queue_redraw()

	func _draw() -> void:
		var button := get_parent().get_parent() as Button
		var font := button.get_theme_font("font")
		var color := button.get_theme_color("font_disabled_color" if button.disabled else "font_color")
		var lines: Array = get_parent().caption_layout()
		for line in lines:
			if line.has("width") and line.ink.size.x > line.width:
				var clipped := TextLine.new()
				clipped.add_string(line.text, font, int(line.font_size))
				clipped.width = line.width
				clipped.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				clipped.draw(get_canvas_item(), line.origin - Vector2(0, clipped.get_line_ascent()), color)
			else:
				draw_string(font, line.origin, line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(line.font_size), color)


func caption_layout() -> Array[Dictionary]:
	var button := get_parent() as Button
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	var secondary_size := maxi(1, roundi(font_size * clampf(float(button.get_meta("caption_secondary_ratio", 1.0)), 0.0, 1.0)))
	var lines: Array[Dictionary] = []
	var union := Rect2()
	var index := 0
	var baseline_y := 0.0
	for text in button.text.split("\n"):
		var line_size := font_size if index == 0 else secondary_size
		var bounds := Badge.ink_bounds(font, line_size, text)
		var baseline := Vector2(0, baseline_y)
		var placed := Rect2(baseline + bounds.position, bounds.size)
		union = placed if index == 0 else union.merge(placed)
		lines.append({"text": text, "ink": bounds, "baseline": baseline, "font_size": line_size})
		baseline_y += font.get_height(line_size)
		index += 1
	var offset_y := button.size.y * 0.5 - union.get_center().y
	for line in lines:
		var bounds: Rect2 = line.ink
		var origin := Vector2(button.size.x * 0.5 - bounds.get_center().x, offset_y + float(line.baseline.y)).round()
		if button.has_meta("song") and button.alignment == HORIZONTAL_ALIGNMENT_LEFT:
			var frame := button.get_theme_stylebox("normal")
			origin.x = frame.get_content_margin(SIDE_LEFT)
			line["width"] = maxf(0, button.size.x - origin.x - frame.get_content_margin(SIDE_RIGHT))
		line["origin"] = origin
		line["bounds"] = Rect2(origin + bounds.position, bounds.size)
	return lines


static func caption_style(button: Button, base: StyleBox, center_offset: float = 0.0) -> StyleBoxEmpty:
	if "\n" in button.text:
		var multiline := StyleBoxEmpty.new()
		for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
			multiline.set_content_margin(side, base.get_content_margin(side))
		return multiline
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	var bounds := Badge.ink_bounds(font, font_size, button.text)
	var advance := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var dx := -bounds.position.x if button.alignment == HORIZONTAL_ALIGNMENT_LEFT else advance * 0.5 - bounds.get_center().x
	var dy := center_offset - (font.get_ascent(font_size) - font.get_height(font_size) * 0.5 + bounds.get_center().y)
	var box := StyleBoxEmpty.new()
	box.set_content_margin(SIDE_LEFT, base.get_content_margin(SIDE_LEFT) + dx)
	box.set_content_margin(SIDE_RIGHT, base.get_content_margin(SIDE_RIGHT) - dx)
	box.set_content_margin(SIDE_TOP, base.get_content_margin(SIDE_TOP) + dy)
	box.set_content_margin(SIDE_BOTTOM, base.get_content_margin(SIDE_BOTTOM) - dy)
	return box


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	show_behind_parent = true


func _make_layer() -> StateLayer:
	var layer := StateLayer.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return layer


func configure(normal: StyleBox, selected: StyleBox, disabled: StyleBox, safe_left: float = 0.0, safe_right: float = 0.0) -> void:
	if _idle == null:
		_idle = _make_layer()
		_selected = _make_layer()
	_normal_box = normal
	_disabled_box = disabled
	_idle.box = normal
	_selected.box = selected
	_idle.queue_redraw()
	_selected.queue_redraw()
	var button := get_parent() as Button
	UISelection.bind_pointer(button)
	var empty := caption_style(button, normal)
	var ink_shift := empty.get_content_margin(SIDE_LEFT) - normal.get_content_margin(SIDE_LEFT)
	if safe_left > 0.0:
		empty.set_content_margin(SIDE_LEFT, maxf(normal.get_content_margin(SIDE_LEFT), safe_left) + ink_shift)
	if safe_right > 0.0:
		empty.set_content_margin(SIDE_RIGHT, maxf(normal.get_content_margin(SIDE_RIGHT), safe_right) - ink_shift)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, empty)
	var multiline := "\n" in button.text
	if multiline and _caption == null:
		_caption = MultilineCaption.new()
		_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_caption)
		_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _caption != null:
		_caption.visible = multiline
		_caption.queue_redraw()
	# Self modulation hides only this Button's native text, leaving its real
	# text/accessibility data and its independently painted children intact.
	button.self_modulate.a = 0.0 if multiline else 1.0
	_update_layers()


func _process(delta: float) -> void:
	var button := get_parent() as Button
	var active := UISelection.is_selected(button)
	_progress = move_toward(_progress, 1.0 if active else 0.0, delta / FADE_SECONDS)
	_update_layers()


func _update_layers() -> void:
	if _idle == null: return
	var button := get_parent() as Button
	var normal := _disabled_box if button.disabled else _normal_box
	if _idle.box != normal:
		_idle.box = normal
		_idle.queue_redraw()
		if _caption != null: _caption.queue_redraw()
	var amount := smoothstep(0.0, 1.0, _progress)
	_idle.modulate.a = 1.0 - amount
	_selected.modulate.a = amount
