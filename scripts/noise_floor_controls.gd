extends VBoxContainer

const Locale = preload("res://scripts/ui_locale.gd")
## Shared presentation. The settings page and the pedal have independent models.
var _recognition := false
var _model: RefCounted
var _selected_id := ""


func _ready() -> void:
	%Learn.pressed.connect(func():
		if _recognition: _model.learn_once()
		elif _model != null: _model.learn_once(_selected_id))
	%Automatic.toggled.connect(func(enabled: bool):
		if _recognition: _model.set_automatic(enabled)
		elif _model != null: _model.set_automatic(enabled, _selected_id)
		_refresh())
	%MarginSlider.value_changed.connect(_edit_margin)
	%MarginValue.value_changed.connect(_edit_margin)
	_translate()
	_refresh()


func bind_model(model: RefCounted, recognition := false) -> void:
	_recognition = recognition
	if _model != null and _model.changed.is_connected(_refresh): _model.changed.disconnect(_refresh)
	_model = model
	if _model != null:
		_model.changed.connect(_refresh)
		if not _recognition: _model.select_gate(_selected_id)
	_refresh()


func set_selected_effect(id: String) -> void:
	if _selected_id != id:
		_selected_id = id
		if _model != null: _model.select_gate(id)
	_refresh()


func _edit_margin(value: float) -> void:
	if _model != null: _model.set_margin(value)


func _refresh() -> void:
	if not is_node_ready(): return
	var available := _model != null and bool(_model.capture_active) and (_recognition or not _selected_id.is_empty())
	var learning := _model != null and bool(_model.calibrating)
	%Learn.disabled = not available or learning
	%Automatic.disabled = (learning and not _model.automatic) if _recognition else not available
	%MarginSlider.editable = (available or _recognition) and not learning
	%MarginValue.editable = (available or _recognition) and not learning
	if _model == null:
		_set_label(%Floor, tr("底噪 — dBFS"))
		_set_label(%Threshold, tr("实际门限 — dBFS"))
		return
	%Automatic.set_pressed_no_signal(bool(_model.automatic))
	if not is_equal_approx(%MarginSlider.value, float(_model.margin_db)):
		%MarginSlider.set_value_no_signal(float(_model.margin_db))
	if not is_equal_approx(%MarginValue.value, float(_model.margin_db)):
		%MarginValue.set_value_no_signal(float(_model.margin_db))
	if learning:
		_set_label(%Floor, Locale.message("请安静 · 剩余 %.1f 秒", maxf(0, float(_model.remaining_s))))
	elif bool(_model.noise_floor_measured):
		_set_label(%Floor, Locale.message("底噪 %.1f dBFS", float(_model.noise_floor_db)))
	else:
		_set_label(%Floor, tr("底噪 — dBFS"))
	_set_label(%Threshold, Locale.message("实际门限 %.1f dBFS", float(_model.effective_db)) if bool(_model.capture_active) else tr("实际门限 — dBFS"))


func _set_label(label: Label, text: String) -> void:
	if label.text != text: label.text = text


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]:
		_translate()
		_refresh()


func _translate() -> void:
	%Learn.text = tr("采集底噪")
	%Learn.tooltip_text = tr("安静 2 秒，采集一次当前底噪并更新门限。")
	%Automatic.text = tr("自动跟踪底噪")
	%Automatic.tooltip_text = tr("勾选后先安静采集 2 秒，随后持续跟踪底噪变化。")
	%MarginTitle.text = tr("余量 +")
	var hint := tr("自动门限在底噪上增加的余量。调高会更严格，调低会保留轻拨和尾音。")
	for control: Control in [%MarginTitle, %MarginSlider, %MarginValue, %MarginValue.get_line_edit()]:
		control.tooltip_text = hint
		control.accessibility_name = tr("余量 +")
	var font_size := maxi(14, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.8))
	for control: Control in [%Learn, %Automatic, %MarginTitle, %MarginValue, %MarginValue.get_line_edit(), %Floor, %Threshold]:
		if control.get_theme_font_size("font_size") != font_size:
			control.add_theme_font_size_override("font_size", font_size)
	%MarginValue.custom_minimum_size.x = ceilf(font_size * 5.6)
	for label: Label in [%Floor, %Threshold]:
		var font := label.get_theme_font("font")
		label.custom_minimum_size.y = ceilf(font.get_height(font_size))
