extends MarginContainer
## Owns the permanent editor surface and projects document state into the desktop menu.

signal open_requested
signal external_open_requested
signal new_requested
signal track_selected(index: int)
signal fingering_requested
signal legacy_copy_requested
signal metadata_requested
signal export_requested
signal export_collection_requested
signal trial_requested

enum Command { NEW, OPEN_LIBRARY, OPEN_FILE, SAVE, SAVE_AS, EXPORT, EXPORT_COLLECTION, METADATA, FINGERING,
	LEGACY_COPY, TRIAL, EXTRACT_PARTS, PRINT_PDF, CUT, COPY, PASTE,
	FIND, SELECT_ALL, REPEAT, LOOP, SELECT_BAR, GOTO, REMOVE, CHORD, ADD_TRACK, RENAME_TRACK, DUPLICATE_TRACK, PLAY, HEAR_NOTE, HEAR_CHORD }
enum TrackCommand { DUPLICATE, DELETE, RENAME, ADD }

const Instruments := preload("res://scripts/midi_instruments.gd")
const FILE_MENU := [
	[Command.NEW, "editor.notes.new"], [Command.OPEN_FILE, "editor.open_external"], [Command.OPEN_LIBRARY, "score_editor_open"],
	[], [Command.SAVE, "保存"], [Command.SAVE_AS, "另存为"],
	[], [Command.EXTRACT_PARTS, "editor.parts.action"], [Command.PRINT_PDF, "editor.print.export"],
	[Command.EXPORT, "score_editor_export"], [Command.EXPORT_COLLECTION, "score_editor.export_collection"],
]
const SCORE_MENU := [
	[Command.FIND, "editor.commands.search"], [Command.GOTO, "editor.goto_measure"], [],
	[Command.SELECT_BAR, "editor.measure.select"], [Command.SELECT_ALL, "editor.selection.all"],
	[Command.REPEAT, "editor.selection.repeat"], [Command.LOOP, "editor.audition.loop_selection"], [],
	[Command.CUT, "editor.clipboard.cut"], [Command.COPY, "editor.clipboard.copy"], [Command.PASTE, "editor.clipboard.paste"], [],
	[Command.METADATA, "曲目信息"], [Command.FINGERING, "midi.fingering.edit"],
	[Command.LEGACY_COPY, "editor.legacy.convert"], [], [Command.TRIAL, "score_editor_trial"],
]

const EDIT_MENU := [
	[Command.CUT, "editor.clipboard.cut"], [Command.COPY, "editor.clipboard.copy"], [Command.PASTE, "editor.clipboard.paste"],
	[Command.REPEAT, "editor.selection.repeat"], [Command.REMOVE, "editor.selection.remove"],
]
const PAGE_MENU := [
	[Command.METADATA, "曲目信息"], [Command.ADD_TRACK, "editor.notes.add_track"],
	[Command.GOTO, "editor.goto_measure"], [Command.FIND, "editor.commands.search"],
]
const CONTEXT_ACTION := 1000
var _context_actions: Array[Callable] = []
var _context_tools: Array[Dictionary] = []
const EXTRA_ACTIONS := [
	[Command.HEAR_NOTE, "editor.audition.pitch"], [Command.HEAR_CHORD, "editor.audition.chord"],
	[Command.CHORD, "editor.chord.entry"], [Command.REMOVE, "editor.selection.remove"],
	[Command.ADD_TRACK, "editor.notes.add_track"], [Command.RENAME_TRACK, "editor.track.rename"],
	[Command.DUPLICATE_TRACK, "editor.track.duplicate"],
]
const SHORTCUTS := {
	Command.NEW: KEY_N, Command.OPEN_LIBRARY: KEY_O, Command.SAVE: KEY_S, Command.SAVE_AS: KEY_S | KEY_MASK_SHIFT,
	Command.CUT: KEY_X, Command.COPY: KEY_C, Command.PASTE: KEY_V, Command.SELECT_ALL: KEY_A, Command.REPEAT: KEY_D,
	Command.GOTO: KEY_G, Command.CHORD: KEY_K, Command.FIND: KEY_E,
}

var notation_mode: String:
	get: return _notes.editing_notation_mode() if is_instance_valid(_notes) else preferred_notation

var preferred_notation := "both"

var before_change: Callable
var _song: Dictionary = {}
var _tracks: Array = []
var _track: Dictionary = {}
var _loading := false
var _busy := false
var _collection_available := false
var _editing_score := false
var _editing_draft := false
var _bar: Control
var _navigation: Control
var _file_menu: MenuButton
var _score_menu: MenuButton
var _track_picker: OptionButton
var _track_context: PopupMenu
var _context_track_index := -1
var _track_count := 0
var _selected_track_option := 0
var _add_track_button: Button
var _score_info_button: Button
var _trial_button: Button
var _title: Label
var _status: Label

