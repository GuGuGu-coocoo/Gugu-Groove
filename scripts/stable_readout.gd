@tool
extends Label
## Reserves a text slot using theme metrics, independently of the current value.

@export_range(1, 8) var reserved_lines := 1:
	set(value):
		reserved_lines = value
		if is_node_ready(): _update_slot()

@export var full_text_tooltip := true


func _ready() -> void:
	_update_slot()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready(): _update_slot()


func _update_slot() -> void:
	clip_text = true
	max_lines_visible = reserved_lines
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if reserved_lines > 1 else TextServer.AUTOWRAP_OFF
	var font := get_theme_font("font")
	var line_height := font.get_height(get_theme_font_size("font_size"))
	var spacing := get_theme_constant("line_spacing")
	custom_minimum_size.y = ceilf(line_height * reserved_lines + spacing * (reserved_lines - 1))


func _get_tooltip(_at_position: Vector2) -> String:
	if not tooltip_text.is_empty(): return tooltip_text
	if full_text_tooltip: return text
	return ""
