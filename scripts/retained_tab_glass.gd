extends Node2D
## Immutable geometry for ordinary upcoming TAB bricks, shared by a scrolling layer.
const BATCH_SIZE := 32
const CORNERS := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
const TRIANGLES := [0, 1, 2, 0, 2, 3]

var _glass := ShaderMaterial.new()


func _ready() -> void:
	_glass.shader = preload("res://shaders/note_glass.gdshader")
	_glass.set_shader_parameter("retained_bricks", true)


func replace(rectangles: Array[Rect2], colors: PackedColorArray) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	for first in range(0, rectangles.size(), BATCH_SIZE):
		_add_batch(rectangles, colors, first, mini(first + BATCH_SIZE, rectangles.size()))


func scroll(offset: float, minimum_x: float, maximum_x: float) -> void:
	position.x = offset
	_glass.set_shader_parameter("retained_window", Vector2(minimum_x, maximum_x))


func _add_batch(rectangles: Array[Rect2], colors: PackedColorArray, first: int, last: int) -> void:
	var vertices := PackedVector2Array()
	var uv := PackedVector2Array()
	var tints := PackedColorArray()
	var dimensions := PackedFloat32Array()
	var triangles := PackedInt32Array()
	var batch_x := rectangles[first].position.x
	for index in range(first, last):
		var rect := rectangles[index]
		rect.position.x -= batch_x
		var vertex_index := vertices.size()
		for corner: Vector2 in CORNERS:
			vertices.append(rect.position + rect.size * corner)
			uv.append(corner)
			tints.append(colors[index])
			dimensions.append(rect.size.x)
			dimensions.append(rect.size.y)
			dimensions.append(rect.position.x)
		for triangle: int in TRIANGLES:
			triangles.append(vertex_index + triangle)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_COLOR] = tints
	arrays[Mesh.ARRAY_CUSTOM0] = dimensions
	arrays[Mesh.ARRAY_INDEX] = triangles
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var batch := MeshInstance2D.new()
	batch.position.x = batch_x
	batch.mesh = mesh
	batch.material = _glass
	add_child(batch)