@onready var _notes: Control = %Notes


func bind_chrome(shell: Control) -> void:
	_bind_field_feedback(shell)
	%ExtractParts.status.connect(set_status)
	_navigation = shell.get_node("%Navigation")
	_bar = shell.get_node("%WorkspaceBar")
	_file_menu = shell.get_node("%EditorFileMenu")
	_score_menu = shell.get_node("%EditorScoreMenu")
	# Note shortcuts stay on the editor so they do not override text-field editing.
	_score_menu.set_disable_shortcuts(true)
	_track_picker = shell.get_node("%EditorTrack")
	_add_track_button = shell.get_node("%EditorAddTrack")
	_score_info_button = shell.get_node("%EditorScoreInfo")
	_trial_button = shell.get_node("%EditorTrial")
	_title = shell.get_node("%EditorTitle")
	_status = shell.get_node("%EditorStatus")
	var preview := _notes.get_node("%Preview")
	preview.get_node("%NewScore").pressed.connect(run_command.bind(Command.NEW))
	preview.get_node("%OpenLibrary").pressed.connect(run_command.bind(Command.OPEN_LIBRARY))
	preview.editor_context_requested.connect(_show_note_menu, CONNECT_DEFERRED)
	%NoteContext.id_pressed.connect(_run_context_action)
	preview.editor_pdf_status.connect(func(key: String) -> void: set_status(tr(key)))
	get_viewport().size_changed.connect(_fit_track_controls, CONNECT_DEFERRED)
	_track_picker.theme_changed.connect(_fit_track_controls, CONNECT_DEFERRED)
	for menu: MenuButton in [_file_menu, _score_menu]:
		menu.about_to_popup.connect(_refresh_commands)
		menu.get_popup().id_pressed.connect(run_command)
	_track_picker.item_selected.connect(_select_track)
	_track_picker.gui_input.connect(_on_track_picker_input)
	_track_picker.get_popup().window_input.connect(_on_track_list_input)
	_track_context = PopupMenu.new()
	_track_context.name = "TrackContext"
	_track_picker.add_child(_track_context)
	_track_context.id_pressed.connect(_run_track_context_command)
	_add_track_button.pressed.connect(_notes.add_track)
	_score_info_button.pressed.connect(run_command.bind(Command.METADATA))
	_trial_button.pressed.connect(run_command.bind(Command.TRIAL))
	_notes.draft_document_changed.connect(_refresh_document_chrome)
	_translate()
	_refresh_document_chrome()


func _bind_field_feedback(shell: Control) -> void:
	var fields := shell.find_children("*", "LineEdit", true, false)
	fields.append_array(shell.find_children("*", "TextEdit", true, false))
	for spin: SpinBox in shell.find_children("*", "SpinBox", true, false):
		spin.theme_type_variation = &"ScoreEditorSpin"
		var field := spin.get_line_edit()
		field.theme_type_variation = &"ScoreEditorField"
		if field not in fields: fields.append(field)
	for field: Control in fields:
		if field is LineEdit:
			field.caret_blink = true
		field.mouse_entered.connect(field.queue_redraw)
		field.mouse_exited.connect(field.queue_redraw)
		field.draw.connect(_draw_field_hover.bind(field))


func _draw_field_hover(field: Control) -> void:
	if field.has_focus() or not field.editable or field.get_viewport().gui_get_hovered_control() != field: return
	var outline := field.get_theme_stylebox("hover_outline", "ScoreEditorField")
	outline.draw(field.get_canvas_item(), Rect2(Vector2.ZERO, field.size))


func note_workspace() -> Control:
	return _notes


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_instance_valid(_bar):
		_translate()
		_refresh_document_chrome()


func _translate() -> void:
	_file_menu.text = tr("editor.workbench.file")
	_score_menu.text = tr("editor.workbench.score")
	_add_track_button.tooltip_text = tr("editor.notes.add_track")
	_add_track_button.accessibility_name = _add_track_button.tooltip_text
	_score_info_button.text = tr("曲目信息")
	_trial_button.text = tr("score_editor_trial")
	_build_menu(_file_menu.get_popup(), FILE_MENU)
	_build_menu(_score_menu.get_popup(), SCORE_MENU)


