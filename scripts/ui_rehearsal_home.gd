extends RefCounted
## Home geometry in the approved 1672 × 941 frame. Actual buttons, captions
## and guitar shortcuts remain in the Home scene and use these same bounds.

const FRAME := Vector2(1672, 941)
const LaminatedPlates = preload("res://scripts/ui_laminated_plates.gd")
const MaterialSurface = preload("res://scripts/ui_rehearsal_style.gd").Surface
const STYLES := ["pedalboard", "clipboard", "laminated", "wayfinding"]
const SURFACE := &"RehearsalHome"
const PEDAL_SHOULDER := 16.0
const SLOTS := {
	"pedalboard": [Rect2(111, 257, 377, 75), Rect2(111, 353, 377, 71), Rect2(111, 442, 377, 72),
		Rect2(111, 532, 377, 71), Rect2(111, 622, 377, 71), Rect2(111, 711, 377, 73)],
	"clipboard": [Rect2(292, 317, 429, 72), Rect2(292, 390, 429, 80), Rect2(292, 470, 429, 78),
		Rect2(292, 548, 429, 79), Rect2(292, 627, 429, 80), Rect2(292, 707, 429, 79)],
	"laminated": [Rect2(196, 261, 511, 74), Rect2(198, 357, 510, 74), Rect2(199, 453, 509, 75),
		Rect2(201, 549, 508, 75), Rect2(203, 646, 506, 74), Rect2(205, 742, 505, 75)],
	"wayfinding": [Rect2(271, 274, 464, 70), Rect2(271, 363, 464, 70), Rect2(271, 448, 464, 70),
		Rect2(271, 533, 464, 70), Rect2(271, 618, 464, 70), Rect2(271, 704, 464, 70)],
}
const LABEL_X := {"pedalboard": 208.0, "clipboard": 396.0, "laminated": 306.0, "wayfinding": 388.0}
const LABEL_SIZE := {"pedalboard": 32.0, "clipboard": 37.0, "laminated": 38.0, "wayfinding": 40.0}
const LABEL_WEIGHT := {"pedalboard": 0.71, "clipboard": 0.85, "laminated": 0.66, "wayfinding": 0.66}
const BADGE_X := {"pedalboard": 157.0, "clipboard": 342.0, "laminated": 251.0, "wayfinding": 310.0}
const BADGE_SIZE := {"pedalboard": 37.0, "clipboard": 47.0, "laminated": 47.0, "wayfinding": 46.0}
const TITLE_BOUNDS := {
	"pedalboard": Rect2(114, 149, 354, 68),
	"clipboard": Rect2(326, 201, 366, 75),
	"laminated": Rect2(221, 126, 480, 92),
	"wayfinding": Rect2(270, 134, 435, 84),
}

var _textures: Dictionary = {}
var pressed_slot := -1
var plate_motion := Transform2D.IDENTITY
var _frame := Transform2D.IDENTITY


static func reference_scale(viewport: Vector2) -> float:
	return minf(viewport.x / FRAME.x, viewport.y / FRAME.y)


static func reference_origin(viewport: Vector2) -> Vector2:
	return (viewport - FRAME * reference_scale(viewport)) * 0.5


static func badge_center_x(style: String, index: int) -> float:
	return float(BADGE_X[style]) + (1.8 * index if style == "laminated" else 0.0)


func title_texture(style: String) -> Texture2D:
	return _texture("wordmark_" + style)


func _texture(asset: String) -> Texture2D:
	if not _textures.has(asset):
		var path := "res://assets/ui/rehearsal/%s.svg" % asset
		_textures[asset] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _textures[asset]


