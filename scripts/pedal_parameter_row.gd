extends VBoxContainer
## Compact pedalboard editor. The selected pedal owns the live parameter value.
signal edited(key: String, value: float)
var definition: Dictionary = {}


func _ready() -> void:
	%Slider.value_changed.connect(_edit)
	%Value.value_changed.connect(_edit)


func configure(info: Dictionary, initial: float) -> void:
	definition = info
	for control: Range in [%Slider, %Value]:
		control.min_value = info.min
		control.max_value = info.max
		control.step = info.step
	%Value.suffix = str(info.get("unit", ""))
	_translate()
	sync_value(initial)


func sync_value(value: float) -> void:
	if not is_equal_approx(%Slider.value, value): %Slider.set_value_no_signal(value)
	# Leave the pending text and caret alone when another control is edited.
	if not is_equal_approx(%Value.value, value): %Value.set_value_no_signal(value)
	_refresh_choice()


func _refresh_choice() -> void:
	%Choice.visible = definition.has("choices")
	if %Choice.visible:
		var choices: Array = definition.choices
		%Choice.text = tr(str(choices[clampi(roundi(%Slider.value), 0, choices.size() - 1)]))


func _edit(value: float) -> void:
	sync_value(value)
	edited.emit(str(definition.name), value)


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]:
		_translate()


func _translate() -> void:
	if definition.is_empty(): return
	var title := tr(str(definition.title))
	var hint := tr(str(definition.get("hint", "")))
	%Title.text = title
	for control: Control in [%Title, %Slider, %Value, %Value.get_line_edit()]:
		control.tooltip_text = hint
		control.accessibility_name = title
	var font_size := maxi(14, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.8))
	for control: Control in [%Title, %Value, %Choice, %Value.get_line_edit()]:
		if control.get_theme_font_size("font_size") != font_size:
			control.add_theme_font_size_override("font_size", font_size)
	%Value.custom_minimum_size.x = ceilf(font_size * 5.6)
	_refresh_choice()
