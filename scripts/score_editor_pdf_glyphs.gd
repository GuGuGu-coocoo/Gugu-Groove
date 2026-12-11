extends RefCounted
## Outlines the glyphs Godot actually shaped, including font fallbacks and ligatures.
## Callers provide a PDF transform for Godot's top-left coordinate system.

var supported := true
var _paths_by_face := {}
var _server := TextServerManager.get_primary_interface()


func text(font: Font, pos: Vector2, value: String, align: HorizontalAlignment, width: float, font_size: int) -> String:
	if value.is_empty(): return ""
	var line := TextLine.new()
	if font == null or not line.add_string(value, font, font_size):
		supported = false
		return ""
	line.alignment = align
	line.width = width
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_CHAR
	var length := line.get_line_width()
	var rtl := line.get_inferred_direction() == TextServer.DIRECTION_RTL
	var pen := 0.0
	if width > 0.0:
		if align == HORIZONTAL_ALIGNMENT_RIGHT: pen = width - length
		elif align == HORIZONTAL_ALIGNMENT_CENTER:
			if length <= width: pen = floorf((width - length) * 0.5)
			elif rtl: pen = width - length
	var commands := PackedStringArray()
	var glyphs := _server.shaped_text_get_glyphs(line.get_rid())
	var trim := _server.shaped_text_get_trim_pos(line.get_rid())
	for index in glyphs.size():
		if trim >= 0:
			if rtl and index < trim: continue
			if not rtl and index >= trim: break
		var glyph: Dictionary = glyphs[index]
		for repeat_index in int(glyph.repeat):
			var end := pen + float(glyph.advance)
			# CanvasItem.draw_string clips whole glyph advances, including for RTL.
			if width > 0.0 and end > width: return "".join(commands)
			if pen >= 0.0:
				var path := _glyph_path(glyph)
				if not path.is_empty():
					var baseline := pos + Vector2(pen, 0.0) + Vector2(glyph.offset)
					commands.append("q 1 0 0 1 %s cm\n%sf\nQ\n" % [_point(baseline), path])
			pen = end
	return "".join(commands)


func _glyph_path(glyph: Dictionary) -> String:
	var face: RID = glyph.font_rid
	var flags := int(glyph.flags)
	if not face.is_valid() or int(glyph.index) == 0:
		if (flags & (TextServer.GRAPHEME_IS_VIRTUAL | TextServer.GRAPHEME_IS_SPACE | TextServer.GRAPHEME_IS_BREAK_HARD)) == 0:
			supported = false
		return ""
	var key := Vector2i(glyph.font_size, glyph.index)
	var cached: Dictionary = _paths_by_face.get(face, {})
	if not cached.has(key):
		var outline := _server.font_get_glyph_contours(face, key.x, key.y)
		var points: PackedVector3Array = outline.get("points", PackedVector3Array())
		var path := PackedStringArray()
		var first := 0
		for last: int in outline.get("contours", PackedInt32Array()):
			if last < first or last >= points.size() or not _contour(path, points.slice(first, last + 1)):
				supported = false
				return ""
			first = last + 1
		cached[key] = "".join(path)
		_paths_by_face[face] = cached
	var result: String = cached[key]
	if result.is_empty() and (flags & (TextServer.GRAPHEME_IS_SPACE | TextServer.GRAPHEME_IS_VIRTUAL | TextServer.GRAPHEME_IS_BREAK_HARD | TextServer.GRAPHEME_IS_SOFT_HYPHEN)) == 0:
		supported = false
	return result


static func _contour(path: PackedStringArray, points: PackedVector3Array) -> bool:
	if points.is_empty(): return false
	# Start on the outline. Some TrueType contours have only off-curve
	# quadratic controls; the midpoint across the seam is then on the curve.
	var on := -1
	for i in points.size():
		if int(points[i].z) == TextServer.CONTOUR_CURVE_TAG_ON:
			on = i
			break
	var ring := PackedVector3Array()
	var start: Vector3
	if on >= 0:
		start = points[on]
		ring = points.slice(on + 1) + points.slice(0, on)
	else:
		if int(points[0].z) != TextServer.CONTOUR_CURVE_TAG_OFF_CONIC or int(points[-1].z) != TextServer.CONTOUR_CURVE_TAG_OFF_CONIC: return false
		start = (points[0] + points[-1]) * 0.5
		start.z = TextServer.CONTOUR_CURVE_TAG_ON
		ring = points.duplicate()
	ring.append(start)
	var current := _xy(start)
	path.append(_point(current) + " m\n")
	var index := 0
	while index < ring.size() - 1:
		var control := _xy(ring[index])
		var tag := int(ring[index].z)
		var next := ring[index + 1]
		if tag == TextServer.CONTOUR_CURVE_TAG_ON:
			current = control
			path.append(_point(current) + " l\n")
			index += 1
		elif tag == TextServer.CONTOUR_CURVE_TAG_OFF_CONIC:
			var end := _xy(next)
			if int(next.z) == TextServer.CONTOUR_CURVE_TAG_OFF_CONIC:
				end = (control + end) * 0.5
				index += 1
			elif int(next.z) == TextServer.CONTOUR_CURVE_TAG_ON:
				index += 2
			else: return false
			# PDF only has cubic Béziers. Degree elevation preserves the curve.
			path.append(_cubic(current.lerp(control, 2.0 / 3.0), end.lerp(control, 2.0 / 3.0), end))
			current = end
		elif tag == TextServer.CONTOUR_CURVE_TAG_OFF_CUBIC:
			if index + 2 >= ring.size() or int(next.z) != TextServer.CONTOUR_CURVE_TAG_OFF_CUBIC or int(ring[index + 2].z) != TextServer.CONTOUR_CURVE_TAG_ON: return false
			current = _xy(ring[index + 2])
			path.append(_cubic(control, _xy(next), current))
			index += 3
		else: return false
	path.append("h\n")
	return true


static func _xy(vertex: Vector3) -> Vector2:
	return Vector2(vertex.x, vertex.y)


static func _point(value: Vector2) -> String:
	return String.num(value.x, 4) + " " + String.num(value.y, 4)


static func _cubic(first: Vector2, second: Vector2, end: Vector2) -> String:
	return "%s %s %s c\n" % [_point(first), _point(second), _point(end)]