func _fit_track_controls() -> void:
	if not is_instance_valid(_track_picker) or not _bar.visible: return
	var viewport_width := get_viewport_rect().size.x
	var others := _navigation.get_combined_minimum_size().x - _add_track_button.get_combined_minimum_size().x - _track_picker.get_combined_minimum_size().x
	var room := viewport_width - others
	var add_caption := _add_track_button.tooltip_text
	var add_width := _button_caption_width(_add_track_button, add_caption)
	_add_track_button.text = add_caption if room >= add_width + 96.0 else "＋"
	if _add_track_button.text != add_caption: add_width = _button_caption_width(_add_track_button, "＋")
	var arrow_width := _track_picker.get_theme_icon("arrow").get_width()
	var selected_width := _button_caption_width(_track_picker, _track_picker.text) + 2 * arrow_width + _track_picker.get_theme_constant("h_separation")
	# Keep part of the row available for the document title and status, even with very long track names.
	var maximum := minf(viewport_width * 0.32, maxf(72.0, room - add_width - 80.0))
	_track_picker.custom_minimum_size.x = minf(maxf(72.0, selected_width), maximum)


func _button_caption_width(button: Button, caption: String) -> float:
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	return ceilf(font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + button.get_theme_stylebox("normal").get_minimum_size().x + 2.0)


func _build_menu(popup: PopupMenu, entries: Array) -> void:
	popup.clear()
	for row: Array in entries:
		if row.is_empty():
			popup.add_separator()
			continue
		popup.add_item(tr(row[1]), row[0], _shortcut(row[0]))


func _shortcut(command: int) -> int:
	if command == Command.HEAR_NOTE: return KEY_Q
	if command == Command.HEAR_CHORD: return KEY_Q | KEY_MASK_SHIFT
	if command == Command.LOOP: return KEY_L
	if command == Command.REMOVE: return KEY_DELETE
	if not SHORTCUTS.has(command): return KEY_NONE
	return int(SHORTCUTS[command]) | (KEY_MASK_META if OS.has_feature("macos") else KEY_MASK_CTRL)


func _refresh_menu(popup: PopupMenu) -> void:
	for index in popup.item_count:
		if popup.is_item_separator(index): continue
		var command := popup.get_item_id(index)
		if command == Command.PLAY:
			popup.set_item_text(index, _notes.get_node("%Preview").get_node("%PreviewPlay").text)
		elif command == Command.LOOP:
			popup.set_item_text(index, tr("editor.audition.clear_loop" if _notes.is_selection_looping() else "editor.audition.loop_selection"))
		elif command == Command.SELECT_ALL:
			popup.set_item_text(index, tr("editor.selection.all" if _editing_draft else "editor.selection.track"))
		popup.set_item_disabled(index, not can_run(command))


func _show_note_menu(head: int, bar: int, local_beat: float, at: Vector2i, text_key := "", tab_edit := Callable()) -> void:
	if not _editing_score or _busy or _loading: return
	var harmony := text_key.begins_with("harmony:")
	if bar >= 0 and not harmony and not _notes.select_context_target(head, bar, local_beat): return
	var menu: PopupMenu = %NoteContext
	menu.clear(true)
	_context_actions.clear()
	_notes.append_note_commands(_context_tools)
	_append_toolbar_commands(_context_tools)
	_style_popup(menu)
	if harmony:
		_add_context_action(menu, tr("editor.chord.symbol"), _notes.get_node("%Preview").authored_text_selected.emit.bind(text_key))
		_add_context_command(menu, Command.METADATA, "曲目信息")
	elif bar < 0:
		_build_menu(menu, PAGE_MENU)
		_refresh_menu(menu)
		_add_context_group(menu, "乐谱", ["notation"])
		_add_context_group(menu, "editor.layout.tools", ["Undo", "Redo", "TuningQuick", "EditorAuditionOptions", "EditorAuditionMetronome"])
	else:
		var marked: bool = _notes.has_marked_bars()
		var event: bool = _notes.has_event_selection()
		var single: bool = _notes.single_note_selected()
		if _notes.uses_measure_clipboard():
			_add_context_command(menu, Command.REPEAT, "editor.selection.repeat")
		elif event:
			_build_menu(menu, EDIT_MENU)
			_refresh_menu(menu)
			if marked: menu.remove_item(menu.get_item_index(Command.REMOVE))
			if not marked: menu.add_separator()
		elif not marked:
			_add_context_command(menu, Command.PASTE, "editor.clipboard.paste")
			_add_context_tools(menu, ["InsertNote", "RestQuick"])
		if single and tab_edit.is_valid():
			_add_context_action(menu, tr("editor.notes.fret") + "…", tab_edit)
		if not marked and (not event or single or _notes.selected_rest()):
			_add_context_command(menu, Command.CHORD, "editor.chord.entry")
		if event and not _notes.uses_measure_clipboard():
			_add_context_group(menu, "editor.notes.length", ["duration", "Dotted", "EighthTriplet", "TupletGroup", "BreakBeam"])
			if not _notes.selected_rest():
				var pitch_tools := ["pitch", "SharpQuick", "FlatQuick", "NaturalQuick"] if single else ["pitch"]
				_add_context_group(menu, "editor.notes.pitch", pitch_tools)
				if single:
					_add_context_group(menu, "editor.layout.technique", ["TieQuick", "SlurQuick", "technique"])
					_add_context_command(menu, Command.HEAR_NOTE, "editor.audition.pitch")
					_add_context_command(menu, Command.HEAR_CHORD, "editor.audition.chord")
		if event and not marked:
			var measures := _new_submenu(menu, "editor.measure.title")
			_add_measure_actions(measures)
		else:
			if menu.item_count > 0: menu.add_separator()
			_add_measure_actions(menu)
		if menu.item_count > 0: menu.add_separator()
		_add_context_command(menu, Command.PLAY, _notes.get_node("%Preview").get_node("%PreviewPlay").text)
		_add_context_command(menu, Command.LOOP, "editor.audition.clear_loop" if _notes.is_selection_looping() else "editor.audition.loop_selection")
		_add_context_command(menu, Command.FIND, "editor.commands.search")
	_context_tools.clear()
	menu.reset_size()
	menu.popup(Rect2i(at, Vector2i.ZERO))