func paint(canvas: Control, style: String, selection: PackedFloat32Array, disabled: Array[bool], artwork_title: bool) -> void:
	var viewport := canvas.get_viewport_rect().size
	_frame = Transform2D(0.0, Vector2.ONE * reference_scale(viewport), 0.0, reference_origin(viewport) - canvas.global_position)
	canvas.draw_set_transform_matrix(_frame)
	var panel := canvas.get_theme_color("panel_surface", SURFACE)
	var active := canvas.get_theme_color("selected_surface", SURFACE)
	var accent := canvas.get_theme_color("accent", SURFACE)
	var line := canvas.get_theme_color("line", SURFACE)
	match style:
		"pedalboard": _paint_pedalboard(canvas, panel, active, line, selection, disabled)
		"clipboard": _paint_clipboard(canvas, panel, active, accent, selection)
		"laminated": _paint_laminated(canvas, panel, active, accent, line, selection, disabled)
		"wayfinding": _paint_wayfinding(canvas, panel, active, accent, selection, disabled)
	if artwork_title:
		canvas.draw_set_transform_matrix(_frame)
		var title := title_texture(style)
		if title != null: canvas.draw_texture_rect(title, TITLE_BOUNDS[style], false)
	canvas.draw_set_transform(Vector2.ZERO)


func _paint_slot(canvas: Control, index: int) -> void:
	if pressed_slot >= 0:
		canvas.draw_set_transform_matrix(_frame * plate_motion if index == pressed_slot else _frame)


static func _fill(canvas: Control, points: PackedVector2Array, first: Color, last: Color) -> void:
	var low := points[0].y
	var high := low
	for point: Vector2 in points:
		low = minf(low, point.y)
		high = maxf(high, point.y)
	var colors := PackedColorArray()
	for point: Vector2 in points:
		colors.append(first.lerp(last, inverse_lerp(low, high, point.y) if high > low else 0.0))
	canvas.draw_polygon(points, colors)


static func _shaded_rect(canvas: Control, rect: Rect2, top_left: Color, top_right: Color, bottom_right: Color, bottom_left: Color) -> void:
	canvas.draw_polygon(PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end,
		Vector2(rect.position.x, rect.end.y)]), PackedColorArray([top_left, top_right, bottom_right, bottom_left]))


static func _shadow(canvas: Control, points: PackedVector2Array, offset: Vector2, alpha := 0.16) -> void:
	# A contact core under a longer, softer penumbra retains the layered edge
	# without duplicating the reference silhouette as a hard drop shadow.
	for spread in [1.9, 1.45, 1.0, 0.64]:
		var shifted := PackedVector2Array()
		for point: Vector2 in points: shifted.append(point + offset * spread)
		canvas.draw_colored_polygon(shifted, Color(0.08, 0.07, 0.055, alpha * 0.26))


static func _pedal_shape(rect: Rect2, blend: float) -> PackedVector2Array:
	var rise := lerpf(3.6, PEDAL_SHOULDER, blend)
	var right := rect.size.x
	var bottom := rect.size.y
	var crest := right - lerpf(59.0, 65.0, blend)
	var shoulder := crest - lerpf(15.0, 29.0, blend)
	var points := PackedVector2Array([
		Vector2(0, 10), Vector2(1.1, 6.5), Vector2(3.8, 3.1), Vector2(7.2, 1), Vector2(11, 0),
		Vector2(shoulder - 4, 0), Vector2(shoulder, -0.7), Vector2(shoulder + 5, -rise * 0.23),
		Vector2(crest - 6, -rise * 0.84), Vector2(crest, -rise),
		Vector2(right - 11, -rise), Vector2(right - 6.5, -rise + 0.9),
		Vector2(right - 2.8, -rise + 3.6), Vector2(right - 0.6, -rise + 7.1), Vector2(right, -rise + 10),
		Vector2(right, bottom - 10), Vector2(right - 0.9, bottom - 6), Vector2(right - 3.8, bottom - 2.7),
		Vector2(right - 8, bottom - 0.6), Vector2(right - 12, bottom),
		Vector2(12, bottom), Vector2(7.6, bottom - 0.7), Vector2(3.6, bottom - 3), Vector2(1, bottom - 6.1), Vector2(0, bottom - 10),
	])
	for index in range(points.size()): points[index] += rect.position
	return points


