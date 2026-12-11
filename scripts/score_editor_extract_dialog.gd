extends Node
## A part selection is independent of which track the editor is displaying.

signal status(message: String)
const Parts := preload("res://scripts/score_editor_extract_parts.gd")
var _document := {}
var _path := ""
var _selected: Array[String] = []
var _choosing_file := false


func _ready() -> void:
	%Choose.confirmed.connect(_choose_file)
	%Choose.canceled.connect(_clear)
	%Destination.file_selected.connect(_save)
	%Destination.canceled.connect(_clear)
	%Retry.confirmed.connect(_choose_file)
	%Retry.canceled.connect(_clear)


func is_open() -> bool:
	return %Choose.visible or %Retry.visible or _choosing_file


func present(path: String, selected_id: String, selected_index: int, working_xml: Variant = null) -> void:
	_document = Parts.open_score(path, working_xml)
	if _document.is_empty():
		status.emit(tr(Parts.INVALID))
		return
	_path = ProjectSettings.globalize_path(path)
	for child in %PartList.get_children():
		%PartList.remove_child(child)
		child.queue_free()
	var ids: Array = _document.names.keys()
	if not ids.has(selected_id): selected_id = ids[clampi(selected_index, 0, ids.size() - 1)]
	_selected.assign([selected_id])
	for id: String in ids:
		var box := CheckBox.new()
		var part_name := str(_document.names[id])
		box.text = part_name if not part_name.is_empty() else id
		box.theme_type_variation = &"ScoreEditorCheck"
		box.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.button_pressed = id == selected_id
		box.toggled.connect(_toggle.bind(id))
		%PartList.add_child(box)
	%Choose.title = tr("editor.parts.action")
	%Choose.ok_button_text = tr("editor.parts.save")
	%Choose.cancel_button_text = tr("取消")
	%Choose.get_ok_button().disabled = false
	%Choose.popup_centered_clamped(Vector2i(460, 110 + mini(ids.size(), 10) * 40))


func _toggle(enabled: bool, id: String) -> void:
	if enabled: _selected.append(id)
	else: _selected.erase(id)
	%Choose.get_ok_button().disabled = _selected.is_empty()


func _choose_file() -> void:
	_choosing_file = true
	%Destination.title = tr("editor.parts.save")
	%Destination.current_dir = _path.get_base_dir()
	var archive := _document.has("archive")
	var extension := "mxl" if archive else "musicxml"
	%Destination.filters = PackedStringArray(["*.%s;MusicXML" % extension])
	%Destination.current_file = _path.get_file().get_basename() + " - " + tr("editor.parts.suffix") + "." + extension
	%Destination.popup_centered_ratio(0.7)


func _save(path: String) -> void:
	_choosing_file = false
	var extension := ".mxl" if _document.has("archive") else ".musicxml"
	var target := path if not path.get_extension().is_empty() else path + extension
	var error := Parts.save(_document, _selected, target)
	if error.is_empty():
		status.emit(tr("editor.parts.saved") + " · " + target.get_file())
		_clear()
		return
	%Retry.title = tr("editor.parts.save")
	%Retry.dialog_text = tr(error)
	%Retry.ok_button_text = tr("editor.parts.save")
	%Retry.cancel_button_text = tr("取消")
	%Retry.popup_centered()


func _clear() -> void:
	_choosing_file = false
	_document.clear()
	_selected.clear()
