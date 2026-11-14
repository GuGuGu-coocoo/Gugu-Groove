class_name PlayerAvatarCrop
extends Control
## Owns a temporary crop only. The caller persists the PNG after applied.

signal applied(png: PackedByteArray)
signal canceled

const OUTPUT_SIZE := 256
const MAX_ZOOM := 4.0
const UISelection = preload("res://scripts/ui_selection.gd")

var _source: Image
var _center := Vector2.ZERO
var _zoom := 1.0
var _dragging := false


func _ready() -> void:
	%CropPreview.gui_input.connect(_preview_input)
	%Zoom.value_changed.connect(_set_zoom)
	%Reset.pressed.connect(reset_crop)
	%Cancel.pressed.connect(cancel)
	%Apply.pressed.connect(_apply)
	for button: Button in [%Reset, %Cancel, %Apply]: UISelection.bind_pointer(button)
	visibility_changed.connect(func() -> void:
		if not visible: _dragging = false)
	_refresh_labels()
	_refresh_theme()
	%Apply.disabled = _source == null


func open_image(image: Image) -> void:
	if image == null or image.is_empty(): return
	_source = image
	%CropPreview.texture = ImageTexture.create_from_image(image)
	reset_crop()
	%Apply.disabled = false
	show()
	%Apply.grab_focus()


func reset_crop() -> void:
	if _source == null: return
	_center = Vector2(_source.get_size()) * 0.5
	_zoom = 1.0
	%Zoom.set_value_no_signal(1.0)
	_refresh_crop()


func cancel() -> void:
	_clear()
	canceled.emit()


func source_crop_rect() -> Rect2i:
	if _source == null: return Rect2i()
	var side := maxi(1, floori(minf(_source.get_width(), _source.get_height()) / _zoom))
	var origin := Vector2i(floori(_center.x - side * 0.5), floori(_center.y - side * 0.5))
	origin.x = clampi(origin.x, 0, _source.get_width() - side)
	origin.y = clampi(origin.y, 0, _source.get_height() - side)
	return Rect2i(origin, Vector2i(side, side))


func cropped_image() -> Image:
	if _source == null: return null
	var output := _source.get_region(source_crop_rect())
	output.resize(OUTPUT_SIZE, OUTPUT_SIZE, Image.INTERPOLATE_LANCZOS)
	return output


func _apply() -> void:
	var output := cropped_image()
	if output == null: return
	var png := output.save_png_to_buffer()
	_clear()
	applied.emit(png)


func _clear() -> void:
	hide()
	_source = null
	%CropPreview.texture = null
	%Apply.disabled = true
	_dragging = false


func _set_zoom(value: float) -> void:
	_zoom = clampf(value, 1.0, MAX_ZOOM)
	%Zoom.set_value_no_signal(_zoom)
	_refresh_crop()


func _preview_input(event: InputEvent) -> void:
	if _source == null: return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			%CropPreview.mouse_default_cursor_shape = Control.CURSOR_DRAG if _dragging else Control.CURSOR_POINTING_HAND
			accept_event()
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_set_zoom(_zoom * (1.1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.1))
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var side := float(source_crop_rect().size.x)
		_center -= event.relative / %CropPreview.size * side
		_refresh_crop()
		accept_event()


func _refresh_crop() -> void:
	if _source == null: return
	var half := minf(_source.get_width(), _source.get_height()) / _zoom * 0.5
	_center.x = clampf(_center.x, half, _source.get_width() - half)
	_center.y = clampf(_center.y, half, _source.get_height() - half)
	var rect := source_crop_rect()
	var dimensions := Vector2(_source.get_size())
	var crop_material: ShaderMaterial = %CropPreview.material
	crop_material.set_shader_parameter("crop_origin", Vector2(rect.position) / dimensions)
	crop_material.set_shader_parameter("crop_size", Vector2(rect.size) / dimensions)
	%ZoomValue.text = "%d%%" % roundi(_zoom * 100.0)


func _refresh_labels() -> void:
	%Title.text = tr("调整头像")
	%ZoomLabel.text = tr("缩放")
	%Reset.text = tr("重置")
	%Cancel.text = tr("取消")
	%Apply.text = tr("保存头像")
	%CropPreview.tooltip_text = tr("拖动图片调整位置，滚轮缩放")


func _refresh_theme() -> void:
	var accent := get_theme_color("caret_color", "LineEdit")
	%Title.add_theme_color_override("font_color", accent)
	var crop_material: ShaderMaterial = %CropPreview.material
	crop_material.set_shader_parameter("rim_color", accent)


func _notification(what: int) -> void:
	if not is_node_ready(): return
	if what == NOTIFICATION_TRANSLATION_CHANGED: _refresh_labels()
	elif what == NOTIFICATION_THEME_CHANGED: _refresh_theme()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		cancel()
		get_viewport().set_input_as_handled()
