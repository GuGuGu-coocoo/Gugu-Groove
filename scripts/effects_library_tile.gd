extends PanelContainer
const GateFace = preload("res://scenes/noise_gate_face.tscn")
const PixelFace = preload("res://scenes/pixel_effect_face.tscn")
const WideFace = preload("res://scenes/effect_wide_hardware_face.tscn")
const Chain = preload("res://scripts/effects_chain.gd")
const UISelection = preload("res://scripts/ui_selection.gd")
signal chosen(type: String)
var effect_type := "overdrive"
var effect_title := "过载"
var _gate_face: Control


func configure(type: String, title: String) -> void:
	effect_type = type
	effect_title = title
	_gate_face = $GateSlot.get_node_or_null("HardwareFace")
	if type in ["gate", "chiptune", "compressor"]:
		if _gate_face != null:
			$GateSlot.remove_child(_gate_face)
			_gate_face.queue_free()
		_gate_face = (GateFace if type == "gate" else (PixelFace if type == "chiptune" else WideFace)).instantiate()
		_gate_face.name = "GateFace" if type == "gate" else "HardwareFace"
		$GateSlot.add_child(_gate_face)
		_gate_face.owner = self
		_gate_face.unique_name_in_owner = true
	if _gate_face != null:
		_gate_face.set_interactive(false)
		var info: Dictionary = Chain.catalog()[type]
		if type == "gate": _gate_face.configure(info, {}, true)
		else: _gate_face.configure(type, info, {}, true)

	_translate()


func _ready() -> void:
	focus_mode = FOCUS_ALL
	UISelection.bind_pointer(self)
	$Title.minimum_size_changed.connect(_layout_gate.call_deferred)
	_translate()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		grab_focus()
		if event.double_click: chosen.emit(effect_type)
	elif event.is_action_pressed("ui_accept"):
		chosen.emit(effect_type)
		accept_event()


func _get_drag_data(_position: Vector2) -> Variant:
	if _gate_face != null:
		set_drag_preview(_gate_face.drag_preview())
	else:
		var preview := Label.new()
		preview.text = tr(effect_title)
		set_drag_preview(preview)
	return {"gugu_effect_type": effect_type}


func _draw() -> void:
	if _gate_face != null and UISelection.is_selected(self):
		var accent := get_theme_color("selection_glow", "EffectsPedal")
		draw_rect(Rect2(Vector2.ONE * 2.0, size - Vector2.ONE * 4.0), accent, false, 1.5, true)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_RESIZED, NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT]: queue_redraw()
	if is_node_ready() and what in [NOTIFICATION_TRANSLATION_CHANGED, NOTIFICATION_THEME_CHANGED]: _translate()


func _translate() -> void:
	$Title.text = tr(effect_title)
	tooltip_text = tr("拖入踏板板，或双击添加")
	accessibility_name = $Title.text
	var font_size := maxi(16, roundi(get_theme_font_size("font_size", "ChordLabel") * 0.9))
	if $Title.get_theme_font_size("font_size") != font_size: $Title.add_theme_font_size_override("font_size", font_size)
	if _gate_face != null:
		_layout_gate()
	queue_redraw()


func _layout_gate() -> void:
	var margin := ceili($Title.get_combined_minimum_size().y) + 1
	if $GateSlot.get_theme_constant("margin_top") != margin:
		$GateSlot.add_theme_constant_override("margin_top", margin)
