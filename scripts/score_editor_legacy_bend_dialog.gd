extends ConfirmationDialog
## GP3–5 store an ordered list of positions, pitches, and vibrato flags.

signal points_accepted(points: Array)

const MAX_POINTS := 240
const POSITION_STEP := 100.0 / 60.0
const PITCH_UNITS := 50.0
const DEFAULT := [[0, 0, false], [30, 50, false], [60, 50, false]]

var _enabled := CheckBox.new()
var _points := VBoxContainer.new()
var _add := Button.new()
var _headings: Array[Label] = []


func _ready() -> void:
	var content := VBoxContainer.new()
	add_child(content)
	content.add_child(_enabled)
	var headings := HBoxContainer.new()
	content.add_child(headings)
	for width: float in [130.0, 130.0, 120.0]:
		var label := Label.new()
		label.custom_minimum_size.x = width
		_headings.append(label)
		headings.add_child(label)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(444.0, 188.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	scroll.add_child(_points)
	_points.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(_add)
	_add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_add.pressed.connect(_append_point)
	_enabled.toggled.connect(_refresh.unbind(1))
	confirmed.connect(_submit)


func present(points: Array) -> void:
	title = tr("editor.technique.bend_curve")
	_enabled.text = title
	_headings[0].text = tr("editor.technique.point_position")
	_headings[1].text = tr("editor.technique.point_pitch")
	_headings[2].text = tr("editor.technique.vibrato")
	_add.text = tr("editor.technique.add_bend_point")
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	for row: Node in _points.get_children():
		_points.remove_child(row)
		row.queue_free()
	for point: Array in DEFAULT if points.is_empty() else points: _insert_point(point)
	_enabled.set_pressed_no_signal(not points.is_empty())
	_refresh()
	popup_centered()


func _spin(row: HBoxContainer, minimum: float, maximum: float, step: float, value: float) -> void:
	var field := SpinBox.new()
	field.min_value = minimum
	field.max_value = maximum
	field.step = step
	field.custom_minimum_size.x = 130.0
	field.set_value_no_signal(value)
	field.value_changed.connect(_refresh.unbind(1))
	row.add_child(field)
	register_text_enter(field.get_line_edit())


func _insert_point(point: Array, target := -1) -> void:
	var row := HBoxContainer.new()
	_points.add_child(row)
	if target >= 0: _points.move_child(row, target)
	_spin(row, 0.0, 100.0, 0.01, float(point[0]) * POSITION_STEP)
	_spin(row, -24.0, 24.0, 1.0 / PITCH_UNITS, float(point[1]) / PITCH_UNITS)
	var vibrato := CheckBox.new()
	vibrato.custom_minimum_size.x = 120.0
	vibrato.set_pressed_no_signal(bool(point[2]))
	vibrato.tooltip_text = tr("editor.technique.vibrato")
	row.add_child(vibrato)
	var remove := Button.new()
	remove.text = "−"
	remove.custom_minimum_size.x = 34.0
	remove.tooltip_text = tr("删除")
	remove.pressed.connect(_remove_point.bind(row))
	row.add_child(remove)


func _append_point() -> void:
	var points := _values()
	if points.size() >= MAX_POINTS: return
	if points.size() == 1:
		var point: Array = points[0]
		var start: bool = point[0] == 60
		_insert_point([0 if start else 60, point[1], false], 0 if start else 1)
		_refresh()
		return
	var location := 0
	var width := -1
	for i in range(1, points.size()):
		var gap: int = points[i][0] - points[i - 1][0]
		if gap <= width: continue
		location = i
		width = gap
	var from: Array = points[location - 1]
	var to: Array = points[location]
	_insert_point([roundi((from[0] + to[0]) * 0.5), roundi((from[1] + to[1]) * 0.5), false], location)
	_refresh()


func _remove_point(row: HBoxContainer) -> void:
	_points.remove_child(row)
	row.queue_free()
	_refresh()


func _values() -> Array:
	var values := []
	for row: HBoxContainer in _points.get_children():
		values.append([roundi(row.get_child(0).value / POSITION_STEP), roundi(row.get_child(1).value * PITCH_UNITS),
			row.get_child(2).button_pressed])
	return values


func _refresh() -> void:
	var enabled := _enabled.button_pressed
	var count := _points.get_child_count()
	_add.disabled = not enabled or count >= MAX_POINTS
	for row: HBoxContainer in _points.get_children():
		row.get_child(0).editable = enabled
		row.get_child(1).editable = enabled
		row.get_child(2).disabled = not enabled
		row.get_child(3).disabled = not enabled or count <= 1
	get_ok_button().disabled = enabled and not _ordered(_values())


func _ordered(points: Array) -> bool:
	if points.is_empty(): return false
	for i in range(1, points.size()):
		if points[i - 1][0] > points[i][0]: return false
	return true


func _submit() -> void:
	for row: HBoxContainer in _points.get_children():
		row.get_child(0).apply()
		row.get_child(1).apply()
	var points := _values() if _enabled.button_pressed else []
	if points.is_empty() or _ordered(points): points_accepted.emit(points)
