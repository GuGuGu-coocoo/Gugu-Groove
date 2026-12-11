extends ConfirmationDialog
## GPIF describes one value over the interval between its two middle offsets.

signal curve_accepted(curve: Dictionary)

const Native := preload("res://scripts/score_editor_gp_techniques.gd")
const POSITIONS := ["BendOriginOffset", "BendMiddleOffset1", "BendMiddleOffset2", "BendDestinationOffset"]
const VALUES := ["BendOriginValue", "BendMiddleValue", "BendDestinationValue"]
const DEFAULT := [0.0, 0.0, 50.0, 50.0, 50.0, 100.0, 100.0]

var _enabled := CheckBox.new()
var _position_label := Label.new()
var _value_label := Label.new()
var _fields: Dictionary[String, SpinBox] = {}
var _initial := {}
var _displayed := {}


func _ready() -> void:
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	add_child(content)
	content.add_child(_enabled)
	content.add_child(_position_label)
	var offsets := HBoxContainer.new()
	content.add_child(offsets)
	for field: String in POSITIONS: _add_field(offsets, field, 0.0, 100.0)
	content.add_child(_value_label)
	var values := HBoxContainer.new()
	content.add_child(values)
	for field: String in VALUES: _add_field(values, field, -24.0, 24.0)
	_enabled.toggled.connect(_refresh_validity.unbind(1))
	confirmed.connect(_submit_curve)


func _add_field(parent: HBoxContainer, field: String, minimum: float, maximum: float) -> void:
	var value := SpinBox.new()
	value.min_value = minimum
	value.max_value = maximum
	value.step = 0.001
	value.custom_minimum_size.x = 90.0
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.value_changed.connect(_refresh_validity.unbind(1))
	_fields[field] = value
	parent.add_child(value)
	register_text_enter(value.get_line_edit())


func present(curve: Dictionary) -> void:
	title = tr("editor.technique.bend_curve")
	_enabled.text = title
	_position_label.text = tr("editor.technique.bend_positions")
	_value_label.text = tr("editor.technique.bend_values")
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	_initial = curve.duplicate()
	_displayed.clear()
	for i in Native.BEND_FIELDS.size():
		var field: String = Native.BEND_FIELDS[i]
		var value := float(curve.get(field, DEFAULT[i]))
		_fields[field].set_value_no_signal(value / 50.0 if field in VALUES else value)
		_displayed[field] = _fields[field].value
	_enabled.set_pressed_no_signal(not curve.is_empty())
	_refresh_validity()
	popup_centered()


func _curve() -> Dictionary:
	var curve := {}
	for field: String in _fields:
		var shown := _fields[field].value
		var native_value := shown * 50.0 if field in VALUES else shown
		curve[field] = _initial.get(field, native_value) if shown == _displayed.get(field) else native_value
	return curve


func _refresh_validity() -> void:
	for value: SpinBox in _fields.values(): value.editable = _enabled.button_pressed
	get_ok_button().disabled = _enabled.button_pressed and not Native.valid_curve(_curve())


func _submit_curve() -> void:
	for value: SpinBox in _fields.values(): value.apply()
	var curve := _curve() if _enabled.button_pressed else {}
	if curve.is_empty() or Native.valid_curve(curve): curve_accepted.emit(curve)