func _paint_pedalboard(canvas: Control, panel: Color, active: Color, line: Color, selection: PackedFloat32Array, disabled: Array[bool]) -> void:
	const RIMS := preload("res://assets/ui/rehearsal/pedal_rolled_rims.png")
	var rail := StyleBoxFlat.new()
	rail.bg_color = Color("252524")
	rail.border_color = Color("494641")
	rail.set_border_width_all(1)
	rail.set_corner_radius_all(3)
	for x in [149.0, 427.0]:
		var end_cap := Rect2(x, 246, 16, 546)
		canvas.draw_style_box(rail, end_cap)
		canvas.draw_line(end_cap.position + Vector2(2, 3), Vector2(x + 2, 789), Color("646059"), 1, true)
	for index in range(6):
		_paint_slot(canvas, index)
		var row: Rect2 = SLOTS.pedalboard[index]
		var blend := smoothstep(0.0, 1.0, selection[index])
		var opacity := 0.56 if disabled[index] else 1.0
		var plate := _pedal_shape(row, blend)
		var metal := line.lerp(Color("e3e6df"), blend * 0.52)
		var idle_rim := 1.0 - smoothstep(0.0, 0.12, blend)
		var active_rim := smoothstep(0.88, 1.0, blend)
		var moving_edge := opacity * (1.0 - idle_rim - active_rim)
		_shadow(canvas, plate, Vector2(1.2, 6.0), 0.36 * opacity)
		if moving_edge > 0.0:
			_fill(canvas, plate, Color(metal.lightened(0.30), moving_edge), Color(metal.darkened(0.34), moving_edge))
		var face := _pedal_shape(row.grow(-3.5), blend)
		var enamel := panel.lerp(active, blend)
		_fill(canvas, face, Color(enamel.lightened(0.025), opacity), Color(enamel.darkened(0.028), opacity))
		MaterialSurface.draw_material_grain(canvas.get_canvas_item(), face, row.position + Vector2(index * 17, 0), opacity, "pedalboard")
		if moving_edge > 0.0:
			canvas.draw_polyline(plate.slice(1, 14), Color(metal.lightened(0.68), 0.84 * moving_edge), 1.65, true)
			canvas.draw_polyline(plate.slice(17, 24), Color(metal.lightened(0.67), 0.91 * moving_edge), 1.6, true)
			canvas.draw_line(Vector2(row.position.x + 10, row.end.y - 3.3), Vector2(row.end.x - 11, row.end.y - 3.3),
				Color("fffaee", 0.84 * moving_edge), 1.4, true)
		# The two reference edges differ in shoulder height. The middle of the
		# short travel uses the continuously shaped bevel drawn above.
		if idle_rim + active_rim > 0.0:
			var source := Rect2(0, 98 if active_rim > 0 else 0, 382, 98)
			var edge_rect := Rect2(row.position - Vector2(2, 20), row.size + Vector2(5, 23))
			var rim_tint := Color.WHITE if line.is_equal_approx(Color("f1e7d7")) else Color.WHITE.lerp(line, 0.45)
			canvas.draw_texture_rect_region(RIMS, edge_rect, source, Color(rim_tint, opacity * (idle_rim + active_rim)))
		var lamp := blend * (1.0 - active_rim) * opacity
		if lamp > 0.0:
			var led := Rect2(row.end.x - 50, row.position.y + 8.0 - 12.0 * blend, 35, 13)
			canvas.draw_texture_rect_region(RIMS, led, Rect2(329, 114, 35, 13), Color(Color.WHITE, lamp))