func _add_context_command(menu: PopupMenu, command: int, label: String) -> void:
	var enabled := can_run(command)
	if not enabled and command != Command.PASTE: return
	menu.add_item(tr(label), command, _shortcut(command))
	menu.set_item_disabled(menu.item_count - 1, not enabled)


func _add_measure_actions(menu: PopupMenu) -> void:
	var actions: PopupMenu = _notes.measure_actions()
	for index in actions.item_count:
		var id := actions.get_item_id(index)
		if id == 0:
			if not _notes.has_marked_bars(): _add_context_command(menu, Command.SELECT_BAR, "editor.measure.select")
		else:
			_add_context_action(menu, actions.get_item_text(index), actions.id_pressed.emit.bind(id), not actions.is_item_disabled(index))
			if _notes.uses_measure_clipboard() and id in [4, 5, 6]:
				menu.set_item_accelerator(menu.item_count - 1, _shortcut([Command.COPY, Command.CUT, Command.PASTE][id - 4]))
	if _notes.marked_bar_count() <= 1:
		_add_context_tools(menu, ["RepeatEntry"])


func _new_submenu(parent: PopupMenu, title: String) -> PopupMenu:
	var submenu := PopupMenu.new()
	parent.add_submenu_node_item(tr(title), submenu, CONTEXT_ACTION - 1 - parent.item_count)
	submenu.id_pressed.connect(_run_context_action)
	_style_popup(submenu)
	return submenu


func _add_context_group(menu: PopupMenu, title: String, tools: Array) -> void:
	var submenu := _new_submenu(menu, title)
	_add_context_tools(submenu, tools)
	if submenu.item_count == 0:
		menu.remove_item(menu.item_count - 1)
		submenu.queue_free()


func _add_context_tools(menu: PopupMenu, tools: Array) -> void:
	# Reuse command search bindings so menu actions follow toolbar availability.
	for tool in tools:
		for item in _context_tools:
			if item.get("group") != tool or not item.enabled: continue
			_add_context_action(menu, item.name, item.action)
			if item.key != "":
				menu.set_item_accelerator(menu.item_count - 1, OS.find_keycode_from_string(item.key))
			if item.get("checked", false):
				menu.set_item_as_checkable(menu.item_count - 1, true)
				menu.set_item_checked(menu.item_count - 1, true)


func _add_context_action(menu: PopupMenu, label: String, action: Callable, enabled := true) -> void:
	menu.add_item(label, CONTEXT_ACTION + _context_actions.size())
	menu.set_item_disabled(menu.item_count - 1, not enabled)
	_context_actions.append(action)


func _run_context_action(id: int) -> void:
	if id < CONTEXT_ACTION:
		run_command(id)
	elif not _busy and not _loading and id - CONTEXT_ACTION in range(_context_actions.size()):
		_context_actions[id - CONTEXT_ACTION].call()


