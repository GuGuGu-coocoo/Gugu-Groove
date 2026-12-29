extends ConfirmationDialog
## Optional changes from the selected measure onward. Empty fields inherit.

signal changes_accepted(changes: Dictionary)

var _meter := OptionButton.new()
var _key := OptionButton.new()
var _tempo_enabled := CheckBox.new()
var _tempo := SpinBox.new()
var _labels := {}
var _tempo_row := HBoxContainer.new()
var _original_tempo := NAN
var _shown_tempo := 0.0


func _ready() -> void:
	var form := GridContainer.new()
	form.columns = 2
	form.add_theme_constant_override("h_separation", 14)
	form.add_theme_constant_override("v_separation", 8)
	for field: Array in [["meter", _meter], ["key", _key], ["bpm", _tempo]]:
		var label := Label.new()
		_labels[field[0]] = label
		form.add_child(label)
		var control: Control = field[1]
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if control == _tempo:
			form.add_child(_tempo_row)
			_tempo_row.add_child(_tempo_enabled)
			_tempo_row.add_child(_tempo)
		else: form.add_child(control)
	add_child(form)
	_tempo.min_value = 30
	_tempo.max_value = 999
	_tempo.step = 0.1
	_tempo_enabled.toggled.connect(func(enabled: bool) -> void: _tempo.editable = enabled)
	register_text_enter(_tempo.get_line_edit())
	confirmed.connect(_confirm)


func present(bar: int, changes: Dictionary, header: Dictionary, meters: Array, names: Array, options := {}) -> void:
	title = "%s · %d" % [tr("editor.measure.settings"), bar + 1]
	ok_button_text = tr("确定")
	cancel_button_text = tr("取消")
	_labels.meter.text = tr("editor.notes.meter")
	_labels.key.text = tr("editor.notes.key")
	_labels.bpm.text = "BPM"
	for row: Array in [["meter", _meter], ["key", _key], ["bpm", _tempo_row]]:
		var enabled := bool(options.get(row[0], true))
		_labels[row[0]].visible = enabled
		row[1].visible = enabled
	_meter.clear()
	_meter.add_item(tr("editor.measure.inherit"))
	for meter: Vector2i in meters:
		_meter.add_item("%d/%d" % [meter.x, meter.y])
		_meter.set_item_metadata(_meter.item_count - 1, meter)
	_key.clear()
	_key.add_item(tr("editor.measure.inherit"))
	for index in names.size():
		_key.add_item(names[index])
		_key.set_item_metadata(_key.item_count - 1, Vector2i(index % 15 - 7, int(index >= 15)))
	for pair: Array in [[_meter, "meter"], [_key, "key"]]:
		var control: OptionButton = pair[0]
		control.select(0)
		if not changes.has(pair[1]): continue
		for index in range(1, control.item_count):
			if control.get_item_metadata(index) == changes[pair[1]]:
				control.select(index)
				break
	_tempo_enabled.set_pressed_no_signal(changes.has("bpm"))
	_tempo_enabled.disabled = changes.has("bpm") and not options.get("clear_bpm", true)
	_tempo.editable = _tempo_enabled.button_pressed
	_tempo.value = float(changes.get("bpm", header.bpm))
	_original_tempo = float(changes.get("bpm", NAN))
	_shown_tempo = _tempo.value
	popup_centered()


func _confirm() -> void:
	_tempo.apply()
	var changes := {}
	if _meter.visible and _meter.selected > 0: changes.meter = _meter.get_selected_metadata()
	if _key.visible and _key.selected > 0: changes.key = _key.get_selected_metadata()
	if _tempo_row.visible and _tempo_enabled.button_pressed:
		changes.bpm = _original_tempo if is_finite(_original_tempo) and is_equal_approx(_tempo.value, _shown_tempo) else _tempo.value
	changes_accepted.emit(changes)