func _paint_clipboard(canvas: Control, panel: Color, active: Color, accent: Color, selection: PackedFloat32Array) -> void:
	const CLIP := preload("res://assets/ui/rehearsal/clipboard_clip_detail.png")
	const TAB := preload("res://assets/ui/rehearsal/clipboard_tab_detail.png")
	const INK_WASH := preload("res://assets/ui/rehearsal/clipboard_ink_wash.png")
	var sheet := PackedVector2Array([Vector2(278, 153), Vector2(704, 155), Vector2(706, 766),
		Vector2(652, 824), Vector2(278, 825)])
	_shadow(canvas, sheet, Vector2(2.6, 4.2), 0.25)
	_fill(canvas, sheet, panel.lightened(0.16), panel.darkened(0.022))
	MaterialSurface.draw_material_grain(canvas.get_canvas_item(), sheet, sheet[0], 1.0, "clipboard")
	_shaded_rect(canvas, Rect2(278, 155, 136, 668), Color(0.27, 0.19, 0.15, 0.064), Color.TRANSPARENT,
		Color.TRANSPARENT, Color(0.27, 0.19, 0.15, 0.044))
	canvas.draw_line(Vector2(279, 154), Vector2(702, 156), Color(1, 0.99, 0.96, 0.80), 1.1, true)
	canvas.draw_line(Vector2(651, 823), Vector2(705, 766), Color(0.99, 0.97, 0.91, 0.58), 1.0, true)
	var thin := Color(0.23, 0.21, 0.19, 0.31)
	canvas.draw_line(Vector2(309, 295), Vector2(673, 295), thin, 1.2, true)
	var clip_rect := Rect2(422, 99, 147, 74)
	var jaw := Rect2(0, 56, 147, 18)
	for spread in [2.7, 1.0]:
		var shadow := Rect2(clip_rect.position + jaw.position + Vector2(0.9, 3.0), jaw.size).grow(spread)
		canvas.draw_texture_rect_region(CLIP, shadow, jaw, Color(0.15, 0.11, 0.07, 0.11))
	canvas.draw_texture_rect(CLIP, clip_rect, false)
	for index in range(6):
		var row: Rect2 = SLOTS.clipboard[index]
		var blend := smoothstep(0.0, 1.0, selection[index])
		if index < 5:
			if pressed_slot >= 0: canvas.draw_set_transform_matrix(_frame)
			canvas.draw_line(Vector2(309, row.end.y), Vector2(673, row.end.y), Color(thin, thin.a * (1.0 - blend)), 1.0, true)
		if blend <= 0.0: continue
		_paint_slot(canvas, index)
		var mark := Rect2(282, row.position.y + 0.6, 420, row.size.y - 1.4)
		canvas.draw_texture_rect(INK_WASH, mark, false, Color(active.darkened(0.056), blend))
		var tab_rect := Rect2(669, row.get_center().y - 31, 54, 65)
		for spread in [2.0, 0.7]:
			var shadow := Rect2(tab_rect.position + Vector2(-0.9, 2.8), tab_rect.size).grow(spread)
			canvas.draw_texture_rect(TAB, shadow, false, Color(0.10, 0.15, 0.075, 0.17 * blend))
		var shade := Color.WHITE.lerp(accent, 0.38) if not accent.is_equal_approx(Color("3d5a39")) else Color.WHITE
		canvas.draw_texture_rect(TAB, tab_rect, false, Color(shade, blend))


func _paint_laminated(canvas: Control, panel: Color, active: Color, accent: Color, line: Color, selection: PackedFloat32Array, disabled: Array[bool]) -> void:
	var plates := canvas.get_node("LaminatedPlates") as LaminatedPlates
	var viewport := canvas.get_viewport_rect().size
	plates.position = reference_origin(viewport) - canvas.global_position
	plates.scale = Vector2.ONE * reference_scale(viewport)
	var rows: Array = SLOTS.laminated
	if pressed_slot >= 0:
		rows = rows.duplicate()
		rows[pressed_slot] = plate_motion * rows[pressed_slot]
	plates.set_plates(rows, selection, disabled, panel, active, accent, line)


