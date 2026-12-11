extends ConfirmationDialog

signal ratio_accepted(actual: int, normal: int)
signal group_removed

const Tuplets := preload("res://scripts/score_editor_tuplets.gd")
var _actual := SpinBox.new()
var _normal := SpinBox.new()
var _remove: Button


func _ready() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_actual.min_value = 2
	_normal.min_value = 1
	for control: SpinBox in [_actual, _normal]:
		control.max_value = Tuplets.MAX_NUMBER
		control.step = 1
		control.custom_minimum_size.x = 96
		control.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_CENTER
		register_text_enter(control.get_line_edit())
	_actual.value_changed.connect(_refresh_ratio.unbind(1))
	_normal.value_changed.connect(_refresh_ratio.unbind(1))
	dialog_hide_on_ok = false
	row.add_child(_actual)
	var separator := Label.new()
	separator.text = ":"
	row.add_child(separator)
	row.add_child(_normal)
	add_child(row)
	_remove = add_button("", false, "remove")
	custom_action.connect(func(_action: StringName) -> void:
		hide()
		group_removed.emit())
	confirmed.connect(_accept)


func present(selection_count: int, has_group: bool, current_ratio := Vector2i.ZERO) -> void:
	title = tr("editor.tuplets.title")
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	_actual.tooltip_text = tr("editor.tuplets.actual")
	_normal.tooltip_text = tr("editor.tuplets.normal")
	_actual.get_line_edit().accessibility_name = _actual.tooltip_text
	_normal.get_line_edit().accessibility_name = _normal.tooltip_text
	_remove.text = tr("editor.tuplets.remove")
	_remove.visible = has_group
	_actual.editable = selection_count == 1 and current_ratio == Vector2i.ZERO
	if current_ratio != Vector2i.ZERO:
		_actual.value = current_ratio.x
		_normal.value = current_ratio.y
	else:
		_actual.value = selection_count if selection_count > 1 else 3
		_normal.value = 2.0 ** floorf(log(maxf(2.0, _actual.value - 1.0)) / log(2.0))
		if _actual.value == _normal.value: _normal.value = 1
	_refresh_ratio()
	popup_centered()


func _refresh_ratio() -> void:
	get_ok_button().disabled = not Tuplets.ratio_valid(roundi(_actual.value), roundi(_normal.value))


func _accept() -> void:
	_actual.apply()
	_normal.apply()
	var actual := roundi(_actual.value)
	var normal := roundi(_normal.value)
	if not Tuplets.ratio_valid(actual, normal): return
	hide()
	ratio_accepted.emit(actual, normal)
