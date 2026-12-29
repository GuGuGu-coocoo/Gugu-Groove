extends Node
## Keep the dragged song independent of its row. Virtual scrolling recycles
## buttons, and hovering Back replaces the entire list before mouse-up.

signal move_requested(sources: Array[String], target_path: String, after: bool)
signal transfer_requested(sources: Array[String], destination_folder: String)
signal back_requested()
signal target_changed()

const Locale := preload("res://scripts/ui_locale.gd")
const BACK_DELAY := 0.5

var enabled := true:
	set(value):
		enabled = value
		if not enabled: cancel()

var _scroll: ScrollContainer
var _accent: Callable
var _rows: Control
var _line: Line2D
var _back: Button
var _highlight: Button
var _back_elapsed := 0.0
var _collection := ""
var _title: Label
var _drag_entries: Callable
var _sources: Array[String] = []
var _source_collection := ""
var _dragging_song := false
var _pointer := Vector2.ZERO
var _remainder := 0.0


func setup(scroll: ScrollContainer, accent: Callable, drag_entries: Callable) -> void:
	_drag_entries = drag_entries
	_scroll = scroll
	_accent = accent
	_line = Line2D.new()
	_line.width = 4.0
	_line.begin_cap_mode = Line2D.LINE_CAP_ROUND
	_line.end_cap_mode = Line2D.LINE_CAP_ROUND
	_line.z_index = 5
	_line.hide()
	_scroll.add_child(_line)
	# The scroll area accepts drops between rows and below the last item.
	_scroll.set_drag_forwarding(Callable(), _can_drop, Callable())
	_scroll.visibility_changed.connect(_visibility_changed)
	get_window().focus_exited.connect(cancel)
	set_process(false)
	_visibility_changed()


func setup_navigation(back: Button) -> void:
	_back = back
	_back.set_drag_forwarding(Callable(), _can_drop, Callable())


func current_collection() -> String:
	return _collection


func collection_path(path: String) -> void:
	_collection = path


func bind_row(row: Button) -> void:
	_rows = row.get_parent()
	row.set_drag_forwarding(_start.bind(row), _can_drop, Callable())


func is_dragging() -> bool:
	return not _sources.is_empty()


func cancel() -> void:
	if not is_dragging(): return
	var view := get_viewport()
	if is_same(view.gui_get_drag_data(), self): view.gui_cancel_drag()
	_finish()


func _visibility_changed() -> void:
	set_process_input(_scroll.is_visible_in_tree())
	if not _scroll.is_visible_in_tree(): cancel()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and is_dragging(): _finish()


func _finish() -> void:
	_sources = []
	_title = null
	_back_elapsed = 0.0
	_remainder = 0.0
	_line.hide()
	_set_highlight(null)
	set_process(false)


func _start(_at: Vector2, row: Button) -> Variant:
	if not enabled or row.disabled or not row.has_meta("entry"): return null
	var entry: Dictionary = row.get_meta("entry")
	var picked: Dictionary = _drag_entries.call(entry)
	_sources.assign(picked.keys())
	_dragging_song = not picked.values().has("collection")
	_source_collection = _collection
	_line.default_color = _accent.call()
	_scroll.set_drag_preview(_preview(row))
	_target(_pointer)
	set_process(true)
	return self


