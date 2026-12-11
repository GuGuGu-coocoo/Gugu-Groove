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
	LEGACY_COPY, TRIAL, EXTRACT_PARTS, PRINT_PDF, CUT, COPY, PASTE }

const Instruments := preload("res://scripts/midi_instruments.gd")
const FILE_MENU := [
	[Command.NEW, "editor.notes.new"], [Command.OPEN_FILE, "editor.open_external"], [Command.OPEN_LIBRARY, "score_editor_open"],
	[], [Command.SAVE, "保存"], [Command.SAVE_AS, "另存为"],
	[], [Command.EXTRACT_PARTS, "editor.parts.action"], [Command.PRINT_PDF, "editor.print.export"],
	[Command.EXPORT, "score_editor_export"], [Command.EXPORT_COLLECTION, "score_editor.export_collection"],
]
const SCORE_MENU := [
	[Command.CUT, "editor.clipboard.cut"], [Command.COPY, "editor.clipboard.copy"], [Command.PASTE, "editor.clipboard.paste"], [],
	[Command.METADATA, "曲目信息"], [Command.FINGERING, "midi.fingering.edit"],
	[Command.LEGACY_COPY, "editor.legacy.convert"], [], [Command.TRIAL, "score_editor_trial"],
]

var notation_mode: String:
	get: return _notes.editing_notation_mode() if is_instance_valid(_notes) else _preferred_notation
	set(value): _preferred_notation = value

var before_change: Callable
var _preferred_notation := "both"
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
	preview.editor_pdf_status.connect(func(key: String) -> void: set_status(tr(key)))
	get_viewport().size_changed.connect(_fit_track_controls, CONNECT_DEFERRED)
	_track_picker.theme_changed.connect(_fit_track_controls, CONNECT_DEFERRED)
	for menu: MenuButton in [_file_menu, _score_menu]:
		menu.about_to_popup.connect(_refresh_commands)
		menu.get_popup().id_pressed.connect(run_command)
	_track_picker.item_selected.connect(_select_track)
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
		popup.add_item(tr(row[1]), row[0])
		var key := {Command.NEW: KEY_N, Command.OPEN_LIBRARY: KEY_O, Command.SAVE: KEY_S,
			Command.CUT: KEY_X, Command.COPY: KEY_C, Command.PASTE: KEY_V}.get(row[0], KEY_NONE) as Key
		if key != KEY_NONE:
			popup.set_item_accelerator(popup.item_count - 1, key | (KEY_MASK_META if OS.has_feature("macos") else KEY_MASK_CTRL))


func _refresh_commands() -> void:
	for menu: MenuButton in [_file_menu, _score_menu]:
		var popup := menu.get_popup()
		for index in popup.item_count:
			if not popup.is_item_separator(index):
				popup.set_item_disabled(index, not can_run(popup.get_item_id(index)))


func can_run(command: int) -> bool:
	if _busy: return false
	var has_song := not _song.is_empty() and not _editing_draft
	var format := str(_song.get("format", ""))
	match command:
		Command.NEW, Command.OPEN_LIBRARY, Command.OPEN_FILE: return true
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
	if not event.is_command_or_control_pressed() or event.shift_pressed or event.alt_pressed: return false
	match event.keycode:
		KEY_O: return run_command(Command.OPEN_LIBRARY)
		KEY_N: return run_command(Command.NEW)
	return false


func has_preview_dialog() -> bool:
	return _notes.has_open_dialog() or %ExtractParts.is_open()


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


func set_workbench_visible(show_bar: bool, editing: bool) -> void:
	_bar.visible = show_bar
	if not show_bar: return
	_editing_score = editing
	_editing_draft = editing and _notes.is_new_score()
	_refresh_document_chrome()


func show_browser() -> void:
	if _busy or _loading: return
	_notes.show_browsing_score(_song, _track, _preferred_notation)


func preferred_notation() -> String:
	return _preferred_notation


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
		_track_picker.set_item_disabled(_track_picker.item_count - 1, not _notes.can_manage_track(true))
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