func _style_popup(popup: Popup) -> void:
	# Staff lines should not show through menu labels or the command search.
	var surface := _score_menu.get_popup().get_theme_stylebox("panel")
	if surface is StyleBoxFlat:
		surface = surface.duplicate()
		surface.bg_color = Color(surface.bg_color, 0.99)
	popup.add_theme_stylebox_override("panel", surface)
	popup.add_theme_font_size_override("font_size", _score_menu.get_theme_font_size("font_size"))
	if popup is PopupMenu:
		var ink := _score_menu.get_popup().get_theme_color("font_color")
		popup.add_theme_color_override("font_accelerator_color", Color(ink, 0.78))


func _find_command() -> void:
	_refresh_commands()
	var items: Array[Dictionary] = []
	for menu: MenuButton in [_score_menu, _file_menu]:
		var popup := menu.get_popup()
		for index in popup.item_count:
			var command := popup.get_item_id(index)
			if popup.is_item_separator(index) or command == Command.FIND: continue
			# Unsupported formats are not made editable by changing selection.
			# Keep temporarily disabled actions (e.g. Paste) discoverable.
			if popup.is_item_disabled(index) and command in [Command.FINGERING, Command.LEGACY_COPY,
					Command.EXTRACT_PARTS, Command.EXPORT_COLLECTION]: continue
			items.append(_command_result(command, popup.get_item_text(index), not popup.is_item_disabled(index)))
	if _editing_score:
		for row: Array in EXTRA_ACTIONS: items.append(_command_result(row[0], tr(row[1]), can_run(row[0])))
		var measures: PopupMenu = _notes.measure_actions()
		for index in measures.item_count:
			var id := measures.get_item_id(index)
			if id == 0: continue
			items.append({"name": measures.get_item_text(index), "key": "",
				"enabled": not _notes.get_node("%MeasureEdit").disabled and not measures.is_item_disabled(index),
				"action": measures.id_pressed.emit.bind(id)})
		_notes.append_note_commands(items)
		_append_toolbar_commands(items)
	_style_popup(%CommandSearch)
	%CommandSearch.present(items)


func _command_result(command: int, label: String, enabled: bool) -> Dictionary:
	var key := _shortcut(command)
	return {"name": label, "key": OS.get_keycode_string(key) if key else "",
		"enabled": enabled, "action": run_command.bind(command)}


func _append_toolbar_commands(items: Array[Dictionary]) -> void:
	var preview: Control = _notes.get_node("%Preview")
	var play: Button = preview.get_node("%PreviewPlay")
	var stop: Button = preview.get_node("%EditorAuditionStop")
	var space := tr("editor.audition.space")
	items.append({"name": play.text, "key": space if stop.disabled else "P",
		"enabled": not play.disabled, "action": run_command.bind(Command.PLAY)})
	items.append({"name": tr("editor.audition.from_start"), "key": "Shift+" + space,
		"enabled": not play.disabled, "action": preview.editor_play_from_start_requested.emit})
	if not stop.disabled:
		items.append({"name": tr("editor.audition.stop"), "key": space,
			"enabled": true, "action": stop.pressed.emit})
		items.append({"name": tr("此处开始"), "key": "Enter",
			"enabled": not play.disabled, "action": preview.editor_seek_selection_requested.emit})
	var mod := KEY_MASK_META if OS.has_feature("macos") else KEY_MASK_CTRL
	for row in [
		["Undo", "editor.layout.undo", OS.get_keycode_string(mod | KEY_Z)],
		["Redo", "editor.layout.redo", OS.get_keycode_string(mod | KEY_MASK_SHIFT | KEY_Z)],
		["InsertNote", "editor.notes.note_entry", "N"], ["RestQuick", "editor.notes.rest", "R"],
		["Dotted", "editor.notes.dotted", "."], ["EighthTriplet", "editor.notes.triplet"],
		["TupletGroup", "editor.tuplets.ratio"], ["BreakBeam", "editor.notes.break_beam"],
		["TieQuick", "editor.lines.tie", "T"], ["SlurQuick", "editor.lines.slur", "S"],
		["SharpQuick", "editor.accidental.sharp"], ["FlatQuick", "editor.accidental.flat"], ["NaturalQuick", "editor.accidental.natural"],
		["RepeatEntry", "editor.repeat.title"], ["TuningQuick", "editor.notes.tuning"], ["InspectorToggle", "editor.layout.tools"],
		["EditorAuditionOptions", "editor.audition.options"], ["EditorAuditionMetronome", "节拍器"],
	]:
		var button := _notes.find_child(row[0], true, false) as BaseButton
		if not button or not button.is_visible_in_tree(): continue
		items.append({"group": row[0], "name": tr(row[1]), "key": row[2] if row.size() > 2 else "", "checked": button.toggle_mode and button.button_pressed,
			"enabled": not button.disabled, "action": _trigger_button.bind(button)})


