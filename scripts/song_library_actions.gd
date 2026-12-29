extends Control
## The focused row drives preview and guitar navigation. The selection is
## independent and survives scrolling even when Godot recycles a row button.

signal move_requested(paths: Array[String], last: bool)
signal rename_requested(path: String, collection: bool, title: String)
signal delete_requested(path: String, title: String)

enum Action { RENAME, FIRST, LAST, DELETE_SONG }

var enabled := false:
	set(value):
		enabled = value
		if not enabled: reset()

var _rows: Dictionary
var _visible_entries: Callable
var _selected: Dictionary[String, String] = {}
var _anchor := ""
var _clear_on_release := false
var _context_path := ""
var _context_title := ""
var _collection := false
var _on_delete: Callable

@onready var _menu: PopupMenu = %Context
@onready var _rename: PopupPanel = %Rename
@onready var _title: LineEdit = %Title
@onready var _delete: PopupPanel = %DeleteSong
@onready var _delete_contents: VBoxContainer = _delete.get_node("Inset/Contents")


func setup(rows: Dictionary, visible_entries: Callable) -> void:
	_rows = rows
	_visible_entries = visible_entries
	_menu.id_pressed.connect(_choose)
	_title.text_changed.connect(_validate_title)
	_title.text_submitted.connect(_save.unbind(1))
	%Confirm.pressed.connect(_save)
	%Cancel.pressed.connect(_rename.hide)
	%CancelDelete.pressed.connect(_delete.hide)
	%ConfirmDelete.pressed.connect(_confirm_delete)
	_delete.popup_hide.connect(func() -> void: _on_delete = Callable())
	# Give wrapped labels a width before the hidden popup measures its first message.
	for label: Label in [_delete_contents.get_node("Question"), %DeleteTitle, %DeletePath, %DeleteNotice]:
		label.custom_minimum_size.x = _delete_contents.custom_minimum_size.x
		label.reset_size()


func reset() -> void:
	if is_node_ready():
		_menu.hide()
		_rename.hide()
		_delete.hide()
	_anchor = ""
	_context_path = ""
	clear_selection()


func has_popup() -> bool:
	return _menu.visible or _rename.visible or _delete.visible


func clear_selection() -> bool:
	_clear_on_release = false
	if _selected.is_empty(): return false
	_selected.clear()
	_refresh_marks()
	return true


func update_list(first: String) -> void:
	if not enabled: return
	if _anchor.is_empty(): _anchor = first
	if _selected.is_empty(): return
	var retained: Dictionary[String, String] = {}
	for entry: Dictionary in _visible_entries.call():
		if _selected.has(entry.path): retained[entry.path] = entry.kind
	_selected = retained
	_refresh_marks()


func bind_row(button: Button) -> void:
	button.gui_input.connect(_on_row_input.bind(button))


func paint_row(button: Button, path: String) -> void:
	var marked := _selected.has(path)
	if marked == button.has_meta("library_marked"): return
	if marked: button.set_meta("library_marked", true)
	else: button.remove_meta("library_marked")
	if button.has_node("_StateFeedback"): button.get_node("_StateFeedback").refresh_caption()


func _refresh_marks() -> void:
	for path: String in _rows: paint_row(_rows[path], path)


func _input(event: InputEvent) -> void:
	if not enabled or _selected.is_empty() or has_popup(): return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	if not event.pressed:
		if _clear_on_release: clear_selection()
		return
	_clear_on_release = false
	if event.shift_pressed or event.is_command_or_control_pressed(): return
	var hovered := get_viewport().gui_get_hovered_control()
	if hovered != null and hovered.has_meta("library_row"): return
	clear_selection()
	if not (hovered is LineEdit or hovered is ScrollBar): get_viewport().set_input_as_handled()


func _on_row_input(event: InputEvent, button: Button) -> void:
	if not enabled or button.disabled or not event is InputEventMouseButton or not event.pressed: return
	var entry: Dictionary = button.get_meta("entry")
	if event.button_index == MOUSE_BUTTON_RIGHT:
		button.accept_event()
		if not _selected.has(entry.path):
			_selected.clear()
			_selected[entry.path] = entry.kind
			_anchor = entry.path
			_refresh_marks()
		_context_path = entry.path
		_context_title = button.text.get_slice("\n", 0)
		_collection = entry.kind == "collection"
		_show_menu(button, button.get_global_transform_with_canvas() * event.position)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		var toggle: bool = event.is_command_or_control_pressed()
		if event.shift_pressed or toggle:
			# Consume the press before BaseButton can open the song on release.
			button.accept_event()
			if event.shift_pressed:
				_select_range(entry.path, toggle)
			else:
				_anchor = entry.path
				if not _selected.erase(entry.path): _selected[entry.path] = entry.kind
			_refresh_marks()
		else:
			_anchor = entry.path
			if not _selected.is_empty():
				# A click consumes the selection, but a press can still become a drag.
				button.accept_event()
				_clear_on_release = true


