extends Node
## Collection transfer choices and explicit resolution of library conflicts.

signal imported(result: Dictionary)
signal exported(result: Dictionary)

const Archive = preload("res://scripts/score_collection_archive.gd")
const Locale = preload("res://scripts/ui_locale.gd")

var library_root := "res://songs"
var _jobs: Array[Dictionary] = []
var _thread: Thread
var _current := {}
var _pending := {}
var _conflict_name := ""
var _source_to_export := ""
var _export_title_key := "score_editor.export_collection"
var _destination: ConfirmationDialog
var _library_button: Button
var _picker: FileDialog
var _source_picker: FileDialog
var _conflict: ConfirmationDialog
var _save_as: ConfirmationDialog
var _save_as_name: LineEdit
var _save_as_button: Button


func _ready() -> void:
	set_process(false)
	_destination = ConfirmationDialog.new()
	_destination.confirmed.connect(_open_export_picker)
	_destination.custom_action.connect(_on_destination_action)
	_library_button = _destination.add_button("", false, "library")
	add_child(_destination)
	_picker = FileDialog.new()
	_picker.use_native_dialog = true
	_picker.access = FileDialog.ACCESS_FILESYSTEM
	_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_picker.file_selected.connect(_on_export_selected)
	add_child(_picker)
	_source_picker = FileDialog.new()
	_source_picker.use_native_dialog = true
	_source_picker.access = FileDialog.ACCESS_FILESYSTEM
	_source_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_source_picker.dir_selected.connect(_on_collection_source_selected)
	add_child(_source_picker)
	_conflict = ConfirmationDialog.new()
	_conflict.canceled.connect(_cancel_conflict)
	_conflict.confirmed.connect(_overwrite)
	_conflict.custom_action.connect(_on_conflict_action)
	_save_as_button = _conflict.add_button("", false, "save_as")
	add_child(_conflict)
	_save_as = ConfirmationDialog.new()
	_save_as.canceled.connect(_cancel_conflict)
	_save_as.confirmed.connect(_save_with_new_name)
	_save_as_name = LineEdit.new()
	_save_as_name.custom_minimum_size.x = 280.0
	_save_as_name.text_changed.connect(_validate_save_as_name)
	_save_as_name.text_submitted.connect(func(_name: String) -> void:
		if not _save_as.get_ok_button().disabled: _save_with_new_name())
	_save_as.add_child(_save_as_name)
	add_child(_save_as)
	_translate()


func apply_theme(ui_theme: Theme) -> void:
	# This controller is a Node, so its windows have no inherited Control theme.
	for dialog: ConfirmationDialog in [_destination, _conflict, _save_as]:
		dialog.theme = ui_theme


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _translate()


func has_open_dialog() -> bool:
	return _destination.visible or _picker.visible or _source_picker.visible or _conflict.visible or _save_as.visible


func choose_collection_source(suggested_folder: String) -> void:
	_source_picker.current_dir = ProjectSettings.globalize_path(suggested_folder)
	_source_picker.popup_centered()


func _on_collection_source_selected(path: String) -> void:
	_source_picker.hide()
	var source := path.trim_suffix("/")
	choose_export(source, source.get_file(), true)


func choose_export(source_path: String, suggested_filename: String, collection: bool) -> void:
	_source_to_export = source_path
	_export_title_key = "score_editor.export_collection" if collection else "score_editor_export"
	_picker.current_file = suggested_filename.trim_suffix(".zip") + ".zip"
	_destination.title = tr(_export_title_key)
	_destination.popup_centered()


func _open_export_picker() -> void:
	_destination.hide()
	_picker.title = tr(_export_title_key)
	_picker.popup_centered()


func _on_destination_action(action: StringName) -> void:
	if action != &"library": return
	_destination.hide()
	_jobs.append({"kind": "copy", "source": _source_to_export, "root": library_root, "action": "", "name": ""})
	set_process(true)


func import_paths(paths: PackedStringArray) -> void:
	for path: String in paths:
		_jobs.append({"kind": "import", "source": path, "root": library_root, "action": "", "name": ""})
	if not _jobs.is_empty(): set_process(true)


