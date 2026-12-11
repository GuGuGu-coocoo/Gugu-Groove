@tool
extends Control

const Locale = preload("res://scripts/ui_locale.gd")
## A reusable, layered physical assembly shared by the board, library and previews.

signal parameter_edited(key: String, value: float)
signal toggled(enabled: bool)
signal remove_requested

const Chain = preload("res://scripts/effects_chain.gd")
const WIDE_TYPES := ["compressor", "amp", "eq"]
@export var design_size := Vector2(200, 344)
const LIGHT_SHELLS := ["volume", "chorus", "eq"]
const KNOB_STYLES := {
	"volume": ["chrome"],
	"compressor": ["cream", "cream", "cream", "cream", "cream"],
	"overdrive": ["chicken", "skirted", "skirted"],
	"distortion": ["red", "red", "red"],
	"fuzz": ["white", "white", "white"],
	"delay": ["brass", "brass", "brass"],
	"reverb": ["skirted", "skirted", "skirted"],
	"chorus": ["chrome", "chrome", "chrome"],
	"amp": ["chicken", "cream", "cream", "cream", "cream", "chrome"],
	"eq": ["black", "chrome", "black", "chrome", "black", "chrome"],
	"denoise": ["chrome", "cream", "chrome"]
}
const SWITCH_STYLES := {"volume": "black", "compressor": "silver", "overdrive": "silver", "distortion": "rubber", "fuzz": "brass", "delay": "round", "reverb": "black", "chorus": "square", "amp": "silver", "eq": "black", "denoise": "black"}

@export_enum("volume", "compressor", "overdrive", "distortion", "fuzz", "delay", "reverb", "chorus", "amp", "eq", "chiptune", "denoise") var effect_type := "overdrive"
var interactive := false
var _selected := false
var _definition: Dictionary = {}
var _knobs: Array[Range] = []
var _captions: Array[Label] = []
var _layout: Control


func _ready() -> void:
	resized.connect(_fit_enclosure)
	for layout: Control in [%Single, %Triple, %Quad, %Six]:
		for child in layout.get_children():
			if child is Range:
				var index := int(str(child.name).trim_prefix("Knob"))
				child.value_changed.connect(func(value: float): _edit(index, value))
	%Switch.toggled.connect(func(on: bool): toggled.emit(on))
	%Remove.pressed.connect(func(): remove_requested.emit())
	var info: Dictionary = Chain.definition(effect_type)
	if info.is_empty(): info = Chain.definition("overdrive")
	configure(effect_type, info, {}, true)
	set_interactive(interactive)
	_fit_enclosure()


func configure(type: String, info: Dictionary, values: Dictionary, enabled: bool) -> void:
	effect_type = type
	_definition = info.duplicate(true)
	var visible_parameters: Array = []
	for parameter: Dictionary in _definition.params:
		if not bool(parameter.get("internal", false)): visible_parameters.append(parameter)
	_definition["params"] = visible_parameters
	_layout = %Single if visible_parameters.size() == 1 else (%Triple if visible_parameters.size() <= 3 else (%Quad if visible_parameters.size() == 4 else %Six))
	_knobs.clear()
	_captions.clear()
	for layout: Control in [%Single, %Triple, %Quad, %Six]: layout.visible = layout == _layout
	for i in 6:
		var knob := _layout.get_node_or_null("Knob%d" % i) as Range
		var caption := _layout.get_node_or_null("Caption%d" % i) as Label
		if knob == null: continue
		var used: bool = i < visible_parameters.size()
		knob.visible = used
		caption.visible = used
		if not used: continue
		var param: Dictionary = visible_parameters[i]
		knob.min_value = param.min
		knob.max_value = param.max
		knob.step = param.step
		knob.default_value = param.default
		knob.set_value_no_signal(float(values.get(param.name, param.default)))
		knob.queue_redraw()
		_knobs.append(knob)
		_captions.append(caption)
	_apply_skin()
	set_enabled_lamp(enabled)
	set_interactive(interactive)
	_translate()


func sync_values(values: Dictionary, enabled: bool) -> void:
	for i in _knobs.size():
		var param: Dictionary = _definition.params[i]
		var value := float(values.get(param.name, param.default))
		if not is_equal_approx(_knobs[i].value, value):
			_knobs[i].set_value_no_signal(value)
			_knobs[i].queue_redraw()
	set_enabled_lamp(enabled)
	_refresh_tooltips()


func set_interactive(active: bool) -> void:
	interactive = active
	if not is_node_ready(): return
	for control: Control in _knobs + [%Switch, %Remove]:
		control.mouse_filter = MOUSE_FILTER_STOP if active else MOUSE_FILTER_IGNORE
		control.focus_mode = FOCUS_ALL if active else FOCUS_NONE
	for caption in _captions: caption.mouse_filter = MOUSE_FILTER_PASS if active else MOUSE_FILTER_IGNORE
	set_selected(_selected)


func set_selected(selected: bool) -> void:
	_selected = selected
	if is_node_ready(): %Remove.visible = interactive and selected and effect_type not in Chain.FIXED_TYPES


