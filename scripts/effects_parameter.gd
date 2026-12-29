extends VBoxContainer
signal edited(key: String, value: float)
var definition: Dictionary = {}


func _ready() -> void:
	%Knob.value_changed.connect(_edit)
	%Slider.value_changed.connect(_edit)
	%Value.value_changed.connect(_edit)
	%Choice.item_selected.connect(func(index: int): _edit(float(index)))


func configure(info: Dictionary, value: float) -> void:
	definition = info
	for control: Range in [%Knob, %Slider, %Value]:
		control.min_value = info.min
		control.max_value = info.max
		control.step = info.step
	%Knob.default_value = info.default
	%Value.suffix = str(info.get("unit", ""))
	%Choice.visible = info.has("choices")
	%Value.visible = not %Choice.visible
	_translate()
	sync_value(value)


func sync_value(value: float) -> void:
	for control: Range in [%Knob, %Slider, %Value]: control.set_value_no_signal(value)
	%Knob.queue_redraw()
	if %Choice.item_count > 0: %Choice.select(roundi(value))
	%Knob.tooltip_text = "%s: %s %s" % [tr(str(definition.get("title", ""))), str(value), definition.get("unit", "")]


func _edit(value: float) -> void:
	sync_value(value)
	edited.emit(str(definition.name), value)


func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]: _translate()


func _translate() -> void:
	if definition.is_empty(): return
	%Title.text = tr(str(definition.title))
	%Knob.accessibility_name = %Title.text
	%Slider.accessibility_name = %Title.text
	%Value.accessibility_name = %Title.text
	%Choice.clear()
	for choice: String in definition.get("choices", []): %Choice.add_item(tr(choice))
	if %Choice.item_count > 0: %Choice.select(clampi(roundi(%Knob.value), 0, %Choice.item_count - 1))
	var font_size := maxi(16, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.9))
	for node in [%Title, %Value, %Choice]:
		if node.get_theme_font_size("font_size") != font_size: node.add_theme_font_size_override("font_size", font_size)
	if %Value.get_line_edit().get_theme_font_size("font_size") != font_size: %Value.get_line_edit().add_theme_font_size_override("font_size", font_size)
	custom_minimum_size.x = font_size * 7.0