func _preview(row: Button) -> Control:
	# Drag previews are attached to the viewport, outside the game's theme tree.
	# Reuse the same hover surface and typography as other live previews.
	var preview := Control.new()
	var face := row.get_theme_stylebox("panel", "HoverPreview")
	var font := row.get_theme_font("font")
	var font_size := row.get_theme_font_size("font_size", "TooltipLabel")
	_title = Label.new()
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.text = row.text.get_slice("\n", 0)
	if _sources.size() > 1:
		_title.text = Locale.count("library.songs" if _dragging_song else "library.items", _sources.size())
	_title.add_theme_font_override("font", font)
	_title.add_theme_font_size_override("font_size", font_size)
	_title.add_theme_color_override("font_color", row.get_theme_color("font_color", "TooltipLabel"))
	_title.add_theme_stylebox_override("normal", face)
	var width := ceilf(font.get_string_size(_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size.x = minf(width + face.get_minimum_size().x + 4.0, _scroll.size.x * 0.9)
	_title.position = Vector2(14, 14)
	preview.add_child(_title)
	return preview


func _input(event: InputEvent) -> void:
	if is_dragging() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel()
		get_viewport().set_input_as_handled()
		return
	# Use the actual mouse event, not a later system cursor sample. On a
	# trackpad, the last motion and release can arrive in the same frame.
	if not enabled or not event is InputEventMouse: return
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0: return
	_pointer = _scroll.get_global_transform_with_canvas().affine_inverse() * event.position
	if not is_dragging(): return
	if event is InputEventMouseMotion:
		_target(_pointer)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		# Let Godot finish releasing the drag before the list rebuilds its rows.
		_target(_pointer, true)


func _process(delta: float) -> void:
	if _over_back(_pointer):
		if not _collection.is_empty() and _back_elapsed < BACK_DELAY:
			_back_elapsed += delta
			if _back_elapsed >= BACK_DELAY: back_requested.emit()
		return
	if not is_instance_valid(_rows) or not _rows.is_visible_in_tree():
		cancel()
		return
	if not Rect2(Vector2.ZERO, _scroll.size).has_point(_pointer): return
	var edge := minf(56.0, _scroll.size.y * 0.2)
	var speed := maxf(0, _pointer.y - (_scroll.size.y - edge)) - maxf(0, edge - _pointer.y)
	if is_zero_approx(speed): return
	# Preserve sub-pixel motion even at high display refresh rates.
	_remainder += speed * 14.0 * delta
	var pixels := int(_remainder)
	if pixels == 0: return
	_remainder -= pixels
	_scroll.scroll_vertical += pixels
	_target(_pointer)


func _can_drop(_at: Vector2, data: Variant) -> bool:
	return is_same(data, self) and (_line.visible or is_instance_valid(_highlight))


func _over_back(point: Vector2) -> bool:
	return _dragging_song and not _source_collection.is_empty() and is_instance_valid(_back) \
		and _back.is_visible_in_tree() and _back.get_global_rect().has_point(_scroll.global_position + point)


func hovered_collection() -> Button:
	return _highlight if is_instance_valid(_highlight) and _highlight != _back else null


func _set_highlight(button: Button) -> void:
	if button == _highlight: return
	if is_instance_valid(_highlight) and _highlight.has_focus(): _highlight.release_focus()
	_highlight = button
	if button != null: button.grab_focus()
	target_changed.emit()


func _folder_target(button: Button, path: String, drop: bool) -> void:
	_set_highlight(button)
	var rect := button.get_global_rect()
	if button != _back: rect = rect.intersection(_scroll.get_global_rect())
	# Leave the target name unobscured even on a short viewport.
	var caption_y := rect.end.y + 8.0
	if caption_y + _title.size.y > get_viewport().get_visible_rect().end.y:
		caption_y = rect.position.y - 8.0 - _title.size.y
	_title.position.y = caption_y - _scroll.global_position.y - _pointer.y
	if drop: transfer_requested.emit.call_deferred(_sources, path)


func _target(point: Vector2, drop := false) -> void:
	_line.hide()
	if _over_back(point):
		_folder_target(_back, "", drop)
		return
	_back_elapsed = 0.0
	var nearest := _nearest_row(point)
	if nearest == null:
		_set_highlight(null)
		return
	var entry: Dictionary = nearest.get_meta("entry")
	var box := nearest.get_global_rect()
	var y := box.position.y - _scroll.global_position.y
	# The middle half of a collection accepts a song. Both edges insert it.
	if _dragging_song and entry.kind == "collection" and absf(point.y - y - box.size.y * 0.5) < box.size.y * 0.25:
		if entry.path == _source_collection: _set_highlight(null)
		else: _folder_target(nearest, entry.path, drop)
		return
	_set_highlight(null)
	var after := point.y >= y + box.size.y * 0.5
	# Keep the caption on the opposite side of the pointer from the drop line.
	_title.position.y = -_title.size.y - 12.0 if after else 12.0
	y += box.size.y + 5.0 if after else -5.0
	y = clampf(y, 2.0, _scroll.size.y - 2.0)
	_line.points = PackedVector2Array([Vector2(4, y), Vector2(box.size.x - 4, y)])
	_line.show()
	if drop: move_requested.emit.call_deferred(_sources, entry.path, after)


func _nearest_row(point: Vector2) -> Button:
	if not is_instance_valid(_rows) or not Rect2(Vector2.ZERO, _scroll.size).has_point(point): return null
	# Virtual rows need not be in tree order. The nearest centre also resolves
	# a release in the gap without depending on a particular row height.
	var nearest: Button
	var distance := INF
	for row: Button in _rows.get_children():
		if not row.visible or row.disabled: continue
		var gap := absf(row.get_global_rect().get_center().y - _scroll.global_position.y - point.y)
		if gap < distance:
			nearest = row
			distance = gap
	if nearest == null or (_sources.size() == 1 and nearest.get_meta("entry").path == _sources[0]): return null
	return nearest
