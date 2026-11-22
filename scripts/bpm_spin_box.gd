extends SpinBox
## Keep the native BPM editor while aligning its plain frame with the step buttons.

const ThemeLibrary = preload("res://scripts/ui_theme_library.gd")

class NumericFrame extends StyleBox:
	var fill := Color.TRANSPARENT
	var stroke := Color.TRANSPARENT
	var stroke_width := 1.0
	var inset := 0.0

	func _draw(canvas: RID, rect: Rect2) -> void:
		var edge := rect.grow(-inset)
		if edge.size.x <= 0.0 or edge.size.y <= 0.0: return
		RenderingServer.canvas_item_add_rect(canvas, edge, fill)
		var corners := PackedVector2Array([edge.position, Vector2(edge.end.x, edge.position.y),
			edge.end, Vector2(edge.position.x, edge.end.y), edge.position])
		RenderingServer.canvas_item_add_polyline(canvas, corners, PackedColorArray([stroke]), stroke_width, true)

var _normal: NumericFrame
var _active: NumericFrame
var _pointer_edit := false


func _ready() -> void:
	var edit := get_line_edit()
	set_meta("font_role", &"bpm_number")
	alignment = HORIZONTAL_ALIGNMENT_CENTER
	# The real step buttons sit beside the field. Give the text editor the
	# full width that SpinBox normally reserves in part for its arrow column.
	add_theme_constant_override("buttons_width", 0)
	add_theme_constant_override("set_min_buttons_width_from_icons", 0)
	add_theme_constant_override("field_and_buttons_separation", 0)
	var blank_arrow := ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RGBA8))
	for arrow: String in ThemeDB.get_default_theme().get_icon_list("SpinBox"):
		add_theme_icon_override(arrow, blank_arrow)
	edit.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for surface: Control in [self, edit]:
		surface.mouse_entered.connect(_refresh_frame.call_deferred)
		surface.mouse_exited.connect(_refresh_frame.call_deferred)
	edit.gui_input.connect(_track_pointer_edit)
	edit.focus_entered.connect(_refresh_frame.call_deferred)
	edit.focus_exited.connect(_on_focus_exited)
	theme_changed.connect(_rebuild_frames.call_deferred)
	visibility_changed.connect(_refresh_frame.call_deferred)
	_rebuild_frames()


func _rebuild_frames() -> void:
	if not is_inside_tree(): return
	var edit := get_line_edit()
	# The native SpinBox edit has an engine variation. Use the game's LineEdit
	# palette, or the explicit settings treatment used by the vinyl pause menu.
	var edit_type := &"SettingsLineEdit" if edit.theme_type_variation == &"SettingsLineEdit" else &"LineEdit"
	var normal := get_theme_stylebox("normal", "Button")
	var active := get_theme_stylebox("focus" if normal is ThemeLibrary.StaffBox else "hover", "Button")
	var original := get_theme_stylebox("normal", edit_type)
	_normal = _make_frame(original, normal)
	_active = _make_frame(original, active)
	edit.add_theme_stylebox_override("read_only", _make_frame(
		get_theme_stylebox("read_only", edit_type), get_theme_stylebox("disabled", "Button")))
	_refresh_frame()


func _make_frame(original: StyleBox, button: StyleBox) -> NumericFrame:
	var frame := NumericFrame.new()
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		frame.set_content_margin(side, original.get_content_margin(side))
	if original is StyleBoxFlat:
		frame.fill = original.bg_color
		frame.stroke = original.border_color
	elif original is ThemeLibrary.VinylPauseBox:
		frame.fill = original.fill
		frame.stroke = original.outline
	frame.fill.a *= 0.72
	var outline := ThemeLibrary.button_outline(button)
	if not outline.is_empty():
		frame.stroke = outline.color
		frame.stroke_width = outline.width
	if button is ThemeLibrary.TicketTextureBox:
		frame.inset = 2.5
	elif button is ThemeLibrary.VinylPauseBox:
		frame.inset = 0.5
	return frame


func _track_pointer_edit(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_pointer_edit = true
		_refresh_frame.call_deferred()


func _on_focus_exited() -> void:
	_pointer_edit = false
	_refresh_frame.call_deferred()


func _refresh_frame() -> void:
	if not is_inside_tree() or _normal == null: return
	var edit := get_line_edit()
	var hovered := get_viewport().gui_get_hovered_control()
	var pointer_on_field := hovered == self or (hovered != null and is_ancestor_of(hovered))
	var active := editable and is_visible_in_tree() and (pointer_on_field or (edit.has_focus() and not _pointer_edit))
	var frame := _active if active else _normal
	if edit.get_theme_stylebox("normal") != frame:
		edit.add_theme_stylebox_override("normal", frame)