func _paint_wayfinding(canvas: Control, panel: Color, active: Color, accent: Color, selection: PackedFloat32Array, disabled: Array[bool]) -> void:
	const SHADOW := preload("res://assets/ui/rehearsal/wayfinding_shadow.png")
	for index in range(6):
		_paint_slot(canvas, index)
		var row: Rect2 = SLOTS.wayfinding[index]
		var blend := smoothstep(0.0, 1.0, selection[index])
		var opacity := 0.52 if disabled[index] else 1.0
		var start := row.position + Vector2(79, 0)
		var tip := lerpf(664.0, 735.0, blend)
		var vertices := PackedVector2Array([start, Vector2(tip, start.y),
			Vector2(tip, start.y + 21), Vector2(tip - lerpf(16, 45, blend), row.end.y), Vector2(start.x, row.end.y)])
		var contour := MaterialSurface._rolled_corners(vertices, lerpf(8.5, 6.5, blend))
		# The soft cast shadow has a fixed blur radius. Only the diagonal end
		# changes width when a room sign extends into its selected position.
		var tail := lerpf(20.0, 56.0, blend)
		# The tip is at x=43 within the final 56-pixel source strip. Keep
		# that point aligned as both the taper and the right padding shrink.
		var split := tip - tail * (43.0 / 56.0)
		var shadow_start := start - Vector2(12, 8)
		canvas.draw_texture_rect_region(SHADOW, Rect2(shadow_start, Vector2(split - shadow_start.x, 95)),
			Rect2(0, 0, 354, 95), Color(Color.WHITE, opacity))
		canvas.draw_texture_rect_region(SHADOW, Rect2(split, shadow_start.y, tail, 95), Rect2(354, 0, 56, 95), Color(Color.WHITE, opacity))
		var underside := PackedVector2Array()
		for point in contour: underside.append(point + Vector2(0.2, 1.4))
		var face := Color(panel, opacity).lerp(Color(active, opacity), blend)
		canvas.draw_colored_polygon(underside, face.darkened(0.33))
		_fill(canvas, contour, face.lightened(0.05), face.darkened(0.05))
		MaterialSurface.draw_material_grain(canvas.get_canvas_item(), contour, start + Vector2(index * 27, index * 7), opacity, "wayfinding")
		var rim := contour.duplicate()
		rim.append(contour[0])
		canvas.draw_polyline(rim, Color(face, opacity * 0.85), 0.9, true)
		canvas.draw_line(start + Vector2(8, 0.8), Vector2(tip - 10, start.y + 0.8), Color(Color.WHITE, 0.105 * opacity), 1.0, true)
		if blend > 0.0:
			var printed_edge := PackedVector2Array([start + Vector2(7, 1), start + Vector2(32, 1),
				Vector2(tip - 32, start.y + 1), Vector2(tip - 9, start.y + 1)])
			var warm := Color(accent.lightened(0.37), 0.38 * opacity * blend)
			canvas.draw_polyline_colors(printed_edge, PackedColorArray([Color(warm, warm.a * 0.4), warm,
				Color(warm, warm.a * 0.73), Color(warm, warm.a * 0.22)]), 1.6, true)
		canvas.draw_line(Vector2(start.x + 1, start.y + 1.5), Vector2(start.x + 1, row.end.y - 1),
			Color(0.07, 0.06, 0.04, 0.28 * opacity), 1.0, true)
		var tag := Rect2(row.position, Vector2(80, row.size.y))
		var paper := Color("e9dfcb").lerp(accent.lightened(0.60), 0.10)
		var badge_plate := StyleBoxFlat.new()
		badge_plate.bg_color = Color(paper, opacity)
		badge_plate.set_corner_radius_all(7)
		badge_plate.shadow_color = Color(0.12, 0.095, 0.07, 0.35 * opacity)
		badge_plate.shadow_size = 5
		badge_plate.shadow_offset = Vector2(0, 3)
		badge_plate.set_border_width_all(1)
		badge_plate.border_color = Color(0.99, 0.96, 0.90, 0.65 * opacity)
		canvas.draw_style_box(badge_plate, tag)
		var corners := PackedVector2Array([tag.position, Vector2(tag.end.x, tag.position.y), tag.end, Vector2(tag.position.x, tag.end.y)])
		MaterialSurface.draw_material_grain(canvas.get_canvas_item(), MaterialSurface._rolled_corners(corners, 8.0),
			tag.position + Vector2(index * 11, 0), opacity * 0.80, "clipboard")
		canvas.draw_line(Vector2(tag.end.x - 0.4, tag.position.y + 4), Vector2(tag.end.x - 0.4, tag.end.y - 4),
			Color(0.28, 0.21, 0.15, 0.31 * opacity), 1.2, true)
