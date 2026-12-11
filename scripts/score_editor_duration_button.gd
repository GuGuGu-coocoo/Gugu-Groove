extends Button
## Draw a SMuFL note without imposing the notation font's tall staff metrics.

const NOTATION_FONT := preload("res://assets/notation/Bravura.otf")
const SYMBOL_SIZE := 31

var symbol := ""
var has_stem := true


func _draw() -> void:
	var color_key := "font_color"
	match get_draw_mode():
		DRAW_PRESSED, DRAW_HOVER_PRESSED: color_key = "font_pressed_color"
		DRAW_HOVER: color_key = "font_hover_color"
		DRAW_DISABLED: color_key = "font_disabled_color"
	var width := NOTATION_FONT.get_string_size(symbol, HORIZONTAL_ALIGNMENT_LEFT, -1, SYMBOL_SIZE).x
	var baseline := (size.y * 0.5) + (9.0 if has_stem else 0.0)
	NOTATION_FONT.draw_string(get_canvas_item(), Vector2((size.x - width) * 0.5, baseline),
		symbol, HORIZONTAL_ALIGNMENT_LEFT, -1, SYMBOL_SIZE, get_theme_color(color_key))