func _trigger_button(button: BaseButton) -> void:
	if button.disabled or not button.is_visible_in_tree(): return
	if button.toggle_mode: button.button_pressed = not button.button_pressed
	button.pressed.emit()


func _refresh_commands() -> void:
	for menu: MenuButton in [_file_menu, _score_menu]:
		_refresh_menu(menu.get_popup())


func can_run(command: int) -> bool:
	if _busy: return false
	var has_song := not _song.is_empty() and not _editing_draft
	var format := str(_song.get("format", ""))
	match command:
		Command.NEW, Command.OPEN_LIBRARY, Command.OPEN_FILE, Command.FIND: return true
		Command.SELECT_ALL: return _editing_score and _notes.can_select_notes()
		Command.REPEAT: return _editing_score and _notes.can_repeat_selection()
		Command.HEAR_NOTE, Command.HEAR_CHORD:
			return _editing_score and _notes.can_audition_pitch(command == Command.HEAR_CHORD)
		Command.PLAY: return _editing_score and not _notes.get_node("%Preview").get_node("%PreviewPlay").disabled
		Command.LOOP: return _editing_score and _notes.selection_measures().x >= 0
		Command.GOTO: return _editing_score and not _notes.get_node("%Preview").get_node("%Paper").bars.is_empty()
		Command.SELECT_BAR: return _editing_score and not _notes.get_node("%MeasureEdit").disabled
		Command.CHORD: return _editing_score and not _notes.get_node("%ChordEntry").disabled
		Command.REMOVE: return _editing_score and _notes.can_remove_selection()
		Command.ADD_TRACK: return _editing_score and _notes.can_add_track()
		Command.RENAME_TRACK: return _editing_score and _notes.can_manage_track(false)
		Command.DUPLICATE_TRACK: return _editing_score and _notes.can_duplicate_track(_context_track(_selected_track_option))
		Command.SAVE: return _editing_score and _notes.can_save_document(false)
		Command.SAVE_AS: return _editing_score and _notes.can_save_document(true)
		Command.CUT, Command.COPY: return _editing_score and _notes.can_copy_selection(command == Command.CUT)
		Command.PASTE: return _editing_score and _notes.can_paste_selection()
		Command.METADATA: return _editing_draft or has_song
		Command.EXTRACT_PARTS: return has_song and not _loading and format == "musicxml" and str(_song.path).get_extension().to_lower() in ["xml", "musicxml", "mxl"]
		Command.PRINT_PDF: return _notes.get_node("%Preview").can_export_editor_pdf()
		Command.EXPORT: return has_song
		Command.EXPORT_COLLECTION: return has_song and _collection_available
		Command.FINGERING: return has_song and format == "midi" and _track.get("playable", false)
		Command.LEGACY_COPY: return has_song and format == "guitar_pro" and str(_song.get("path", "")).get_extension().to_lower() != "gp"
		Command.TRIAL: return not _loading and has_song and _track.get("playable", false)
	return false


func run_command(command: int) -> bool:
	if not can_run(command): return false
	match command:
		Command.FIND: _find_command()
		Command.SELECT_ALL: _notes.select_all_notes()
		Command.REPEAT: _notes.repeat_selection()
		Command.HEAR_NOTE, Command.HEAR_CHORD: _notes.audition_pitch(command == Command.HEAR_CHORD)
		Command.PLAY: _notes.get_node("%Preview").get_node("%PreviewPlay").pressed.emit()
		Command.LOOP: _notes.toggle_selection_loop()
		Command.GOTO: _notes.get_node("%Preview").open_editor_go_to()
		Command.SELECT_BAR: _notes.measure_actions().id_pressed.emit(0)
		Command.CHORD: _notes.get_node("%ChordEntry").pressed.emit()
		Command.REMOVE: _notes.get_node("%Delete").pressed.emit()
		Command.ADD_TRACK: _notes.add_track()
		Command.RENAME_TRACK: _notes.manage_track(false)
		Command.DUPLICATE_TRACK: _notes.duplicate_track(_selected_track_option, _context_track(_selected_track_option))
		Command.NEW: new_requested.emit()
		Command.OPEN_LIBRARY: open_requested.emit()
		Command.OPEN_FILE: external_open_requested.emit()
		Command.SAVE: _notes.save_document(false)
		Command.SAVE_AS: _notes.save_document(true)
		Command.CUT, Command.COPY: _notes.copy_selection(command == Command.CUT)
		Command.PASTE: _notes.paste_selection()
		Command.EXTRACT_PARTS:
			var source: Dictionary = _notes.part_extraction_source() if _editing_score else {}
			%ExtractParts.present(str(_song.path), str(source.get("id", _track.get("editor_source_part_id", ""))),
				_song_track_index(), source.get("xml"))
		Command.PRINT_PDF: _notes.get_node("%Preview").choose_editor_pdf_destination()
		Command.EXPORT: export_requested.emit()
		Command.EXPORT_COLLECTION: export_collection_requested.emit()
		Command.METADATA: metadata_requested.emit()
		Command.FINGERING: fingering_requested.emit()
		Command.LEGACY_COPY: legacy_copy_requested.emit()
		Command.TRIAL: trial_requested.emit()
	return true


