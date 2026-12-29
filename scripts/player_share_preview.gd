extends Control
## Render only the share card. The preview is the exact bitmap saved to disk.
signal closed

const CardScene = preload("res://scenes/player_share_card.tscn")
const UISelection = preload("res://scripts/ui_selection.gd")
const Identity = preload("res://scripts/app_identity.gd")
var _image: Image
var _filename := ""
var _source: SubViewport


func _ready() -> void:
	%Close.pressed.connect(cancel)
	%Save.pressed.connect(_choose_destination)
	%Destination.file_selected.connect(_save_selected)
	%Destination.canceled.connect(_return_focus)
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if DirAccess.dir_exists_absolute(pictures): %Destination.current_dir = pictures
	for button: Button in [%Save, %Close]: UISelection.bind_pointer(button)
	resized.connect(_fit)


func _fit() -> void:
	var height := minf(900.0, size.y - 32)
	%Frame.custom_minimum_size = Vector2(minf(size.x - 40, (height - 110) * 4.0 / 3.0 + 52), height)


func present(data: Dictionary, style: String, colors: Dictionary, panel: StyleBox) -> void:
	_clear()
	var title_key := "player.share." + str(data.kind)
	%Title.text = tr(title_key)
	var parts := PackedStringArray([Identity.NAME, str(data.player).validate_filename().left(40)])
	if data.has("title"): parts.append(str(data.title).validate_filename().left(36))
	if data.kind == "record" and not data.date.is_empty(): parts.append(str(data.date).validate_filename())
	else: parts.append(%Title.text.validate_filename())
	_filename = " - ".join(parts).left(80) + ".png"
	%Save.text = tr("player.share.save")
	%Destination.title = %Save.text
	%Close.tooltip_text = tr("关闭")
	%Close.accessibility_name = %Close.tooltip_text
	%Status.hide()
	%Save.disabled = true
	show()
	_fit()
	%Close.grab_focus()
	if DisplayServer.get_name() == "headless":
		_problem("player.share.render_error")
		return
	var viewport := SubViewport.new()
	viewport.disable_3d = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var card := CardScene.instantiate()
	viewport.size = Vector2i(card.size)
	card.theme = theme
	card.choose_layout(data.kind)
	viewport.add_child(card)
	add_child(viewport)
	_source = viewport
	# Wait for the grid's labels to receive their final column widths.
	await get_tree().process_frame
	if not is_instance_valid(viewport) or _source != viewport: return
	card.display(data, style, colors, panel)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_instance_valid(viewport) or _source != viewport: return
	_image = viewport.get_texture().get_image()
	_source = null
	viewport.queue_free()
	if _image == null or _image.is_empty():
		_problem("player.share.render_error")
		return
	%Image.texture = ImageTexture.create_from_image(_image)
	%Save.disabled = false
	%Save.grab_focus()


func _choose_destination() -> void:
	if _image == null: return
	%Destination.current_file = _filename
	%Destination.popup_centered_ratio(0.7)


func _save_selected(path: String) -> void:
	if _image == null or path.is_empty(): return
	if path.get_extension().to_lower() != "png":
		path += ".png"
		if FileAccess.file_exists(path):
			%Destination.current_path = path
			%Destination.popup_centered_ratio.call_deferred(0.7)
			return
	if _image.save_png(path) != OK:
		_problem("player.share.save_error")
		_return_focus()
		return
	%Status.text = tr("player.share.saved")
	%Status.show()
	_return_focus()


func _problem(key: String) -> void:
	%Status.text = tr(key)
	%Status.show()


func _return_focus() -> void:
	if visible: %Save.grab_focus()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and not %Destination.visible and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		cancel()


func cancel() -> void:
	_clear()
	hide()
	closed.emit()


func _clear() -> void:
	if _source != null:
		_source.queue_free()
		_source = null
	%Destination.hide()
	%Image.texture = null
	_image = null
	_filename = ""
