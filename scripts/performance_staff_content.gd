@tool
extends Control
## The parent clips scrolling notation; the fixed musical legend stays outside.

func _draw() -> void:
	get_parent().get_parent().draw_scroll(self)