func _on_export_selected(path: String) -> void:
	if path.get_extension().to_lower() != "zip": path += ".zip"
	_jobs.append({"kind": "export", "source": _source_to_export, "destination": path})
	set_process(true)


func _process(_delta: float) -> void:
	if not _pending.is_empty():
		set_process(false)
		return
	if _thread != null:
		if _thread.is_alive(): return
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_finish(result)
		return
	if _jobs.is_empty():
		set_process(false)
		return
	_current = _jobs.pop_front()
	_thread = Thread.new()
	if _thread.start(_execute.bind(_current)) != OK:
		_thread = null
		_finish(Archive.ScoreIssue.failure("COLLECTION_THREAD", "library.copy_failed"))


static func _execute(job: Dictionary) -> Dictionary:
	match job.kind:
		"export": return Archive.export_collection(job.source, job.destination)
		"copy": return Archive.copy_to_library(job.source, job.root, job.action, job.name)
		_: return Archive.import_collection(job.source, job.root, job.action, job.name)


func _finish(result: Dictionary) -> void:
	if _current.kind == "export":
		exported.emit(result)
	elif result.get("conflict", false):
		_pending = _current
		_conflict_name = str(result.name)
		_translate_conflict()
		if _current.action == "save_as":
			_prompt_save_as(_conflict_name + " (2)")
		else:
			_conflict.dialog_text = Locale.message("score_editor.collection_conflict", {"name": _conflict_name})
			_conflict.get_ok_button().disabled = not bool(result.get("can_overwrite", false))
			_conflict.popup_centered()
			_conflict.get_cancel_button().grab_focus()
	elif _current.kind == "copy":
		result["to_library"] = true
		exported.emit(result)
	else:
		imported.emit(result)
	_current = {}


func _overwrite() -> void:
	if _pending.is_empty(): return
	_conflict.hide()
	_retry("overwrite", "")


func _on_conflict_action(action: StringName) -> void:
	if action != &"save_as" or _pending.is_empty(): return
	_conflict.hide()
	_prompt_save_as(_conflict_name + " (2)")


func _prompt_save_as(suggestion: String) -> void:
	_save_as_name.text = suggestion
	_validate_save_as_name(suggestion)
	_save_as.popup_centered()
	_save_as_name.grab_focus()
	_save_as_name.select_all()


func _validate_save_as_name(value: String) -> void:
	_save_as.get_ok_button().disabled = not Archive._safe_name(value.strip_edges())


func _save_with_new_name() -> void:
	if _pending.is_empty(): return
	_save_as.hide()
	_retry("save_as", _save_as_name.text.strip_edges())


func _retry(action: String, name: String) -> void:
	_pending.action = action
	_pending.name = name
	_jobs.push_front(_pending)
	_pending = {}
	set_process(true)


func _cancel_conflict() -> void:
	_pending = {}
	set_process(true)


func _translate() -> void:
	_destination.title = tr(_export_title_key)
	_destination.dialog_text = tr("editor.archive.destination")
	_destination.ok_button_text = tr("editor.archive.export_zip")
	_destination.cancel_button_text = tr("取消")
	_library_button.text = tr("editor.archive.copy_to_library")
	_picker.title = tr(_export_title_key)
	_picker.filters = PackedStringArray(["*.zip ; ZIP"])
	_source_picker.title = tr("score_editor.export_collection")
	_translate_conflict()


func _translate_conflict() -> void:
	var direct_copy: bool = _pending.get("kind", "") == "copy"
	_conflict.title = tr("editor.archive.copy_to_library" if direct_copy else "score_editor.collection_import")
	_conflict.ok_button_text = tr("editor.archive.replace_folder" if direct_copy else "score_editor.collection_overwrite")
	_conflict.cancel_button_text = tr("取消")
	_save_as_button.text = tr("editor.archive.save_folder_as" if direct_copy else "score_editor.collection_save_as")
	_save_as.title = _save_as_button.text
	_save_as.ok_button_text = _save_as_button.text
	_save_as.cancel_button_text = tr("取消")
	_save_as_name.placeholder_text = tr("editor.archive.folder_name" if direct_copy else "score_editor.collection_name")


func _exit_tree() -> void:
	if _thread != null: _thread.wait_to_finish()
