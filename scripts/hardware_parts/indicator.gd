@tool
extends TextureRect
## The metal rim and transparency come from the PNG. Only the lens emits light.

@export var lit := false:
	set(value):
		lit = value
		_update_lens()
@export var glow_color := Color("#ffb237"):
	set(color):
		glow_color = color
		_update_lens()


func _ready() -> void:
	_update_lens()


func _update_lens() -> void:
	if material is ShaderMaterial:
		material.set_shader_parameter("lit", lit)
		material.set_shader_parameter("glow_color", glow_color)