func _select_range(path: String, additive: bool) -> void:
	var entries: Array[Dictionary] = _visible_entries.call()
	var start := -1
	var end := -1
	for i in entries.size():
		if entries[i].path == _anchor: start = i
		if entries[i].path == path: end = i
	if end == -1: return
	if start == -1:
		start = end
		_anchor = path
	if not additive: _selected.clear()
	for i in range(mini(start, end), maxi(start, end) + 1):
		_selected[entries[i].path] = entries[i].kind


func select_all() -> void:
	_selected.clear()
	for entry: Dictionary in _visible_entries.call(): _selected[entry.path] = entry.kind
	_refresh_marks()


func drag_entries(entry: Dictionary) -> Dictionary:
	_clear_on_release = false
	if not _selected.has(entry.path):
		clear_selection()
		return {entry.path: entry.kind}
	return _selected.duplicate()


func _show_menu(row: Button, at: Vector2) -> void:
	var single_song := not _collection and _selected.size() == 1
	_menu.item_count = Action.DELETE_SONG + int(single_song)
	if single_song:
		_menu.set_item_id(Action.DELETE_SONG, Action.DELETE_SONG)
		_menu.set_item_text(Action.DELETE_SONG, tr("library.delete_song"))
	_menu.set_item_text(Action.RENAME, tr("library.rename_collection" if _collection else "library.rename_song"))
	_menu.set_item_disabled(Action.RENAME, _selected.size() != 1)
	_menu.set_item_text(Action.FIRST, tr("library.move_first"))
	_menu.set_item_text(Action.LAST, tr("library.move_last"))
	_menu.add_theme_font_size_override("font_size", row.get_theme_font_size("font_size", "TooltipLabel"))
	var surface := row.get_theme_stylebox("panel", "PopupMenu")
	if surface is StyleBoxFlat:
		surface = surface.duplicate()
		surface.bg_color.a = 0.99
	_menu.add_theme_stylebox_override("panel", surface)
	_rename.add_theme_stylebox_override("panel", surface)
	_delete.add_theme_stylebox_override("panel", surface)
	_menu.popup(Rect2i(Vector2i(at), Vector2i.ZERO))


func _choose(action: int) -> void:
	if not enabled or not _selected.has(_context_path): return
	match action:
		Action.RENAME:
			if _selected.size() == 1: _edit_title.call_deferred()
		Action.FIRST, Action.LAST:
			move_requested.emit(_selected.keys(), action == Action.LAST)
		Action.DELETE_SONG:
			if _selected.size() == 1 and not _collection:
				delete_requested.emit(_context_path, _context_title)


func ask_delete(title: String, relative_path: String, whole_folder: bool, confirm: Callable) -> void:
	%DeleteTitle.text = title
	%DeleteTitle.tooltip_text = title
	%DeletePath.text = relative_path
	%DeletePath.tooltip_text = relative_path
	_show_delete_dialog("library.delete_song_folder" if whole_folder else "library.delete_song_file", confirm)


func show_delete_error(message: String) -> void:
	_show_delete_dialog(message, Callable())


func _show_delete_dialog(message: String, confirm: Callable) -> void:
	var asking := confirm.is_valid()
	_on_delete = confirm
	_delete_contents.get_node("Question").text = tr("library.delete_song_question" if asking else "library.delete_song")
	_delete_contents.get_node("Song").visible = asking
	%DeleteNotice.text = tr(message)
	%ConfirmDelete.visible = asking
	%ConfirmDelete.text = tr("确定")
	%CancelDelete.text = tr("取消" if asking else "确定")
	_delete.reset_size()
	_delete.popup_centered()
	%CancelDelete.grab_focus()


func _confirm_delete() -> void:
	if not enabled or not _delete.visible or not _on_delete.is_valid(): return
	var confirm := _on_delete
	_delete.hide()
	confirm.call_deferred()


func _edit_title() -> void:
	if not enabled or _context_path.is_empty(): return
	%Caption.text = _menu.get_item_text(Action.RENAME)
	_title.text = _context_title
	_title.placeholder_text = %Caption.text
	_validate_title(_context_title)
	_rename.popup_centered()
	_title.grab_focus()
	_title.select_all()


func _validate_title(text: String) -> void:
	%Confirm.disabled = text.strip_edges().is_empty() or text.strip_edges() == _context_title


func _save() -> void:
	if not enabled or _title.text.strip_edges() in ["", _context_title]: return
	_rename.hide()
	rename_requested.emit(_context_path, _collection, _title.text.strip_edges())
