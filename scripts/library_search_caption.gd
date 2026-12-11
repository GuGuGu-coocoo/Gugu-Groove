extends RefCounted
## Draw the matching part of a library title, inside the space left for its caption.

static func draw(canvas: Control, line: Dictionary, query: String, font: Font, ink: Color, accent: Color) -> void:
	var title: String = line.text
	var font_size: int = line.font_size
	var visible := _title_range(title, query, font, font_size, line.width)
	if visible.x == visible.y: return
	var prefix := "…" if visible.x > 0 else ""
	var suffix := "…" if visible.y < title.length() else ""
	var shaped := TextLine.new()
	shaped.add_string(prefix + title.substr(visible.x, visible.y - visible.x) + suffix, font, font_size)
	var origin: Vector2 = line.origin - Vector2(0, shaped.get_line_ascent())
	var server := TextServerManager.get_primary_interface()
	var match_at := title.findn(query)
	while match_at >= 0 and match_at < visible.y:
		var start := maxi(match_at, visible.x)
		var end := mini(match_at + query.length(), visible.y)
		if start < end:
			var offset := prefix.length() - visible.x
			for span: Vector2 in server.shaped_text_get_selection(shaped.get_rid(), start + offset, end + offset):
				var rect := Rect2(origin + Vector2(span.x, 0), Vector2(span.y - span.x, shaped.get_size().y))
				canvas.draw_rect(rect, Color(accent, 0.30))
				canvas.draw_line(Vector2(rect.position.x, rect.end.y), rect.end, ink.lerp(accent, 0.55), 2.0)
		match_at = title.findn(query, match_at + query.length())
	shaped.draw(canvas.get_canvas_item(), origin, ink)


# Show the first match even near the end of a clipped title. Keep the underlying
# Button text intact so accessibility and the unfiltered list retain the full name.
static func _title_range(title: String, query: String, font: Font, font_size: int, width: float) -> Vector2i:
	if font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width:
		return Vector2i(0, title.length())
	var ellipsis_width := font.get_string_size("…", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var available := width - ellipsis_width
	var count := _fitting_prefix(title, available, font, font_size)
	var first := title.findn(query)
	if first <= 0 or first + query.length() <= count:
		return Vector2i(0, count)
	var tail := title.substr(first)
	if font.get_string_size(tail, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= available:
		# Keep as much preceding context as the caption allows.
		var left := 1
		var right := first
		while left < right:
			var middle := (left + right) >> 1
			if font.get_string_size(title.substr(middle), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= available:
				right = middle
			else:
				left = middle + 1
		return Vector2i(left, title.length())
	return Vector2i(first, first + _fitting_prefix(tail, available - ellipsis_width, font, font_size))


static func _fitting_prefix(text: String, width: float, font: Font, font_size: int) -> int:
	var left := 0
	var right := text.length()
	while left < right:
		var middle := (left + right + 1) >> 1
		if font.get_string_size(text.left(middle), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width:
			left = middle
		else:
			right = middle - 1
	return left
