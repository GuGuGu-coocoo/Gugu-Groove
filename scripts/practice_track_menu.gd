extends RefCounted
## Preparation, pause and results use the same native, scrollable track menu.
const VISIBLE_ROWS := 7


static func fit_popup(picker: OptionButton) -> void:
	var popup := picker.get_popup()
	var font := popup.get_theme_font("font")
	var row := font.get_height(popup.get_theme_font_size("font_size")) + popup.get_theme_constant("v_separation")
	var height := VISIBLE_ROWS * row + popup.get_theme_stylebox("panel").get_minimum_size().y
	var bounds := picker.get_viewport_rect().size
	# A scaled card may be narrower than the popup's unscaled font. Leave
	# enough room for a short part name and a three-digit percentage.
	var width := maxf(picker.get_global_rect().size.x, 12.0 * popup.get_theme_font_size("font_size"))
	popup.max_size = Vector2i(ceili(width), floori(minf(height, bounds.y * 0.4)))


static func set_choice(popup: PopupMenu, index: int, caption: String, record: String) -> void:
	# Reserve the radio mark, scroll gutter and record before shortening the name.
	var font := popup.get_theme_font("font")
	var size := popup.get_theme_font_size("font_size")
	var padding := popup.get_theme_stylebox("panel").get_minimum_size().x + 2 * size
	var width := popup.max_size.x - padding - font.get_string_size(record, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var line := TextLine.new()
	line.add_string(caption, font, size)
	var clipped := line.get_size().x > width
	popup.set_item_tooltip(index, caption + record if clipped else "")
	if clipped:
		var ellipsis := font.get_string_size("…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var count := line.hit_test(maxf(0, width - ellipsis))
		caption = caption.left(maxi(1, count)).strip_edges() + "…"
	popup.set_item_text(index, caption + record)