func set_enabled_lamp(enabled: bool) -> void:
	%Switch.set_pressed_no_signal(enabled)
	%Switch.queue_redraw()
	%Lamp.lit = enabled


func drag_preview() -> Control:
	var preview: Control = (load(scene_file_path) as PackedScene).instantiate()
	preview.effect_type = effect_type
	preview.size = Vector2(110 if design_size.x > 200 else 84, 144)
	var values := {}
	for i in _knobs.size(): values[_definition.params[i].name] = _knobs[i].value
	var enabled: bool = %Switch.button_pressed
	var info := _definition.duplicate(true)
	var type := effect_type
	preview.ready.connect(func(): preview.configure(type, info, values, enabled), CONNECT_ONE_SHOT)
	return preview


func _apply_skin() -> void:
	var shell_name := "enclosure-wide" if design_size.x > 200 else "enclosure"
	var path := "res://assets/effects/%s/%s.png" % [effect_type, shell_name]
	if ResourceLoader.exists(path): %Enclosure.texture = load(path)
	var wordmark_path := "res://assets/effects/%s/wordmark.png" % effect_type
	%Wordmark.visible = ResourceLoader.exists(wordmark_path)
	if %Wordmark.visible: %Wordmark.texture = load(wordmark_path)
	var ink := Color("#292c30") if effect_type in LIGHT_SHELLS else Color("#fff0cf")
	%Title.add_theme_color_override("font_color", ink)
	%Remove.add_theme_color_override("font_color", ink)
	for caption in _captions: caption.add_theme_color_override("font_color", ink)
	for knob in _knobs: knob.scale_color = ink
	if effect_type == "chiptune": _apply_pixel_hardware()
	else: _apply_hardware()


func _apply_pixel_hardware() -> void:
	for i in _knobs.size():
		var path := "res://assets/effects/common/pixel_knob_%s.png" % ("blue" if i % 2 == 0 else "pink")
		if ResourceLoader.exists(path): _knobs[i].cap_texture = load(path)
	var switch_path := "res://assets/effects/common/pixel_switch_square.png"
	if ResourceLoader.exists(switch_path): %Switch.housing_texture = load(switch_path)
	%Switch.queue_redraw()


func _apply_hardware() -> void:
	var styles: Array = KNOB_STYLES.get(effect_type, ["black"])
	for i in _knobs.size():
		var knob := _knobs[i]
		var style: String = styles[mini(i, styles.size() - 1)]
		var cap_name := "knob" if style in ["black", "chicken"] else "knob_" + style
		var cap_path := "res://assets/effects/common/%s.png" % cap_name
		if ResourceLoader.exists(cap_path): knob.cap_texture = load(cap_path)
		knob.handle = load("res://assets/effects/common/pointer_handle.png") if style == "chicken" else null
		knob.pointer_color = Color("#24303a") if style in ["chrome", "cream", "white", "brass"] else Color("#ffe4a7")
		knob.queue_redraw()
	var switch_style: String = SWITCH_STYLES.get(effect_type, "silver")
	var switch_name := "footswitch" if switch_style == "silver" else "footswitch_" + switch_style
	var switch_path := "res://assets/effects/common/%s.png" % switch_name
	if ResourceLoader.exists(switch_path): %Switch.housing_texture = load(switch_path)
	%Switch.queue_redraw()


func _fit_enclosure() -> void:
	var factor := minf(size.x / design_size.x, size.y / design_size.y)
	%Assembly.scale = Vector2.ONE * factor
	%Assembly.position = Vector2((size.x - design_size.x * factor) * 0.5, 0.0)


func _edit(index: int, value: float) -> void:
	if index < _definition.get("params", []).size(): parameter_edited.emit(str(_definition.params[index].name), value)
	_refresh_tooltips()


func _notification(what: int) -> void:
	if is_node_ready() and what == NOTIFICATION_TRANSLATION_CHANGED: _translate()


func _translate() -> void:
	if _definition.is_empty(): return
	%Title.text = tr(str(_definition.title))
	for i in _captions.size(): _captions[i].text = tr(str(_definition.params[i].title))
	%Remove.tooltip_text = tr("删除")
	%Remove.accessibility_name = tr("删除")
	%Switch.tooltip_text = tr("开关效果器")
	%Switch.accessibility_name = tr("开关效果器")
	_refresh_tooltips()


func _refresh_tooltips() -> void:
	for i in _knobs.size():
		var param: Dictionary = _definition.params[i]
		var title := tr(str(param.title))
		var display := Locale.decimal(_knobs[i].value) + " " + str(param.get("unit", ""))
		if param.has("choices"): display = tr(str(param.choices[roundi(_knobs[i].value)]))
		var explanation := tr(str(param.get("hint", "")))
		_knobs[i].accessibility_name = title
		_knobs[i].tooltip_text = "%s · %s" % [title, display]
		if not explanation.is_empty(): _knobs[i].tooltip_text += "\n" + explanation
		_captions[i].tooltip_text = _knobs[i].tooltip_text
