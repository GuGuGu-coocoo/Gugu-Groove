extends PopupPanel
## Transient index of the workbench's commands. A result invokes its original
## action, so menu choices and keyboard actions keep the same edit boundaries.

var _commands: Array[Dictionary] = []
var _available: Array[TreeItem] = []
var _current := -1
var _pressed: TreeItem
@onready var _query: LineEdit = %Query
@onready var _results: Tree = %Results


func _ready() -> void:
	_query.text_changed.connect(_filter)
	_results.gui_input.connect(_on_result_input)
	_results.set_column_expand(1, false)
	popup_hide.connect(_reset, CONNECT_DEFERRED)


func _reset() -> void:
	if visible: return
	_pressed = null
	_commands.clear()
	_available.clear()
	_results.clear()


func present(commands: Array[Dictionary]) -> void:
	_commands = commands
	%Empty.add_theme_color_override("font_color", get_theme_color("font_color", "PopupMenu"))
	for style in ["panel", "focus"]:
		_results.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for style in ["selected", "selected_focus", "hovered", "hovered_selected", "hovered_selected_focus"]:
		_results.add_theme_stylebox_override(style, get_theme_stylebox("hover", "PopupMenu"))
	for color in ["font_color", "font_selected_color", "font_hovered_color", "font_hovered_selected_color"]:
		_results.add_theme_color_override(color, get_theme_color("font_color" if color == "font_color" else "font_hover_color", "PopupMenu"))
	var size_px := get_theme_font_size("font_size")
	_query.add_theme_font_size_override("font_size", size_px)
	_results.add_theme_font_size_override("font_size", size_px)
	_results.set_column_custom_minimum_width(1, maxi(110, size_px * 9))
	_query.placeholder_text = tr("editor.commands.placeholder")
	_query.text = ""
	_filter("")
	# Embedded popups belong to the editor viewport, which can differ from
	# the OS work area (remote displays and embedded Godot windows).
	var available := Vector2i(get_parent().get_viewport().get_visible_rect().size * 0.85)
	var desired := Vector2i(maxi(480, size_px * 32), maxi(340, size_px * 21))
	min_size = desired.min(available)
	popup_centered(min_size)
	_query.grab_focus.call_deferred()


func _filter(text: String) -> void:
	_pressed = null
	_available.clear()
	_results.clear()
	var root := _results.create_item()
	var words := Array(_normalize(text).split(" ", false))
	for command in _commands:
		var target := _normalize(str(command.name) + " " + str(command.key))
		if not words.all(func(word: String) -> bool: return target.contains(word)): continue
		var row := _results.create_item(root)
		row.set_text(0, command.name)
		row.set_text(1, command.key)
		row.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
		row.set_metadata(0, command.action)
		row.set_tooltip_text(0, command.name)
		if command.enabled:
			_available.append(row)
		else:
			for column in 2:
				row.set_selectable(column, false)
				row.set_custom_color(column, get_theme_color("font_disabled_color", "PopupMenu"))
	%Empty.visible = root.get_child_count() == 0
	_results.visible = not %Empty.visible
	_current = -1
	if not _available.is_empty(): _highlight(0)


func _normalize(text: String) -> String:
	var normalized := text.strip_edges().to_lower().replace(" +", "+").replace("+ ", "+")
	return normalized.replace("command+", "ctrl+").replace("cmd+", "ctrl+").replace("⌘", "ctrl+").replace("++", "+")


func _highlight(index: int) -> void:
	_current = posmod(index, _available.size())
	_available[_current].select(0)
	_results.scroll_to_item(_available[_current])


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed or _available.is_empty(): return
	if _query.has_ime_text(): return
	match event.keycode:
		KEY_UP: _highlight(_current - 1)
		KEY_DOWN: _highlight(_current + 1)
		KEY_ENTER, KEY_KP_ENTER:
			if not event.echo: _run(_available[_current])
			else: return
		_: return
	set_input_as_handled()


func _on_result_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	var row := _results.get_item_at_position(event.position)
	if event.pressed:
		_pressed = row
	else:
		if row == _pressed and row in _available: _run(row)
		_pressed = null


func _run(row: TreeItem) -> void:
	var action: Callable = row.get_metadata(0)
	hide()
	action.call_deferred()
