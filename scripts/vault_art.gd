@tool
extends RefCounted

## A Debug checkout can have the SVG and its .import file before the editor
## has built this machine's texture cache. Keep scene scripts loadable then.
static func texture(name: String) -> Texture2D:
	var path := "res://assets/vault/" + name + ".svg"
	var remap := ConfigFile.new()
	if FileAccess.file_exists(path) and (remap.load(path + ".import") != OK or
			not FileAccess.file_exists(remap.get_value("remap", "path", ""))):
		var image := Image.new()
		if image.load_svg_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
			return ImageTexture.create_from_image(image)
	return load(path) as Texture2D