func handle_file_shortcut(event: InputEventKey) -> bool:
	if not event.is_command_or_control_pressed() or event.alt_pressed: return false
	if event.shift_pressed: return event.keycode == KEY_S and run_command(Command.SAVE_AS)
	match event.keycode:
		KEY_E: return run_command(Command.FIND)
		KEY_O: return run_command(Command.OPEN_LIBRARY)
		KEY_N: return run_command(Command.NEW)
	return false


func has_preview_dialog() -> bool:
	return %CommandSearch.visible or %NoteContext.visible or _notes.has_open_dialog() or %ExtractParts.is_open() \
		or (is_instance_valid(_track_context) and _track_context.visible)


func present(song: Dictionary, tracks: Array, selected_index := 0) -> void:
	_song = song
	_tracks = tracks
	_track = _tracks[clampi(selected_index, 0, _tracks.size() - 1)] if not _tracks.is_empty() else {}
	_refresh_document_chrome()


func set_track(track: Dictionary, loading := false) -> void:
	_track = track
	_loading = loading
	_refresh_document_chrome()


func _select_track(index: int) -> void:
	var action: Variant = _track_picker.get_item_metadata(index)
	if action is String:
		_track_picker.select(_selected_track_option)
		_notes.manage_track(action == "delete")
		return
	if _editing_draft:
		_notes.choose_draft_track(index)
		return
	if _editing_score and _notes.has_track_changes():
		var working: Array = _notes.working_tracks()
		if index in range(working.size()): _notes.choose_working_track(working[index])
		return
	if index not in range(_tracks.size()): return
	var previous := _selected_track_option if _editing_score else _song_track_index()
	_track_picker.select(previous)
	if index == previous: return
	if _editing_score: track_selected.emit(index)
	elif before_change.is_valid(): before_change.call(track_selected.emit.bind(index))
	else: track_selected.emit(index)


func _on_track_picker_input(event: InputEvent) -> void:
	if not _editing_score or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_RIGHT: return
	_track_picker.accept_event()
	if event.pressed: return
	var at: Vector2 = _track_picker.get_global_transform_with_canvas() * event.position
	if not _track_picker.get_window().gui_embed_subwindows: at = Vector2(DisplayServer.mouse_get_position())
	_open_track_context(_selected_track_option, Vector2i(at))


func _on_track_list_input(event: InputEvent) -> void:
	if not _editing_score or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_RIGHT: return
	var list := _track_picker.get_popup()
	list.set_input_as_handled()
	if event.pressed: return
	var index := list.get_focused_item()
	if index not in range(_track_count): return
	var at := list.position + Vector2i(event.position)
	list.hide()
	_open_track_context.call_deferred(index, at)


func _context_track(index: int) -> Dictionary:
	if _editing_draft: return {}
	var tracks: Array = _notes.working_tracks() if _notes.has_track_changes() else _tracks
	return tracks[index] if index in range(tracks.size()) else {}


func _open_track_context(index: int, at: Vector2i) -> void:
	if not _editing_score or _busy or _loading or index not in range(_track_count): return
	var track := _context_track(index)
	if not _editing_draft and track.is_empty(): return
	_context_track_index = index
	_style_popup(_track_context)
	_track_context.clear()
	_track_context.add_item(tr("editor.track.duplicate"), TrackCommand.DUPLICATE)
	_track_context.add_item(tr("editor.track.delete"), TrackCommand.DELETE)
	_track_context.set_item_disabled(0, not _notes.can_duplicate_track(track))
	_track_context.set_item_disabled(1, not _notes.can_manage_track(true, track))
	_track_context.add_item(tr("editor.track.rename"), TrackCommand.RENAME)
	_track_context.set_item_disabled(2, not _notes.can_manage_track(false, track))
	_track_context.add_separator()
	_track_context.add_item(tr("editor.notes.add_track"), TrackCommand.ADD)
	_track_context.set_item_disabled(4, not _notes.can_add_track())
	_track_context.popup(Rect2i(at, Vector2i.ZERO))


