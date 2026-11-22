extends PanelContainer
const HardwareFace = preload("res://scenes/effect_hardware_face.tscn")
const GateFace = preload("res://scenes/noise_gate_face.tscn")
const PixelFace = preload("res://scenes/pixel_effect_face.tscn")
const WideFace = preload("res://scenes/effect_wide_hardware_face.tscn")
signal selected(id: String)
signal toggled(id: String, enabled: bool)
signal removed(id: String)
signal parameter_edited(id: String, key: String, value: float)
signal effect_dropped(data: Dictionary, target: String, after: bool)
var effect_id := ""
var definition: Dictionary = {}
var _selected := false
var _gate_face: Control
var _hovered := false


func _ready() -> void:
	resized.connect(queue_redraw)
	mouse_entered.connect(_set_hovered.bind(true))
	mouse_exited.connect(_set_hovered.bind(false))


func configure(node: Dictionary, info: Dictionary) -> void:
	effect_id = str(node.id)
	definition = info
	set_meta("effect_id", effect_id)
	_show_face(node)


func _show_face(node: Dictionary) -> void:
	size_flags_vertical = SIZE_FILL
	custom_minimum_size = Vector2(225 if node.type == "compressor" else 170, 152)
	if _gate_face != null:
		remove_child(_gate_face)
		_gate_face.queue_free()
	var face_scene: PackedScene = HardwareFace
	match str(node.type):
		"gate": face_scene = GateFace
		"chiptune": face_scene = PixelFace
		"compressor": face_scene = WideFace
	_gate_face = face_scene.instantiate()
	_gate_face.name = "GateFace" if node.type == "gate" else "HardwareFace"
	if node.type != "gate": _gate_face.effect_type = node.type
	add_child(_gate_face)
	_gate_face.owner = self
	_gate_face.unique_name_in_owner = true
	_gate_face.set_interactive(true)
	if node.type == "gate": _gate_face.configure(definition, node.params, node.enabled)
	else: _gate_face.sync_values(node.params, node.enabled)
	_gate_face.resized.connect(queue_redraw)
	_gate_face.parameter_edited.connect(func(key: String, v: float):
		selected.emit(effect_id)
		parameter_edited.emit(effect_id, key, v))
	_gate_face.toggled.connect(func(on: bool):
		selected.emit(effect_id)
		toggled.emit(effect_id, on))
	_gate_face.remove_requested.connect(func(): removed.emit(effect_id))


func sync_node(node: Dictionary) -> void:
	if _gate_face != null: _gate_face.sync_values(node.params, node.enabled)


func set_selected(value: bool) -> void:
	if _selected == value: return
	_selected = value
	if _gate_face != null: _gate_face.set_selected(value)
	queue_redraw()


func _draw() -> void:
	if not _selected and not _hovered: return
	var bounds := Rect2(Vector2.ZERO, size)
	var radius := 0.0
	if _gate_face != null:
		var face := _gate_face.get_node("%Assembly") as Control
		# The transparent padding of the isolated metal shell is two design pixels.
		bounds = Rect2(_gate_face.position + face.position, face.size * face.scale).grow(-2.0 * face.scale.x)
		radius = bounds.size.x * 0.085
	var halo := material as ShaderMaterial
	halo.set_shader_parameter("shell_size", bounds.size)
	halo.set_shader_parameter("corner_radius", radius)
	var accent := get_theme_color("selection_glow", "EffectsPedal")
	if _hovered:
		if _selected: accent = accent.lightened(0.2)
		else: accent.a *= 0.48
	draw_rect(bounds.grow(8.0), accent)


func _set_hovered(value: bool) -> void:
	_hovered = value
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT: selected.emit(effect_id)


func _get_drag_data(_position: Vector2) -> Variant:
	selected.emit(effect_id)
	if _gate_face != null:
		set_drag_preview(_gate_face.drag_preview())
	else:
		var preview := Label.new()
		preview.text = tr(str(definition.title))
		set_drag_preview(preview)
	return {"gugu_effect_id": effect_id}


func _can_drop_data(_position: Vector2, data: Variant) -> bool:
	return data is Dictionary and (data.has("gugu_effect_type") or data.has("gugu_effect_id"))


func _drop_data(drop_position: Vector2, data: Variant) -> void:
	effect_dropped.emit(data, effect_id, drop_position.x > size.x * 0.5)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED: queue_redraw()
