@tool
extends Control

const Locale = preload("res://scripts/ui_locale.gd")
## One physical assembly for the board, library and drag preview.

signal parameter_edited(key: String, value: float)
signal toggled(enabled: bool)
signal remove_requested

const ENCLOSURE_SIZE := Vector2(200, 344)
const KEYS: Array[StringName] = [&"threshold_db", &"attack_ms", &"release_ms"]

@onready var knobs: Array[Range] = [%Threshold, %Attack, %Release]
@onready var captions: Array[Label] = [%ThresholdTitle, %AttackTitle, %ReleaseTitle]
var parameter_hints := PackedStringArray(["", "", ""])
var interactive := false
var _selected := false


func _ready() -> void:
	resized.connect(_fit_enclosure)
	for i in knobs.size():
		knobs[i].value_changed.connect(func(v: float): parameter_edited.emit(KEYS[i], v))
	%Switch.toggled.connect(func(on: bool): toggled.emit(on))
	%Remove.pressed.connect(func(): remove_requested.emit())
	set_interactive(interactive)
	set_enabled_lamp(true)
	var cream_path := "res://assets/effects/common/knob_cream.png"
	if ResourceLoader.exists(cream_path):
		for knob: Range in [%Attack, %Release]:
			knob.cap_texture = load(cream_path)
			knob.pointer_color = Color("#24303a")
	var wordmark_path := "res://assets/effects/noise_gate/wordmark.png"
	%Wordmark.visible = ResourceLoader.exists(wordmark_path)
	if %Wordmark.visible: %Wordmark.texture = load(wordmark_path)
	_translate()
	_fit_enclosure()


func configure(info: Dictionary, values: Dictionary, enabled: bool) -> void:
	for i in knobs.size():
		var key := KEYS[i]
		var knob := knobs[i]
		var param: Dictionary = info.params[i]
		knob.min_value = param.min
		knob.max_value = param.max
		knob.step = param.step
		knob.default_value = param.default
		parameter_hints[i] = param.hint
		knob.set_value_no_signal(float(values.get(key, param.default)))
		knob.queue_redraw()
	set_enabled_lamp(enabled)
	_translate()


func sync_values(values: Dictionary, enabled: bool) -> void:
	for i in knobs.size():
		var knob := knobs[i]
		var v := float(values[KEYS[i]])
		if not is_equal_approx(knob.value, v):
			knob.set_value_no_signal(v)
			knob.queue_redraw()
	set_enabled_lamp(enabled)
	_refresh_tooltips()


func set_interactive(active: bool) -> void:
	interactive = active
	if not is_node_ready(): return
	for control: Control in [%Threshold, %Attack, %Release, %Switch, %Remove]:
		control.mouse_filter = MOUSE_FILTER_STOP if active else MOUSE_FILTER_IGNORE
		control.focus_mode = FOCUS_ALL if active else FOCUS_NONE
	for caption in captions:
		caption.mouse_filter = MOUSE_FILTER_PASS if active else MOUSE_FILTER_IGNORE
	set_selected(_selected)


func set_selected(selected: bool) -> void:
	_selected = selected
	if is_node_ready(): %Remove.visible = interactive and selected


func set_enabled_lamp(enabled: bool) -> void:
	%Switch.set_pressed_no_signal(enabled)
	%Switch.queue_redraw()
	%Lamp.lit = enabled


func drag_preview() -> Control:
	var packed := load(scene_file_path) as PackedScene
	var preview: Control = packed.instantiate()
	preview.size = Vector2(84, 120)
	var values := {}
	for i in knobs.size(): values[KEYS[i]] = knobs[i].value
	var enabled: bool = %Switch.button_pressed
	preview.ready.connect(func(): preview.sync_values(values, enabled), CONNECT_ONE_SHOT)
	return preview


func _fit_enclosure() -> void:
	var factor := minf(size.x / ENCLOSURE_SIZE.x, size.y / ENCLOSURE_SIZE.y)
	%Assembly.scale = Vector2.ONE * factor
	%Assembly.position = Vector2((size.x - ENCLOSURE_SIZE.x * factor) * 0.5, 0.0)


func _notification(what: int) -> void:
	if is_node_ready() and what == NOTIFICATION_TRANSLATION_CHANGED: _translate()


func _translate() -> void:
	%Title.text = tr("噪声门")
	%ThresholdTitle.text = tr("门限")
	%AttackTitle.text = tr("开启时间")
	%ReleaseTitle.text = tr("释放时间")
	%Remove.tooltip_text = tr("删除")
	%Remove.accessibility_name = tr("删除")
	%Switch.tooltip_text = tr("开关效果器")
	%Switch.accessibility_name = tr("开关效果器")
	_refresh_tooltips()


func _refresh_tooltips() -> void:
	for i in knobs.size():
		var title := captions[i].text
		var explanation := tr(parameter_hints[i]) if not parameter_hints[i].is_empty() else ""
		captions[i].tooltip_text = explanation
		knobs[i].accessibility_name = title
		knobs[i].tooltip_text = "%s · %s %s" % [title, Locale.decimal(knobs[i].value), "dB" if i == 0 else "ms"]
		if not explanation.is_empty(): knobs[i].tooltip_text += "\n" + explanation