func _run_track_context_command(command: int) -> void:
	var index := _context_track_index
	_context_track_index = -1
	if not _editing_score or _busy or _loading or index not in range(_track_count): return
	var track := _context_track(index)
	if not _editing_draft and track.is_empty(): return
	if command == TrackCommand.DUPLICATE:
		_notes.duplicate_track(index, track)
	elif command == TrackCommand.ADD:
		run_command(Command.ADD_TRACK)
	elif command in [TrackCommand.DELETE, TrackCommand.RENAME] and _notes.can_manage_track(command == TrackCommand.DELETE, track):
		if _editing_draft: _notes.choose_draft_track(index)
		else: _notes.choose_working_track(track)
		_notes.manage_track(command == TrackCommand.DELETE)


func set_workbench_visible(show_bar: bool, editing: bool) -> void:
	_bar.visible = show_bar
	if not show_bar:
		if _track_context.visible: _track_context.hide()
		%NoteContext.hide()
		%CommandSearch.hide()
		return
	_editing_score = editing
	_editing_draft = editing and _notes.is_new_score()
	_refresh_document_chrome()


func show_browser() -> void:
	if _busy or _loading: return
	_notes.show_browsing_score(_song, _track, preferred_notation)


func set_busy(busy: bool) -> void:
	_busy = busy
	_notes.set_document_loading(busy)
	_refresh_document_chrome()


func set_collection_available(available: bool) -> void:
	_collection_available = available


func set_status(message: String) -> void:
	_status.text = message
	_status.tooltip_text = message


func _song_track_index() -> int:
	for index in _tracks.size():
		if _tracks[index].get("id") == _track.get("id"): return index
	return -1


func _refresh_document_chrome() -> void:
	if not is_instance_valid(_bar): return
	var labels := PackedStringArray()
	var working_score: bool = _editing_score and _notes.has_track_changes()
	var tracks: Array = _notes.working_tracks() if working_score else _tracks
	if _editing_draft:
		labels = _notes.draft_track_labels()
	else:
		for track: Dictionary in tracks: labels.append(Instruments.part_name(track))
	_track_count = labels.size()
	var selected := int(_notes.draft_track_index()) if _editing_draft else _song_track_index()
	if _editing_score and not _editing_draft and not _notes.active_source_track_id().is_empty():
		selected = tracks.find_custom(func(t: Dictionary) -> bool: return t.id == _notes.active_source_track_id())
	_track_picker.clear()
	for index: int in labels.size():
		var label := labels[index]
		_track_picker.add_item("%d · %s" % [index + 1, label] if _editing_draft and labels.size() > 1 else label)
	if labels.is_empty():
		_track_picker.add_item(tr("editor.workbench.track"))
		selected = 0
	var manageable: bool = _editing_score and _notes.can_manage_track(false)
	if manageable:
		_track_picker.add_separator()
		for command: Array in [["rename", "editor.track.rename"], ["delete", "editor.track.delete"]]:
			_track_picker.add_item(tr(command[1]))
			_track_picker.set_item_metadata(_track_picker.item_count - 1, command[0])
			_track_picker.set_item_disabled(_track_picker.item_count - 1, not _notes.can_manage_track(command[0] == "delete"))
	_selected_track_option = maxi(0, selected)
	_track_picker.select(_selected_track_option)
	_track_picker.disabled = _busy or _loading or (labels.size() < 2 and not manageable)
	_track_picker.tooltip_text = _track_picker.text
	_add_track_button.disabled = not _editing_score or not _notes.can_add_track()
	_score_info_button.disabled = not can_run(Command.METADATA)
	_trial_button.disabled = not can_run(Command.TRIAL)
	if _busy or _loading: _trial_button.tooltip_text = tr("读取曲谱…")
	elif _editing_draft or _song.is_empty(): _trial_button.tooltip_text = tr("editor.workbench.trial_save_first")
	elif _trial_button.disabled: _trial_button.tooltip_text = tr("此音轨没有可演奏的音符。")
	else: _trial_button.tooltip_text = ""
	_title.text = _notes.draft_document_title() if _editing_draft else str(_song.get("title", ""))
	_title.tooltip_text = _title.text
	_fit_track_controls.call_deferred()
