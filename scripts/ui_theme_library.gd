extends RefCounted
const GlowStroke = preload("res://scripts/ui_glow.gd")
const RehearsalStyle = preload("res://scripts/ui_rehearsal_style.gd")
## Theme resources for the user-selected UI designs.
## Pages own layout and actions; this library owns shared visual states.

const JAZZ_BAR_STYLES := ["ticket", "vinyl", "staff"]
const STYLES := JAZZ_BAR_STYLES + RehearsalStyle.IDS
const BACKGROUND_STYLES := {
	"jazz_bar": {"choices": JAZZ_BAR_STYLES, "default": "staff"},
	"rehearsal_studio": {"choices": RehearsalStyle.IDS, "default": "clipboard"},
}
const STYLE_CAPTIONS := {
	"ticket": "音乐戏票", "vinyl": "黑胶弧幕", "staff": "开放谱线",
	"pedalboard": "踏板铭牌", "clipboard": "排练谱夹", "laminated": "玻璃夹层", "wayfinding": "室内导视",
}
const BADGE_NOTCH_RATIO := 1.4
const PANEL_FILL_OPACITY := 0.76
# TAB, the staff and the settings example use the same colors in every theme.
const STRING_COLORS := [
	Color("f18b9c"), Color("e4ca77"), Color("88b9f0"), Color("efb681"),
	Color("75d4b7"), Color("bba4ef"), Color("77d9e5"), Color("e7a6d6"),
]


static func string_color(index: int) -> Color:
	return STRING_COLORS[clampi(index, 0, STRING_COLORS.size() - 1)]


static func ticket_badge_diameter(size: Vector2) -> float:
	return minf(size.y * 0.22, size.x * 0.08) * BADGE_NOTCH_RATIO * 2.0 + 2.0
const TICKET_TEXTURE_PATH := "res://assets/ui/ticket.png"
const TICKET_FOCUS_TEXTURE_PATH := "res://assets/ui/ticket_focus.png"
const TICKET_SETTINGS_TEXTURE_PATH := "res://assets/ui/ticket_settings_texture.png"

# Large ticket surfaces share a paper grain at one physical design scale.
# The sampler belongs to this texture, so buttons and text keep their own filtering.
class PanelGrain:
	const TEXTURE_PATH := "res://assets/ui/ticket_panel_grain.png"
	const LOGICAL_PIXELS_PER_TEXEL := 0.5
	static var _material: CanvasTexture
	static var _loading := false

	static func prepare() -> void:
		if _material == null and not _loading:
			_loading = ResourceLoader.load_threaded_request(TEXTURE_PATH, "Texture2D") == OK

	static func finish_preload() -> void:
		if _loading:
			ResourceLoader.load_threaded_get(TEXTURE_PATH)
			_loading = false

	static func draw(canvas: RID, contour: PackedVector2Array, origin: Vector2) -> void:
		if _material == null:
			var source: Texture2D
			if _loading:
				source = ResourceLoader.load_threaded_get(TEXTURE_PATH) as Texture2D
				_loading = false
			else:
				source = load(TEXTURE_PATH) as Texture2D
			if source == null: return
			_material = CanvasTexture.new()
			_material.diffuse_texture = source
			_material.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			_material.texture_repeat = CanvasItem.TEXTURE_REPEAT_MIRROR
		var period := _material.diffuse_texture.get_size() * LOGICAL_PIXELS_PER_TEXEL
		var uvs := PackedVector2Array()
		for point in contour:
			uvs.append((point - origin) / period)
		RenderingServer.canvas_item_add_polygon(canvas, contour, PackedColorArray([Color(1, 1, 1, 0.22)]), uvs, _material.get_rid())

# Sources contain transparent margins. Cache small textures so the same image
# is decoded once, not every time the theme or a button state is rebuilt.
static var _ticket_textures := {}


static func _ticket_texture(selected: bool, material_only: bool = false, monochrome: bool = false) -> Texture2D:
	var key := "%s:%s:%s" % [selected, material_only, monochrome]
	if _ticket_textures.has(key):
		return _ticket_textures[key]
	var path := TICKET_FOCUS_TEXTURE_PATH if selected else TICKET_TEXTURE_PATH
	var source_texture := ResourceLoader.load(path) as Texture2D
	var source: Image = source_texture.get_image() if source_texture != null else null
	if source == null or source.is_empty():
		push_warning("Ticket texture is unavailable: " + path)
		return null
	var region: Rect2i
	if material_only:
		# Keep the full-resolution approved leather, excluding its baked rim
		# and perforations. This spans a complete control as one continuous surface.
		region = Rect2i(300, 205, 1420, 260)
	elif selected:
		region = Rect2i(98, 190, 1915, 323)
	else:
		region = Rect2i(128, 188, 1909, 300)
	var image := source.get_region(region)
	if monochrome:
		image.convert(Image.FORMAT_LA8)
	var texture := ImageTexture.create_from_image(image)
	_ticket_textures[key] = texture
	return texture


static func ticket_button_geometry(size: Vector2, badge_diameter: float = 30.0) -> Dictionary:
	return TicketTextureBox.geometry_for(size, badge_diameter)


static func ticket_contour(size: Vector2) -> PackedVector2Array:
	return TicketTextureBox.contour_for(size)


class CheckBoxFocus extends StyleBox:
	var color := Color.WHITE

	func _draw(canvas: RID, rect: Rect2) -> void:
		# The focus mark stays below the 20 px check icon, beside the label.
		var mark := Vector2(rect.position.x + 5.0, minf(rect.end.y - 1.0, rect.get_center().y + 9.5))
		RenderingServer.canvas_item_add_line(canvas, mark, mark + Vector2(10.0, 0.0), color, 1.5, true)


class TicketBox extends StyleBox:
	var fill := Color.TRANSPARENT
	var outline := Color.TRANSPARENT
	var perforation := false
	var double_notch := false
	var selected := false
	var texture: Texture2D
	var outline_width := 1.0

	func _draw(canvas: RID, rect: Rect2) -> void:
		var left := rect.position.x
		var right := rect.end.x
		var top := rect.position.y
		var bottom := rect.end.y
		var radius := minf(rect.size.y * 0.22, minf(10.0, rect.size.x * 0.08))
		var centers: Array[float] = [(top + bottom) * 0.5]
		if double_notch and rect.size.y > radius * 5.0:
			centers = [top + radius * 1.7, bottom - radius * 1.7]
		var points := PackedVector2Array([Vector2(left, top), Vector2(right, top)])
		for center in centers:
			points.append(Vector2(right, center - radius))
			for i in range(1, 13):
				var angle := -PI * 0.5 + PI * i / 12.0
				points.append(Vector2(right - cos(angle) * radius, center + sin(angle) * radius))
		points.append(Vector2(right, bottom))
		points.append(Vector2(left, bottom))
		centers.reverse()
		for center in centers:
			points.append(Vector2(left, center + radius))
			for i in range(1, 13):
				var angle := PI * 0.5 - PI * i / 12.0
				points.append(Vector2(left + cos(angle) * radius, center + sin(angle) * radius))
		if fill.a > 0:
			# A subdued horizontal sheen preserves the chosen panel colour while
			# giving the focused ticket the material depth of the reference.
			var colors := PackedColorArray()
			for point in points:
				var along := clampf((point.x - left) / maxf(rect.size.x, 1.0), 0.0, 1.0)
				var amount := (0.16 if selected else 0.035) * along
				colors.append(Color(fill.lightened(amount), fill.a))
			RenderingServer.canvas_item_add_polygon(canvas, points, colors)
			if double_notch:
				PanelGrain.draw(canvas, points, rect.position)
			elif texture != null and rect.size.x > 0 and rect.size.y > 0:
				var uvs := PackedVector2Array()
				for point in points:
					uvs.append(Vector2((point.x - left) / rect.size.x, (point.y - top) / rect.size.y))
				RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([Color(1, 1, 1, 0.22)]), uvs, texture.get_rid())
		if outline.a > 0:
			var closed := points.duplicate()
			closed.append(points[0])
			RenderingServer.canvas_item_add_polyline(canvas, closed, PackedColorArray([outline]), outline_width, true)
		if perforation and rect.size.x > 60 and rect.size.y > 24:
			var x := left + 18.0
			var y := top + 4.0
			while y < bottom - 4.0:
				RenderingServer.canvas_item_add_line(canvas, Vector2(x, y), Vector2(x, minf(y + 2.0, bottom - 4.0)), Color(outline, outline.a * 0.65), 1.0)
				y += 6.0


class VinylBox extends StyleBox:
	var fill := Color.TRANSPARENT
	var outline := Color.TRANSPARENT
	var outline_width := 1.0

	func _draw(canvas: RID, rect: Rect2) -> void:
		# A semicircular left edge evokes a record while retaining a usable content area.
		var arc_width := minf(rect.size.y * 0.18, rect.size.x * 0.16)
		var left := rect.position.x
		var right := rect.end.x
		var top := rect.position.y
		var bottom := rect.end.y
		var center := (top + bottom) * 0.5
		var points := PackedVector2Array([Vector2(left + arc_width, top), Vector2(right, top), Vector2(right, bottom), Vector2(left + arc_width, bottom)])
		for i in range(1, 17):
			var angle := PI * 0.5 + PI * i / 16.0
			points.append(Vector2(left + arc_width + cos(angle) * arc_width, center + sin(angle) * rect.size.y * 0.5))
		if fill.a > 0:
			RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([fill]))
		if outline.a > 0:
			var closed := points.duplicate()
			closed.append(points[0])
			RenderingServer.canvas_item_add_polyline(canvas, closed, PackedColorArray([outline]), outline_width, true)


class VinylHighlightBox extends StyleBox:
	## Slanted cuts between two softly curved record tracks, with local glow.
	## This shape is not used by the other pages or settings.
	var fill := Color.TRANSPARENT
	var accent := Color.TRANSPARENT
	var outline := Color.TRANSPARENT

	func _draw(canvas: RID, rect: Rect2) -> void:
		var inset := minf(rect.size.y * 0.38, rect.size.x * 0.12)
		var points := PackedVector2Array()
		# The top and bottom edges follow adjacent curved tracks. Both ends
		# are cut diagonally rather than forming a rounded rectangle.
		for i in range(13):
			var t := float(i) / 12.0
			var x := lerpf(rect.position.x, rect.end.x - inset, t)
			var y := rect.position.y + rect.size.y * (0.14 * (1.0 - t) - 0.025 * sin(PI * t))
			points.append(Vector2(x, y))
		for i in range(13):
			var t := float(i) / 12.0
			var x := lerpf(rect.end.x, rect.position.x + inset, t)
			var y := rect.end.y - rect.size.y * 0.025 * sin(PI * t)
			points.append(Vector2(x, y))
		points.append(points[0])
		if fill.a > 0:
			var center := Vector2(rect.position.x + rect.size.x * 0.66, rect.position.y + rect.size.y * 0.56)
			var light := Color(fill.lerp(accent, 0.24), fill.a)
			for i in range(points.size() - 1):
				RenderingServer.canvas_item_add_polygon(canvas,
					PackedVector2Array([center, points[i], points[i + 1]]),
					PackedColorArray([light, fill, fill]))
		if outline.a > 0:
			# A quiet halo around the outline produces a local warm focus without
			# introducing a spotlight fixture or altering the actual stage.
			GlowStroke.draw(canvas, points, accent, accent.a)
			RenderingServer.canvas_item_add_polyline(canvas, points, PackedColorArray([outline]), 1.5, true)


class StaffBox extends StyleBox:
	var fill := Color.TRANSPARENT
	var line := Color.TRANSPARENT
	var line_width := 1.0
	var selected := false
	var panel := false

	func outline_color() -> Color:
		return line if selected else Color(line, minf(1.0, line.a * 1.70))

	func outline_width() -> float:
		return 2.1 if selected else line_width * 1.4

	func _glowing_line(canvas: RID, start: Vector2, end: Vector2, width: float, strength: float = 1.0, halo: float = 1.0) -> void:
		var points := PackedVector2Array()
		for i in range(65):
			points.append(start.lerp(end, i / 64.0))
		GlowStroke.draw(canvas, points, line, line.a * halo)
		RenderingServer.canvas_item_add_line(canvas, start, end, Color(line, line.a * strength), width, true)

	func _draw(canvas: RID, rect: Rect2) -> void:
		if panel and fill.a > 0:
			RenderingServer.canvas_item_add_rect(canvas, rect, Color(fill, fill.a * 0.35))
		elif selected and fill.a > 0:
			RenderingServer.canvas_item_add_rect(canvas, rect, Color(fill, fill.a * 0.15))
		if line.a <= 0:
			return
		# A row's bottom is exactly the following row's top. Shared main lines
		# keep the emphasis on the same geometry instead of another offset rail.
		var top := rect.position.y
		var bottom := rect.end.y
		if selected:
			_glowing_line(canvas, Vector2(rect.position.x, top), Vector2(rect.end.x, top), outline_width())
			_glowing_line(canvas, Vector2(rect.position.x, bottom), Vector2(rect.end.x, bottom), outline_width())
			if rect.size.y > 18:
				_glowing_line(canvas, Vector2(rect.position.x, top + 7.0), Vector2(rect.end.x, top + 7.0), 1.5, 0.82, 0.45)
				_glowing_line(canvas, Vector2(rect.position.x, bottom - 7.0), Vector2(rect.end.x, bottom - 7.0), 1.5, 0.82, 0.45)
		else:
			RenderingServer.canvas_item_add_line(canvas, Vector2(rect.position.x, bottom), Vector2(rect.end.x, bottom),
				outline_color(), outline_width(), true)


class TicketTextureBox extends StyleBox:
	## The approved leather is one uninterrupted texture. Its baked rim is
	## excluded at source; the circular contour below is the only bright rim.
	static func geometry_for(size: Vector2, badge_diameter: float = 30.0) -> Dictionary:
		# A single coordinate contract for the artwork, perforations and shortcuts.
		# All states use this same edge; a wider glow never moves the silhouette.
		var edge := Rect2(Vector2(2.5, 2.5), (size - Vector2(5, 5)).max(Vector2.ONE))
		var radius := minf(size.y * 0.22, size.x * 0.08)
		var perforation_x := edge.position.x + radius + 14.0
		var badge_center_x := perforation_x + 18.5 + badge_diameter * 0.5
		return {"edge": edge, "notch_radius": radius, "center_y": edge.get_center().y,
			"perforation_x": perforation_x, "badge_center_x": badge_center_x,
			"text_start": badge_center_x + badge_diameter * 0.5 + 15.0,
			"text_end_inset": radius + 14.5}


	static func contour_for(size: Vector2) -> PackedVector2Array:
		var geometry := geometry_for(size)
		var edge: Rect2 = geometry.edge
		var radius: float = geometry.notch_radius
		var mid: float = geometry.center_y
		var contour := PackedVector2Array([edge.position, Vector2(edge.end.x, edge.position.y), Vector2(edge.end.x, mid - radius)])
		for i in range(1, 49):
			var angle := -PI * 0.5 + PI * i / 48.0
			contour.append(Vector2(edge.end.x - cos(angle) * radius, mid + sin(angle) * radius))
		contour.append(edge.end)
		contour.append(Vector2(edge.position.x, edge.end.y))
		contour.append(Vector2(edge.position.x, mid + radius))
		for i in range(1, 49):
			var angle := PI * 0.5 - PI * i / 48.0
			contour.append(Vector2(edge.position.x + cos(angle) * radius, mid + sin(angle) * radius))
		contour.append(edge.position)
		return contour

	var texture: Texture2D
	var modulate_color := Color.WHITE
	var selected := false
	var glow_color := Color.WHITE

	func outline_color() -> Color:
		return Color.from_hsv(glow_color.h, glow_color.s, minf(1.0, glow_color.v * 1.08),
			(1.0 if selected else 0.82) * modulate_color.a)

	func outline_width() -> float:
		return 1.75 if selected else 1.25

	func _draw(canvas: RID, rect: Rect2) -> void:
		if texture == null or rect.size.x <= 0 or rect.size.y <= 0:
			return
		var geometry := geometry_for(rect.size)
		var contour := contour_for(rect.size)
		for i in range(contour.size()): contour[i] += rect.position
		if selected:
			GlowStroke.draw(canvas, contour, glow_color, 0.75)
		var uvs := PackedVector2Array()
		var edge: Rect2 = geometry.edge
		for point in contour:
			uvs.append((point - rect.position - edge.position) / edge.size)
		RenderingServer.canvas_item_add_polygon(canvas, contour, PackedColorArray([modulate_color]), uvs, texture.get_rid())
		var rim_colors := PackedColorArray()
		var rim := outline_color()
		for point in contour:
			var across := (point.x - rect.position.x - edge.position.x) / edge.size.x
			var reflection := 0.96 + 0.035 * cos(across * TAU * 1.4)
			if not selected:
				reflection *= lerpf(1.0, 0.8, clampf((point.y - rect.position.y - edge.position.y) / edge.size.y, 0.0, 1.0))
			rim_colors.append(Color(rim * reflection, rim.a))
		RenderingServer.canvas_item_add_polyline(canvas, contour, rim_colors, outline_width(), true)
		# The artwork no longer stretches its photographic dots. Genuine round
		# perforations share their x position with the badge spacing contract.
		var step := 8.0
		var count := maxi(2, int(floor((edge.size.y - 12.0) / step)) + 1)
		var first_y: float = geometry.center_y - (count - 1) * step * 0.5
		for i in range(count):
			var center := rect.position + Vector2(geometry.perforation_x, first_y + i * step)
			RenderingServer.canvas_item_add_circle(canvas, center, 1.45, Color(glow_color, (0.80 if selected else 0.28) * modulate_color.a), true)


class VinylPauseBox extends StyleBox:
	## Square dark metal with fine brushing and the ticket rim.
	## Shared by every non-home vinyl control; the home record keeps its arcs.
	var fill := Color.TRANSPARENT
	var outline := Color.TRANSPARENT
	var accent := Color.TRANSPARENT
	var selected := false
	var panel := false
	var outline_width := 1.25

	func set_outline(edge: Dictionary) -> void:
		outline = edge.color
		outline_width = edge.width

	func _draw_panel_frame(canvas: RID, edge: Rect2) -> void:
		# Small paired right-angle inlays and split rails give the square modal
		# a brass cabinet-frame detail. All decoration stays inside its padding.
		for horizontal in [-1.0, 1.0]:
			for vertical in [-1.0, 1.0]:
				var direction := Vector2(horizontal, vertical)
				var corner := Vector2(edge.position.x if horizontal > 0.0 else edge.end.x,
					edge.position.y if vertical > 0.0 else edge.end.y)
				var reflection := 0.86 if horizontal > 0.0 and vertical > 0.0 else 0.67
				for layer in range(2):
					var origin := corner + direction * (3.0 + layer * 5.0)
					var run := 27.0 - layer * 8.0
					var points := PackedVector2Array([origin + Vector2(horizontal * run, 0.0),
						origin, origin + Vector2(0.0, vertical * (run - 5.0))])
					var color := Color(accent.lightened(0.13), reflection * (1.0 if layer == 0 else 0.48))
					RenderingServer.canvas_item_add_polyline(canvas, points, PackedColorArray([color]), 1.2 if layer == 0 else 1.0, true)
				# Rectangular fastener with one tiny lit face; no circular rivets.
				var stud := corner + direction * 11.0
				RenderingServer.canvas_item_add_rect(canvas, Rect2(stud - Vector2.ONE, Vector2(2, 2)), Color(accent, reflection * 0.64))
		var center := edge.get_center().x
		for vertical in [-1.0, 1.0]:
			var outer_y := edge.position.y if vertical > 0.0 else edge.end.y
			for layer in range(2):
				var y: float = outer_y + vertical * (4.0 + layer * 4.0)
				var inset := 42.0 + layer * 7.0
				var half_gap := 22.0 + layer * 5.0
				var line_color := Color(accent, (0.42 if layer == 0 else 0.18) * (1.0 if vertical > 0.0 else 0.8))
				for side in [-1.0, 1.0]:
					var start := Vector2(edge.position.x + inset if side < 0.0 else center + half_gap, y)
					var end := Vector2(center - half_gap if side < 0.0 else edge.end.x - inset, y)
					RenderingServer.canvas_item_add_line(canvas, start, end, line_color, 1.0, true)
			# A narrow double bar closes the central gap, like an engraved plate.
			var marker_y: float = outer_y + vertical * 6.0
			for side in [-1.0, 1.0]:
				RenderingServer.canvas_item_add_rect(canvas, Rect2(Vector2(center + side * 6.0 - 3.0, marker_y - 1.0), Vector2(6, 2)), Color(accent, 0.58))

	func _draw(canvas: RID, rect: Rect2) -> void:
		if rect.size.x <= 1.0 or rect.size.y <= 1.0:
			return
		var edge := rect.grow(-0.5)
		if fill.a > 0.0:
			var light := Color(fill.lerp(accent, 0.055 if selected else 0.018), fill.a)
			var dark := Color(fill.darkened(0.16), fill.a)
			RenderingServer.canvas_item_add_polygon(canvas,
				PackedVector2Array([edge.position, Vector2(edge.end.x, edge.position.y), edge.end, Vector2(edge.position.x, edge.end.y)]),
				PackedColorArray([light, fill, dark, fill]))
			# Stable short strokes resemble brushed metal rather than a tiled image.
			# Keep the grain finer and much dimmer than the type and border.
			for row in range(int((edge.size.y - 6.0) / 3.0)):
				var y := edge.position.y + 3.0 + row * 3.0
				var fraction := fposmod(sin(row * 12.9898 + 0.37) * 43758.5453, 1.0)
				var x := edge.position.x + 3.0 + fraction * maxf(0.0, edge.size.x - 36.0)
				var length := minf(edge.end.x - 3.0 - x, 12.0 + 38.0 * (1.0 - fraction))
				var alpha := (0.032 if selected else 0.018) * (0.5 + fraction * 0.5) * fill.a
				RenderingServer.canvas_item_add_line(canvas, Vector2(x, y), Vector2(x + length, y), Color(accent, alpha), 1.0, true)
		if outline.a <= 0.0:
			return
		var contour := PackedVector2Array([edge.position, Vector2(edge.end.x, edge.position.y),
			edge.end, Vector2(edge.position.x, edge.end.y), edge.position])
		RenderingServer.canvas_item_add_polyline(canvas, contour, PackedColorArray([outline]), outline_width, true)
		if panel:
			_draw_panel_frame(canvas, edge)


class SettingsBox extends StyleBox:
	## A rectangular settings control with the current palette and optional
	## subtle ticket material, independent of the other pages' silhouettes.
	var fill := Color.TRANSPARENT
	var outline := Color.TRANSPARENT
	var textured := false
	var large_surface := false
	var selected := false
	var texture: Texture2D
	var outline_width := 1.0

	func _draw(canvas: RID, rect: Rect2) -> void:
		if fill.a > 0:
			var points := PackedVector2Array([
				rect.position, Vector2(rect.end.x, rect.position.y),
				rect.end, Vector2(rect.position.x, rect.end.y)
			])
			var sheen := 0.14 if selected else 0.035
			var lighter := Color(fill.lightened(sheen), fill.a)
			RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([fill, lighter, lighter, fill]))
			if large_surface:
				PanelGrain.draw(canvas, points, rect.position)
			elif textured and texture != null:
				# Keep the original cropped texture for compact settings controls.
				var source := texture.get_size()
				var scale := maxf(0.65, maxf(rect.size.x / source.x, rect.size.y / source.y))
				var visible := rect.size / scale
				var region := Rect2((source - visible) * 0.5, visible)
				RenderingServer.canvas_item_add_texture_rect_region(canvas, rect, texture.get_rid(), region, Color(1, 1, 1, 0.22))
		if outline.a > 0:
			var points := PackedVector2Array([
				rect.position, Vector2(rect.end.x, rect.position.y),
				rect.end, Vector2(rect.position.x, rect.end.y), rect.position
			])
			RenderingServer.canvas_item_add_polyline(canvas, points, PackedColorArray([outline]), outline_width, true)


static func palette(style_id: String) -> Dictionary:
	if style_id in RehearsalStyle.IDS:
		return RehearsalStyle.palette(style_id)
	match style_id:
		"ticket":
			return {
				"background": Color("130e0c"), "panel": Color(0.08, 0.055, 0.045, 0.92),
				"ink": Color("fff7eb"), "muted": Color("bba991"), "accent": Color("e9bf7b"),
				"line": Color(0.70, 0.52, 0.32, 0.58), "disabled": Color("877d72"),
				"select": Color(0.36, 0.21, 0.10, 0.94), "focus": Color("ffe0a2")
			}
		"vinyl":
			return {
				"background": Color("140e0b"), "panel": Color(0.08, 0.048, 0.035, 0.92),
				"ink": Color("fff4e5"), "muted": Color("b9a590"), "accent": Color("e9aa61"),
				"line": Color(0.72, 0.46, 0.22, 0.57), "disabled": Color("857b70"),
				"select": Color(0.43, 0.22, 0.08, 0.95), "focus": Color("ffcf85")
			}
		_:
			return {
				"background": Color("200a0b"), "panel": Color(0.12, 0.035, 0.04, 0.86),
				"ink": Color("fff7eb"), "muted": Color("bea99a"), "accent": Color("e7c18c"),
				"line": Color(0.75, 0.54, 0.36, 0.58), "disabled": Color("897a75"),
				"select": Color(0.32, 0.09, 0.07, 0.83), "focus": Color("ffeaae")
			}


static func resolved_palette(style_id: String, overrides: Dictionary = {}) -> Dictionary:
	var p := palette(style_id)
	for key in ["ink", "accent", "panel"]:
		if overrides.get(key) is Color:
			p[key] = overrides[key]
	if overrides.get("ink") is Color:
		p.muted = Color(p.ink.lerp(p.background, 0.25), p.muted.a)
		p.disabled = Color(p.ink.lerp(p.background, 0.48), p.disabled.a)
	if overrides.get("accent") is Color:
		p.line = Color(p.accent, p.line.a)
		p.focus = p.accent.lightened(0.25)
	if overrides.get("accent") is Color or overrides.get("panel") is Color:
		p.select = Color(p.panel.lerp(p.accent, 0.28), p.select.a)
	if style_id == "external":
		for key: String in ["background", "muted", "line", "disabled", "select", "focus"]:
			if overrides.get(key) is Color: p[key] = overrides[key]
	return p


static func _flat(fill: Color, border: Color, padding: float = 8.0, radius: int = 2) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(padding)
	return box


static func _shape(style_id: String, fill: Color, line: Color, padding: float, selected: bool = false, perforation: bool = false, panel: bool = false) -> StyleBox:
	if style_id in RehearsalStyle.IDS:
		return RehearsalStyle.surface(style_id, fill, line, padding, selected, panel)
	var box: StyleBox
	match style_id:
		"ticket":
			var ticket := TicketBox.new()
			ticket.fill = fill
			ticket.outline = line
			ticket.perforation = perforation
			ticket.double_notch = panel
			ticket.selected = selected
			if not panel: ticket.texture = _ticket_texture(selected, true)
			ticket.outline_width = 2.0 if selected else 1.0
			box = ticket
		"vinyl":
			return _vinyl_pause_box(fill, line, padding, selected, panel)
		"external":
			return _flat(fill, line, padding, 8)
		_:
			var staff := StaffBox.new()
			staff.fill = fill
			staff.line = line
			staff.selected = selected
			staff.panel = panel
			staff.line_width = 2.0 if selected else 1.0
			box = staff
	box.set_content_margin_all(padding)
	return box


static func panel_style(style_id: String, overrides: Dictionary = {}) -> StyleBox:
	var p := resolved_palette(style_id, overrides)
	var fill := Color(p.panel, p.panel.a * PANEL_FILL_OPACITY)
	if style_id in RehearsalStyle.IDS:
		return RehearsalStyle.surface(style_id, p.panel, p.line, 22.0, false, true)
	if style_id == "vinyl":
		var panel := _vinyl_pause_box(fill, p.accent, 26.0, false, true)
		panel.set_outline(_ticket_outline(overrides))
		return panel
	var box := _shape(style_id, fill, p.line, 26.0, false, false, true)
	if box is TicketBox:
		var edge := _ticket_outline(overrides)
		box.outline = edge.color
		box.outline_width = edge.width
	return box


static func _vinyl_pause_box(fill: Color, accent: Color, padding: float, selected: bool = false, panel: bool = false) -> VinylPauseBox:
	var box := VinylPauseBox.new()
	box.fill = fill
	box.accent = accent
	box.selected = selected
	box.panel = panel
	box.set_content_margin_all(padding)
	return box


static func pause_panel_style(style_id: String, overrides: Dictionary = {}, translucent := false) -> StyleBox:
	var box := panel_style(style_id, overrides)
	if translucent and (box is TicketBox or box is VinylPauseBox):
		var fill: Color = box.fill
		fill.a = minf(fill.a, 0.49)
		box.fill = fill
	return box


static func _settings_box(style_id: String, fill: Color, outline: Color, padding: float, selected: bool = false, large_surface: bool = false) -> StyleBox:
	if style_id == "external": return _flat(fill, outline, padding, 8)
	if style_id in RehearsalStyle.IDS:
		return RehearsalStyle.surface(style_id, fill, outline, padding, selected, large_surface)
	if style_id == "vinyl":
		return _vinyl_pause_box(fill, outline, padding, selected)
	var box := SettingsBox.new()
	box.fill = fill
	box.outline = outline
	box.large_surface = style_id == "ticket" and large_surface
	box.textured = style_id == "ticket" and not large_surface
	if box.textured:
		box.texture = load(TICKET_SETTINGS_TEXTURE_PATH) as Texture2D
	box.selected = selected
	box.outline_width = 2.0 if selected else 1.0
	box.set_content_margin_all(padding)
	return box


static func _vinyl_highlight(fill: Color, accent: Color, outline: Color) -> StyleBox:
	var box := VinylHighlightBox.new()
	box.fill = fill
	box.accent = accent
	box.outline = outline
	box.set_content_margin_all(12.0)
	return box


static func settings_panel_style(style_id: String, overrides: Dictionary = {}) -> StyleBox:
	var p := resolved_palette(style_id, overrides)
	var fill := Color(p.panel, p.panel.a * PANEL_FILL_OPACITY)
	if style_id == "laminated":
		return RehearsalStyle.settings_glass_panel(p.panel, p.line, p.ink)
	if style_id in RehearsalStyle.IDS:
		var outline: Color = p.line
		if style_id in ["clipboard", "wayfinding"]:
			outline = Color(p.panel.darkened(0.25), 0.45)
		return RehearsalStyle.surface(style_id, p.panel, outline, 18.0, false, true)
	if style_id == "vinyl":
		var panel := _vinyl_pause_box(fill, p.accent, 18.0, false, true)
		panel.set_outline(_ticket_outline(overrides))
		return panel
	if style_id == "staff":
		if not overrides.get("panel") is Color:
			fill = Color(0.025, 0.015, 0.018, 0.48 * PANEL_FILL_OPACITY)
		else:
			fill.a *= 0.56
		return _settings_box(style_id, fill, p.line, 18.0)
	return _settings_box(style_id, fill, p.line, 18.0, false, true)


static func _ticket_button_style(selected: bool, overrides: Dictionary, disabled: bool = false) -> StyleBox:
	var recolor := overrides.get("accent") is Color or overrides.get("panel") is Color
	var texture := _ticket_texture(selected, true, recolor)
	if texture == null:
		var colors := resolved_palette("ticket", overrides)
		return _shape("ticket", colors.select if selected else colors.panel, colors.line, 12.0, selected, true)
	var box := TicketTextureBox.new()
	box.texture = texture
	box.selected = selected
	box.glow_color = resolved_palette("ticket", overrides).accent
	box.set_content_margin_all(12.0)
	if recolor:
		var chosen: Color = overrides.get("accent", overrides.get("panel", Color.WHITE))
		box.modulate_color = chosen
	# The approved image keeps the leather almost black, with only a little
	# warm reflection; the focused ticket is brighter but not floodlit.
	var brightness := 0.78 if selected else 0.22
	box.modulate_color *= Color(brightness, brightness, brightness, 1.0)
	if disabled:
		box.modulate_color.a = 0.5
	return box


static func button_outline(button: StyleBox) -> Dictionary:
	if button is RehearsalStyle.Surface:
		return {"color": button.outline, "width": button.outline_width}
	if button is TicketTextureBox or button is StaffBox:
		return {"color": button.outline_color(), "width": button.outline_width()}
	if button is TicketBox or button is SettingsBox or button is VinylBox or button is VinylPauseBox:
		return {"color": button.outline, "width": button.outline_width}
	if button is StyleBoxFlat:
		return {"color": button.border_color, "width": float(button.get_border_width(SIDE_TOP))}
	return {}


static func _ticket_outline(overrides: Dictionary, selected := false, disabled := false) -> Dictionary:
	return button_outline(_ticket_button_style(selected, overrides, disabled))


static func _apply_vinyl_outlines(theme: Theme, overrides: Dictionary) -> void:
	var normal := _ticket_outline(overrides)
	var active := _ticket_outline(overrides, true)
	var disabled := _ticket_outline(overrides, false, true)
	for type in theme.get_stylebox_type_list():
		for state in theme.get_stylebox_list(type):
			var box := theme.get_stylebox(state, type) as VinylPauseBox
			if box != null:
				box.set_outline(disabled if state == "disabled" else (active if box.selected else normal))


static func _icon(svg: String) -> Texture2D:
	var image := Image.new()
	var result := image.load_svg_from_string(svg)
	if result != OK:
		return null
	return ImageTexture.create_from_image(image)


static func _make_checkbox(checked: bool, color: Color, border_width := 1.5) -> Texture2D:
	var c := color.to_html(false)
	var mark := '<path d="M5 10l3 3 6-6" fill="none" stroke="#%s" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>' % c if checked else ""
	return _icon('<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"><rect x="2" y="2" width="16" height="16" rx="2" fill="#17100e" stroke="#%s" stroke-width="%s"/>%s</svg>' % [c, border_width, mark])


static func _make_arrow(color: Color) -> Texture2D:
	return _icon('<svg xmlns="http://www.w3.org/2000/svg" width="12" height="10"><path d="M2 3l4 4 4-4" fill="none" stroke="#%s" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>' % color.to_html(false))


static func _make_rehearsal_checkbox(checked: bool, edge: Color, focus: bool) -> Texture2D:
	var tone := edge.to_html(false)
	var fill := tone if checked else "f0e8d6"
	var mark := '<path d="M5 10l3 3 7-7" fill="none" stroke="#fff9ed" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>' if checked else ""
	return _icon('<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"><rect x="2" y="2" width="16" height="16" rx="2" fill="#%s" stroke="#%s" stroke-width="%s"/>%s</svg>' % [fill, tone, 2.0 if focus else 1.1, mark])


static func _make_rehearsal_arrow(color: Color) -> Texture2D:
	return _icon('<svg xmlns="http://www.w3.org/2000/svg" width="14" height="10"><path d="M2 3h10l-5 5Z" fill="#%s"/></svg>' % color.to_html(false))


static func _rehearsal_box(style_id: String, fill: Color, line: Color, padding: float, selected: bool, inset: bool) -> StyleBox:
	return RehearsalStyle.surface(style_id, fill, line, padding, selected, false, inset)



static func _add_rehearsal_controls(theme: Theme, style_id: String, p: Dictionary, overrides: Dictionary) -> void:
	theme.set_color("heading_ink", "RehearsalSettings", p.ink)
	var rule: Color = p.accent if style_id in ["laminated", "wayfinding"] else p.ink
	var rule_opacity := 0.33 if style_id == "clipboard" else 0.84
	theme.set_color("rule", "RehearsalSettings", Color(rule, rule_opacity))
	theme.set_constant("rule_length", "RehearsalSettings", 62 if style_id == "laminated" else 0)
	var home_colors := RehearsalStyle.colors_for_home(style_id, p, overrides)
	for name: String in home_colors:
		theme.set_color(name, "RehearsalHome", home_colors[name])
	var home_ink := RehearsalStyle.ink_for_home(style_id, p, overrides)
	theme.set_type_variation("HomeButton", "Button")
	var pedalboard := style_id == "pedalboard"
	var control_fill: Color = p.panel
	var control_selected: Color = p.select
	var option_fill: Color = p.panel
	var option_ink: Color = p.ink
	var option_outline: Color = p.line
	match style_id:
		"pedalboard":
			if not overrides.has("panel"):
				option_fill = Color("e6dbcb")
				option_outline = Color("8a7e6c")
		"clipboard":
			option_outline = p.ink
			theme.set_color("row_rule", "RehearsalSettings", Color(p.ink, 0.27))
		"laminated":
			option_fill = Color(p.panel.lerp(Color("f6f1e9"), 0.45), minf(0.92, p.panel.a + 0.35))
			var strip := Color(p.panel, clampf(p.panel.a * 0.31, 0.07, 0.24))
			theme.set_stylebox("panel", "SettingsRow", RehearsalStyle.surface(style_id, strip, Color(p.line, 0.48), 0.0))
			theme.set_color("accent_ink", "RehearsalSettings", p.accent.lerp(p.ink, 0.76))
		"wayfinding":
			control_fill = overrides.get("panel", Color("3b3a38"))
			control_selected = overrides.get("accent", Color("af4f2d"))
			option_fill = control_fill
			option_ink = home_ink
			option_outline = Color(option_fill.lightened(0.13), 0.66)
			var placard := RehearsalStyle.surface(style_id, p.accent, Color(p.accent, 0.70), 0.0, false, false, true)
			theme.set_stylebox("panel", "SettingsCaption", placard)
			theme.set_color("font_color", "SettingsCaption", home_ink)
	var control_types := ["Button", "HomeButton", "NavigationButton", "PauseButton", "SettingsButton",
		"OptionButton", "PreparationOption", "SettingsOption"]
	if style_id in ["pedalboard", "laminated"]: control_types.append("SettingsTab")
	for type in control_types:
		var is_option: bool = type in ["OptionButton", "PreparationOption", "SettingsOption"]
		var fill: Color = option_fill if is_option else control_fill
		var active: Color = control_selected
		var ink: Color = option_ink if is_option else home_ink
		var active_ink: Color = ink
		var line: Color = option_outline if is_option else p.line
		var padding: float = 20.0 if type == "PreparationOption" else 12.0
		if type == "SettingsButton":
			fill = p.panel
			active = p.select
			ink = p.ink
			active_ink = ink
		if style_id == "laminated" and type == "SettingsOption":
			fill.a = clampf(p.panel.a * 0.86, 0.14, 0.38)
			active.a = minf(0.48, fill.a + 0.15)
			line.a = 0.66
		if style_id == "laminated" and type == "SettingsTab":
			var backing := RehearsalStyle.settings_glass_color(p.panel, p.ink)
			fill = Color(backing, 0.73)
			active = Color(backing.lerp(p.select, 0.27), 0.87)
		if pedalboard:
			fill = home_colors.panel_surface
			active = home_colors.selected_surface
			active_ink = home_colors.selected_ink
			line = home_colors.line
		theme.set_color("font_color", type, ink)
		for key in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			theme.set_color(key, type, active_ink)
		# Keyboard focus draws an outline on top of the normal face.
		theme.set_color("font_focus_color", type, ink if pedalboard else active_ink)
		theme.set_color("font_disabled_color", type, Color(ink, 0.56))
		var inset := is_option or pedalboard
		var hover_fill := active.lightened(0.13) if pedalboard else active
		var hover_edge: Color = p.accent.lightened(0.45) if pedalboard else p.accent
		var pressed_fill := active if pedalboard else active.darkened(0.075)
		theme.set_stylebox("normal", type, _rehearsal_box(style_id, fill, line, padding, false, inset))
		theme.set_stylebox("hover", type, _rehearsal_box(style_id, hover_fill, hover_edge, padding, true, inset))
		theme.set_stylebox("pressed", type, _rehearsal_box(style_id, pressed_fill, p.focus, padding, true, inset))
		theme.set_stylebox("hover_pressed", type, theme.get_stylebox("pressed", type))
		theme.set_stylebox("disabled", type, _rehearsal_box(style_id, Color(fill, fill.a * 0.6), Color(line, 0.35), padding, false, inset))
		theme.set_stylebox("focus", type, _rehearsal_box(style_id, Color.TRANSPARENT, p.focus, padding, true, inset))
	var use_inset := style_id in ["pedalboard", "laminated"]
	var field_fill: Color = option_fill if style_id in ["pedalboard", "laminated"] else p.panel
	for type in ["LineEdit", "SettingsLineEdit"]:
		theme.set_color("font_placeholder_color", type, p.muted)
		theme.set_color("font_uneditable_color", type, p.disabled)
		theme.set_stylebox("normal", type, _rehearsal_box(style_id, field_fill, p.line, 8.0, false, use_inset))
		theme.set_stylebox("read_only", type, _rehearsal_box(style_id, Color(field_fill, field_fill.a * 0.85), p.line, 8.0, false, use_inset))
		theme.set_stylebox("focus", type, _rehearsal_box(style_id, Color.TRANSPARENT, p.focus, 8.0, true, use_inset))
	theme.set_stylebox("panel", "EffectsInspector", theme.get_stylebox("normal", "SettingsLineEdit"))
	theme.set_stylebox("panel", "PopupMenu", _rehearsal_box(style_id, Color(option_fill, maxf(option_fill.a, 0.9)), option_outline, 10.0, false, pedalboard))
	var popup_focus: Color = home_colors.selected_surface if pedalboard else control_selected
	theme.set_stylebox("hover", "PopupMenu", _rehearsal_box(style_id, popup_focus, p.accent, 6.0, true, pedalboard))
	theme.set_color("font_color", "PopupMenu", option_ink)
	theme.set_color("font_hover_color", "PopupMenu", home_colors.selected_ink if pedalboard else option_ink)
	theme.set_color("font_disabled_color", "PopupMenu", Color(option_ink, 0.56))
	theme.set_icon("arrow", "OptionButton", _make_rehearsal_arrow(Color.WHITE if pedalboard else option_ink))
	if pedalboard: theme.set_constant("modulate_arrow", "OptionButton", 1)
	theme.set_constant("arrow_margin", "OptionButton", 11)
	var checkbox_color: Color = p.accent.darkened(0.24)
	if style_id == "laminated": checkbox_color = Color("466f63").lerp(p.accent, 0.22)
	if style_id == "wayfinding": checkbox_color = control_fill
	theme.set_icon("checked", "CheckBox", _make_rehearsal_checkbox(true, checkbox_color, false))
	theme.set_icon("unchecked", "CheckBox", _make_rehearsal_checkbox(false, checkbox_color, false))
	theme.set_icon("checked_disabled", "CheckBox", _make_rehearsal_checkbox(true, p.disabled, false))
	theme.set_icon("unchecked_disabled", "CheckBox", _make_rehearsal_checkbox(false, p.disabled, false))
	theme.set_icon("checked", "FocusedMonitorCheckBox", _make_rehearsal_checkbox(true, checkbox_color, true))
	theme.set_icon("unchecked", "FocusedMonitorCheckBox", _make_rehearsal_checkbox(false, checkbox_color, true))
	theme.set_color("font_hover_color", "CheckBox", p.ink)
	theme.set_color("font_hover_pressed_color", "CheckBox", p.ink)
	theme.set_color("font_shadow_color", "Label", Color(1.0, 0.99, 0.95, 0.13))
	if style_id == "laminated":
		# A pale glass edge is too close in value to the glass behind the track.
		for rail in [["slider", Color(p.ink, 0.52)], ["grabber_area", p.accent.darkened(0.27)],
				["grabber_area_highlight", p.accent.darkened(0.14)]]:
			var style := _flat(rail[1], Color.TRANSPARENT, 0.0, 2)
			style.content_margin_top = 2.0
			style.content_margin_bottom = 2.0
			theme.set_stylebox(rail[0], "HSlider", style)


static func build_theme(style_id: String, font: Font = null, overrides: Dictionary = {}) -> Theme:
	var p := resolved_palette(style_id, overrides)
	var result := Theme.new()
	if font == null:
		var system_font := SystemFont.new()
		system_font.font_names = PackedStringArray(["Heiti SC", "PingFang SC", "Helvetica Neue"])
		font = system_font
	result.default_font = font
	result.default_font_size = 16
	result.set_color("selection_glow", "EffectsPedal", p.accent)
	result.set_type_variation("ChordLabel", "Label")
	result.set_type_variation("ChordLink", "LinkButton")
	result.set_color("font_color", "Label", p.ink)
	result.set_color("icon_normal_color", "Button", p.accent)
	result.set_color("font_shadow_color", "Label", Color(0.015, 0.01, 0.01, 0.55))
	result.set_constant("shadow_offset_x", "Label", 0)
	result.set_constant("shadow_offset_y", "Label", 1)
	result.set_type_variation("PreparationOption", "OptionButton")
	for type in ["Button", "OptionButton", "PreparationOption"]:
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			result.set_color(state, type, p.ink)
		result.set_color("font_disabled_color", type, p.disabled)
		result.set_stylebox("normal", type, _shape(style_id, p.panel, p.line, 12.0, false, type == "Button"))
		result.set_stylebox("hover", type, _shape(style_id, p.select, p.accent, 12.0, true, type == "Button"))
		result.set_stylebox("pressed", type, _shape(style_id, p.select.lightened(0.12), p.focus, 12.0, true, type == "Button"))
		result.set_stylebox("disabled", type, _shape(style_id, Color(p.panel, 0.55), Color(p.line, 0.25), 12.0, false, type == "Button"))
		result.set_stylebox("focus", type, _shape(style_id, Color.TRANSPARENT, p.focus, 12.0, true))
		if style_id == "ticket":
			result.set_stylebox("normal", type, _ticket_button_style(false, overrides))
			result.set_stylebox("hover", type, _ticket_button_style(true, overrides))
			result.set_stylebox("pressed", type, _ticket_button_style(true, overrides))
			result.set_stylebox("hover_pressed", type, _ticket_button_style(true, overrides))
			result.set_stylebox("disabled", type, _ticket_button_style(false, overrides, true))
			result.set_stylebox("focus", type, _ticket_button_style(true, overrides))
	if style_id == "vinyl":
		for type in ["Button", "OptionButton", "PreparationOption"]:
			var active_fill := Color(p.panel.lerp(p.select, 0.42), p.select.a)
			result.set_stylebox("normal", type, _vinyl_pause_box(p.panel, p.accent, 12.0))
			result.set_stylebox("hover", type, _vinyl_pause_box(active_fill, p.accent, 12.0, true))
			result.set_stylebox("pressed", type, _vinyl_pause_box(active_fill.darkened(0.08), p.accent, 12.0, true))
			result.set_stylebox("hover_pressed", type, result.get_stylebox("pressed", type))
			result.set_stylebox("disabled", type, _vinyl_pause_box(Color(p.panel, 0.55), p.accent, 12.0))
			result.set_stylebox("focus", type, _vinyl_pause_box(Color.TRANSPARENT, p.accent, 12.0, true))
	# The curved record silhouette belongs only to the home menu. Every other
	# page uses the same square metal surface as the approved pause panel.
	if style_id == "vinyl":
		result.set_type_variation("HomeButton", "Button")
		# Home paints each active slice in the shared circle's coordinate
		# system. A per-button box cannot preserve those concentric edges.
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			var empty := StyleBoxEmpty.new()
			empty.set_content_margin_all(12.0)
			result.set_stylebox(state, "HomeButton", empty)
	elif style_id == "external":
		result.set_type_variation("HomeButton", "Button")
	elif style_id == "staff":
		result.set_type_variation("HomeButton", "Button")
		var selected_ink: Color = p.ink if overrides.get("ink") is Color else (p.focus if overrides.get("accent") is Color else Color("fff2b3"))
		for state in ["font_focus_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			result.set_color(state, "HomeButton", selected_ink)
	result.set_icon("arrow", "OptionButton", _make_arrow(p.accent))
	result.set_constant("modulate_arrow", "OptionButton", 0)
	# The two preparation selectors need room inside their existing frames:
	# ticket perforations on the left and the inset notch on the right.
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var source_state: String = "pressed" if state == "hover_pressed" and not result.has_stylebox(state, "PreparationOption") else state
		var option_box := result.get_stylebox(source_state, "PreparationOption")
		option_box.set_content_margin(SIDE_LEFT, 44.0 if style_id == "ticket" else 20.0)
		option_box.set_content_margin(SIDE_RIGHT, 32.0 if style_id == "ticket" else 20.0)
		result.set_stylebox(state, "PreparationOption", option_box)
	result.set_constant("arrow_margin", "PreparationOption", 32 if style_id == "ticket" else 16)
	result.set_constant("h_separation", "PreparationOption", 12)
	for state in ["font_color", "font_pressed_color", "font_focus_color"]:
		result.set_color(state, "CheckBox", p.ink)
	for state in ["font_hover_color", "font_hover_pressed_color"]:
		result.set_color(state, "CheckBox", p.focus)
	result.set_color("font_disabled_color", "CheckBox", p.disabled)
	result.set_color("checkbox_checked_color", "CheckBox", Color.WHITE)
	result.set_color("checkbox_unchecked_color", "CheckBox", Color.WHITE)
	result.set_icon("checked", "CheckBox", _make_checkbox(true, p.accent))
	result.set_icon("unchecked", "CheckBox", _make_checkbox(false, p.accent))
	result.set_icon("checked_disabled", "CheckBox", _make_checkbox(true, p.disabled))
	result.set_icon("unchecked_disabled", "CheckBox", _make_checkbox(false, p.disabled))
	var checkbox_background := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		result.set_stylebox(state, "CheckBox", checkbox_background)
	var checkbox_focus := CheckBoxFocus.new()
	checkbox_focus.color = p.focus
	result.set_stylebox("focus", "CheckBox", checkbox_focus)
	result.set_type_variation("MonitorCheckBox", "CheckBox")
	result.set_stylebox("focus", "MonitorCheckBox", checkbox_background)
	result.set_type_variation("FocusedMonitorCheckBox", "MonitorCheckBox")
	result.set_icon("checked", "FocusedMonitorCheckBox", _make_checkbox(true, p.focus, 2.5))
	result.set_icon("unchecked", "FocusedMonitorCheckBox", _make_checkbox(false, p.focus, 2.5))
	result.set_color("font_uneditable_color", "LineEdit", p.disabled)
	result.set_stylebox("normal", "LineEdit", _flat(p.panel, p.line))
	result.set_stylebox("read_only", "LineEdit", _flat(Color(p.panel, 0.6), p.line))
	result.set_stylebox("focus", "LineEdit", _flat(Color.TRANSPARENT, p.focus))
	result.set_stylebox("panel", "PanelContainer", panel_style(style_id, overrides))
	result.set_type_variation("ScoreReadingBackground", "PanelContainer")
	var reading_surface := StyleBoxFlat.new()
	reading_surface.bg_color = Color(p.panel, 1.0)
	result.set_stylebox("panel", "ScoreReadingBackground", reading_surface)
	result.set_stylebox("panel", "PopupMenu", _flat(p.panel, p.line, 10.0))
	result.set_color("font_color", "PopupMenu", p.ink)
	result.set_color("font_hover_color", "PopupMenu", p.ink)
	result.set_color("font_disabled_color", "PopupMenu", p.disabled)
	result.set_stylebox("hover", "PopupMenu", _flat(p.select, p.accent, 6.0))
	result.set_constant("v_separation", "PopupMenu", 12)
	result.set_constant("separation", "VBoxContainer", 10)
	result.set_constant("separation", "HBoxContainer", 14)
	result.set_stylebox("background", "ProgressBar", _flat(Color(p.line, 0.22), Color.TRANSPARENT, 0.0, 2))
	result.set_stylebox("fill", "ProgressBar", _flat(p.accent, Color.TRANSPARENT, 0.0, 2))
	for rail in [["slider", Color(p.line, 0.35)], ["grabber_area", p.accent], ["grabber_area_highlight", p.focus]]:
		var style := _flat(rail[1], Color.TRANSPARENT, 0.0, 2)
		# HSlider draws its rail at the StyleBox minimum height. Zero margins
		# made volume sliders show only their thumb, with no visible scale.
		style.content_margin_top = 2
		style.content_margin_bottom = 2
		result.set_stylebox(rail[0], "HSlider", style)
	if style_id == "vinyl":
		result.set_stylebox("normal", "LineEdit", _vinyl_pause_box(p.panel, p.accent, 8.0))
		result.set_stylebox("read_only", "LineEdit", _vinyl_pause_box(Color(p.panel, 0.6), p.accent, 8.0))
		result.set_stylebox("focus", "LineEdit", _vinyl_pause_box(Color.TRANSPARENT, p.accent, 8.0, true))
		result.set_stylebox("panel", "PopupMenu", _vinyl_pause_box(p.panel, p.accent, 12.0, false, true))
		result.set_stylebox("hover", "PopupMenu", _vinyl_pause_box(p.select, p.accent, 6.0, true))
	var tab_panel := StyleBoxEmpty.new()
	tab_panel.set_content_margin(SIDE_LEFT, 16)
	tab_panel.set_content_margin(SIDE_RIGHT, 16)
	tab_panel.set_content_margin(SIDE_TOP, 10)
	tab_panel.set_content_margin(SIDE_BOTTOM, 10)
	result.set_stylebox("panel", "TabContainer", tab_panel)
	var tab_selected := StyleBoxFlat.new()
	tab_selected.bg_color = Color.TRANSPARENT
	tab_selected.border_width_top = 2
	tab_selected.border_color = p.accent
	tab_selected.set_content_margin_all(10.0)
	var tab_unselected := StyleBoxEmpty.new()
	tab_unselected.set_content_margin_all(10.0)
	var tab_hovered := StyleBoxFlat.new()
	tab_hovered.bg_color = Color.TRANSPARENT
	tab_hovered.border_width_top = 2
	tab_hovered.border_color = p.accent
	tab_hovered.set_content_margin_all(10.0)
	# TabContainer and the color picker resolve tab faces by container type.
	for type in ["TabBar", "TabContainer"]:
		result.set_stylebox("tab_selected", type, tab_selected)
		result.set_stylebox("tab_unselected", type, tab_unselected)
		result.set_stylebox("tab_hovered", type, tab_hovered)
		result.set_stylebox("tab_disabled", type, tab_unselected)
		result.set_stylebox("tab_focus", type, tab_hovered)
		result.set_color("font_selected_color", type, p.accent)
		result.set_color("font_unselected_color", type, p.muted)
		result.set_color("font_hovered_color", type, p.accent)
		result.set_color("font_disabled_color", type, p.disabled)
	result.set_type_variation("PauseButton", "Button")
	if style_id == "vinyl":
		# The record motif belongs to the home menu. Pause controls use a
		# rectangular metal surface and retain the regular action-button spacing.
		var active_fill := Color(p.panel.lerp(p.select, 0.42), p.select.a)
		result.set_stylebox("normal", "PauseButton", _vinyl_pause_box(p.panel, p.accent, 12.0))
		result.set_stylebox("hover", "PauseButton", _vinyl_pause_box(active_fill, p.accent, 12.0, true))
		result.set_stylebox("pressed", "PauseButton", _vinyl_pause_box(active_fill.darkened(0.08), p.accent, 12.0, true))
		result.set_stylebox("hover_pressed", "PauseButton", result.get_stylebox("pressed", "PauseButton"))
		result.set_stylebox("disabled", "PauseButton", _vinyl_pause_box(Color(p.panel, 0.55), p.accent, 12.0))
		result.set_stylebox("focus", "PauseButton", _vinyl_pause_box(Color.TRANSPARENT, p.accent, 12.0, true))
	# Rectangular settings-specific variations keep page layout independent of
	# the ticket, record or open-staff shapes used everywhere else.
	result.set_type_variation("SettingsPanel", "PanelContainer")
	result.set_stylebox("panel", "SettingsPanel", settings_panel_style(style_id, overrides))
	var settings_fill: Color = p.panel
	var settings_active: Color = p.select
	if style_id == "staff" and not overrides.get("panel") is Color:
		settings_fill = Color(0.035, 0.03, 0.03, 0.88)
		settings_active = Color(0.12, 0.09, 0.07, 0.92)
	for variant in ["SettingsButton", "SettingsOption"]:
		result.set_type_variation(variant, "Button" if variant == "SettingsButton" else "OptionButton")
		result.set_stylebox("normal", variant, _settings_box(style_id, settings_fill, p.line, 10.0))
		result.set_stylebox("hover", variant, _settings_box(style_id, settings_active, p.accent, 10.0, true))
		result.set_stylebox("pressed", variant, _settings_box(style_id, settings_active.lightened(0.12), p.focus, 10.0, true))
		result.set_stylebox("hover_pressed", variant, _settings_box(style_id, settings_active.lightened(0.08), p.focus, 10.0, true))
		result.set_stylebox("disabled", variant, _settings_box(style_id, Color(settings_fill, 0.55), Color(p.line, 0.25), 10.0))
		result.set_stylebox("focus", variant, _settings_box(style_id, Color.TRANSPARENT, p.focus, 10.0, true))
	result.set_type_variation("SettingsCheckBox", "CheckBox")
	result.set_type_variation("SettingsLineEdit", "LineEdit")
	result.set_stylebox("normal", "SettingsLineEdit", _settings_box(style_id, settings_fill, p.line, 8.0))
	var inspector_frame := result.get_stylebox("normal", "SettingsLineEdit")
	if style_id == "ticket":
		inspector_frame = _settings_box(style_id, settings_fill, p.line, 8.0, false, true)
	result.set_stylebox("panel", "EffectsInspector", inspector_frame)
	result.set_stylebox("read_only", "SettingsLineEdit", _settings_box(style_id, Color(settings_fill, 0.6), p.line, 8.0))
	result.set_stylebox("focus", "SettingsLineEdit", _settings_box(style_id, Color.TRANSPARENT, p.focus, 8.0, true))
	# Every back/home control shares these authored resources across pages.
	# StateFeedback reads Theme directly rather than Control's variation lookup.
	var navigation_base := "SettingsButton" if style_id == "vinyl" else "Button"
	result.set_type_variation("NavigationButton", navigation_base)
	for state in result.get_stylebox_list(navigation_base):
		result.set_stylebox(state, "NavigationButton", result.get_stylebox(state, navigation_base))
	_add_tooltips(result, style_id, p)
	if style_id == "vinyl": _apply_vinyl_outlines(result, overrides)
	if style_id in RehearsalStyle.IDS: _add_rehearsal_controls(result, style_id, p, overrides)
	_add_song_search_field(result, p.muted, p.ink, p.focus)
	_add_preparation_mode_option(result, 42 if style_id == "ticket" else 16)
	_add_score_preview_track_style(result)
	_add_score_editor_controls(result, p)
	_add_windows(result, p)
	_add_action_icons(result, p)
	_add_input_states(result, p)
	_add_switches(result, p)
	_add_menu_states(result)
	_add_scroll_controls(result, p)
	result.set_type_variation("OnboardingPrimary", "SettingsButton")
	var primary_fill := Color(p.accent, 1.0)
	var light_fill := primary_fill.srgb_to_linear().get_luminance() >= 0.27
	var primary_ink := Color("181617") if light_fill else Color("fff7ec")
	var primary_states := {"normal": primary_fill,
		"hover": primary_fill.lightened(0.13) if light_fill else primary_fill.darkened(0.14),
		"pressed": primary_fill.lightened(0.23) if light_fill else primary_fill.darkened(0.28)}
	for state: String in primary_states:
		var fill: Color = primary_states[state]
		var box := _rehearsal_box(style_id, fill, p.focus, 12.0, true, style_id == "pedalboard") \
			if style_id in RehearsalStyle.IDS else _settings_box(style_id, fill, p.focus, 12.0, true)
		result.set_stylebox(state, "OnboardingPrimary", box)
	result.set_stylebox("disabled", "OnboardingPrimary", result.get_stylebox("disabled", "SettingsButton"))
	for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		result.set_color(state, "OnboardingPrimary", primary_ink)
	return result


static func _add_tooltips(theme: Theme, style_id: String, p: Dictionary) -> void:
	# Use the same small surface for native hover text and the avatar's live stats.
	# Keep dense pages from showing through the text, even with a transparent UI.
	var fill := Color(p.panel, 0.97)
	var rim := Color(p.accent, 0.78)
	var box: StyleBox
	if style_id == "staff":
		var rails := _flat(fill, rim, 10.0, 0)
		rails.border_width_left = 0
		rails.border_width_right = 0
		rails.border_width_top = 2
		rails.border_width_bottom = 2
		box = rails
	elif style_id == "laminated":
		box = RehearsalStyle.settings_glass_panel(p.panel, p.line, p.ink)
		box.backing.a = 0.96
		box.set_content_margin_all(10.0)
	else:
		box = _shape(style_id, fill, rim, 10.0, false, style_id == "ticket")
	box.content_margin_left = 28.0 if style_id == "ticket" else 15.0
	box.content_margin_right = 20.0 if style_id == "ticket" else 15.0
	theme.set_type_variation("TooltipPanel", "PopupPanel")
	theme.set_type_variation("HoverPreview", "PanelContainer")
	theme.set_stylebox("panel", "TooltipPanel", box)
	theme.set_stylebox("panel", "HoverPreview", box)
	theme.set_type_variation("TooltipLabel", "Label")
	theme.set_color("font_color", "TooltipLabel", p.ink)
	theme.set_color("font_shadow_color", "TooltipLabel", Color.TRANSPARENT)
	theme.set_constant("line_spacing", "TooltipLabel", 4)


## Compact tools use a centered glyph. A full ticket's stub or an asymmetric
## metal plate would move the mark off center at this size.
static func _add_action_icons(theme: Theme, p: Dictionary) -> void:
	theme.set_type_variation("ActionIcon", "Button")
	theme.set_type_variation("TransportIcon", "Button")
	var bare := StyleBoxEmpty.new()
	var ink: Color = p.ink
	var accent := _control_accent(p)
	for state: String in ["normal", "hover", "focus", "pressed", "hover_pressed", "disabled"]:
		var pressed := state in ["pressed", "hover_pressed"]
		var active := pressed or state in ["hover", "focus"]
		var box := _flat(Color(accent, (0.24 if pressed else 0.13) if active else 0.0),
			Color(accent, 0.66 if active else 0.0), 4.0, 4)
		theme.set_stylebox(state, "ActionIcon", box)
		theme.set_color("icon_" + state + "_color", "ActionIcon",
			p.disabled if state == "disabled" else (accent if active else ink))
		# The transport keeps its full hit area, with feedback on the glyph only.
		theme.set_stylebox(state, "TransportIcon", bare)
		var tint := accent if active else ink
		if state == "focus": tint = ink.lerp(accent, 0.4)
		if pressed: tint = Color(accent, 0.65)
		if state == "disabled": tint = Color(ink, 0.35)
		theme.set_color("icon_" + state + "_color", "TransportIcon", tint)
		var font_key := "font_color" if state == "normal" else "font_" + state + "_color"
		for type in ["NavigationButton", "SettingsButton", "ScoreEditorButton"]:
			var base := "Button" if type == "NavigationButton" or not theme.has_color(font_key, "SettingsButton") else "SettingsButton"
			theme.set_color("icon_" + state + "_color", type, theme.get_color(font_key, base))


# Keep the theme's actual drawing object. Duplicating a scripted StyleBox drops
# its runtime colours, textures and selection flags, making all its states identical.
class ControlFrame extends StyleBox:
	var face: StyleBox
	var outline: StyleBox

	func _draw(canvas: RID, rect: Rect2) -> void:
		face.draw(canvas, rect)
		if outline != null: outline.draw(canvas, rect)


class SongSearchFrame extends ControlFrame:
	const MAGNIFIER := preload("res://assets/ui/search-magnifier.svg")
	const ICON_INSET := 6.0
	const LABEL_GAP := 8.0

	var icon_color: Color

	func _draw(canvas: RID, rect: Rect2) -> void:
		super._draw(canvas, rect)
		var icon_x := rect.position.x + face.get_content_margin(SIDE_LEFT) + ICON_INSET
		var icon_y := rect.get_center().y - MAGNIFIER.get_height() * 0.5
		MAGNIFIER.draw(canvas, Vector2(icon_x, icon_y), icon_color)

	func wrap(style: StyleBox, color: Color) -> void:
		face = style
		icon_color = color
		for side in [SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			set_content_margin(side, face.get_content_margin(side))
		set_content_margin(SIDE_LEFT, face.get_content_margin(SIDE_LEFT) + ICON_INSET + MAGNIFIER.get_width() + LABEL_GAP)


static func _add_song_search_field(theme: Theme, muted: Color, ink: Color, focus: Color) -> void:
	const FIELD := &"SongSearchField"
	const BASE := &"SettingsLineEdit"
	theme.set_type_variation(FIELD, BASE)
	for state in [&"normal", &"read_only"]:
		var frame := SongSearchFrame.new()
		frame.wrap(theme.get_stylebox(state, BASE), muted)
		theme.set_stylebox(state, FIELD, frame)
	theme.set_color("clear_button_color", FIELD, ink)
	theme.set_color("clear_button_color_pressed", FIELD, focus)


static func _add_preparation_mode_option(theme: Theme, edge_inset: int) -> void:
	const MODE := &"PreparationModeOption"
	const BASE := &"PreparationOption"
	theme.set_type_variation(MODE, BASE)
	theme.set_constant("arrow_margin", MODE, edge_inset)
	for state: StringName in theme.get_stylebox_list(BASE):
		var frame := ControlFrame.new()
		frame.face = theme.get_stylebox(state, BASE)
		frame.set_content_margin(SIDE_LEFT, edge_inset + 30.0 + 10.0)
		frame.set_content_margin(SIDE_RIGHT, edge_inset)
		for side in [SIDE_TOP, SIDE_BOTTOM]:
			frame.set_content_margin(side, frame.face.get_content_margin(side))
		theme.set_stylebox(state, MODE, frame)


static func _add_score_preview_track_style(theme: Theme) -> void:
	const TRACK := &"PreparationOption"
	const COMPACT := &"ScorePreviewTrack"
	theme.set_type_variation(COMPACT, TRACK)
	for state: StringName in theme.get_stylebox_list(TRACK):
		var box := ControlFrame.new()
		box.face = theme.get_stylebox(state, TRACK)
		var toolbar_button := theme.get_stylebox(state, &"SettingsButton")
		for side in [SIDE_LEFT, SIDE_RIGHT]:
			box.set_content_margin(side, box.face.get_content_margin(side))
		for side in [SIDE_TOP, SIDE_BOTTOM]:
			box.set_content_margin(side, toolbar_button.get_content_margin(side))
		theme.set_stylebox(state, COMPACT, box)


static func _add_score_editor_controls(theme: Theme, colors: Dictionary) -> void:
	var hover_ring := _flat(Color.TRANSPARENT, Color(colors.accent, 0.95), 0, 2)
	hover_ring.draw_center = false
	hover_ring.set_border_width_all(2)
	var bases := {"ScoreEditorButton": "SettingsButton", "ScoreEditorOption": "SettingsOption",
		"ScoreEditorField": "SettingsLineEdit"}
	for variant: String in bases:
		var base: String = bases[variant]
		theme.set_type_variation(variant, base)
		for state: StringName in theme.get_stylebox_list(base):
			var box := ControlFrame.new()
			box.face = theme.get_stylebox(state, base)
			# Some themes share the same face for a selected toggle under the pointer.
			if state == &"hover_pressed": box.outline = hover_ring
			box.set_content_margin(SIDE_TOP, 4.0)
			box.set_content_margin(SIDE_BOTTOM, 4.0)
			box.set_content_margin(SIDE_LEFT, 8.0)
			box.set_content_margin(SIDE_RIGHT, 8.0)
			theme.set_stylebox(state, variant, box)
	theme.set_stylebox("hover_outline", "ScoreEditorField", hover_ring)
	theme.set_constant("caret_width", "ScoreEditorField", 2)
	theme.set_color("caret_color", "ScoreEditorField", colors.ink)
	theme.set_type_variation("ScoreEditorCheck", "CheckBox")
	for state in ["hover", "hover_pressed", "focus"]:
		theme.set_stylebox(state, "ScoreEditorCheck", hover_ring)
	theme.set_type_variation("ScoreEditorSpin", "SpinBox")
	for side in ["up", "down"]:
		theme.set_stylebox(side + "_background_hovered", "ScoreEditorSpin", hover_ring)
		theme.set_stylebox(side + "_background_pressed", "ScoreEditorSpin", _flat(Color(colors.accent, 0.26), colors.accent, 0))


static func _add_windows(theme: Theme, colors: Dictionary) -> void:
	# The window decoration and the dialog contents are separate Godot types.
	# Keep both opaque so the page below cannot show through a second layer.
	const TITLE_HEIGHT := 36
	var paper := Color(colors.panel, 1.0)
	var body := _flat(paper, colors.line, 16.0)
	theme.set_stylebox("panel", "AcceptDialog", body)
	theme.set_type_variation("ScoreEditorConfirmation", "ConfirmationDialog")
	theme.set_stylebox("panel", "ScoreEditorConfirmation", body)
	theme.set_stylebox("panel", "PopupPanel", _flat(paper, colors.line, 8.0))
	var frame := _flat(paper.lerp(colors.ink, 0.06), colors.line, 1.0)
	frame.set_expand_margin(SIDE_TOP, TITLE_HEIGHT)
	frame.shadow_color = Color(0, 0, 0, 0.22)
	frame.shadow_size = 8
	frame.shadow_offset = Vector2(0, 3)
	theme.set_constant("title_height", "Window", TITLE_HEIGHT)
	theme.set_constant("close_h_offset", "Window", 28)
	theme.set_constant("close_v_offset", "Window", 26)
	theme.set_color("title_color", "Window", colors.ink)
	theme.set_font_size("title_font_size", "Window", 18)
	for border: String in ["embedded_border", "embedded_unfocused_border"]:
		theme.set_stylebox(border, "Window", frame)
	const CROSS := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path d="M3 3l10 10M13 3L3 13" stroke="#%s" stroke-width="1.8" stroke-linecap="round"/></svg>'
	theme.set_icon("close", "Window", _icon(CROSS % colors.ink.to_html(false)))
	theme.set_icon("close_pressed", "Window", _icon(CROSS % colors.accent.to_html(false)))


static func _control_accent(p: Dictionary) -> Color:
	var accent: Color = p.accent
	if absf(accent.get_luminance() - Color(p.panel).get_luminance()) < 0.24:
		return accent.lerp(p.ink, 0.72)
	return accent


static func _add_input_states(theme: Theme, p: Dictionary) -> void:
	# The picker uses transparent tabs directly on the window surface.
	theme.set_type_variation("PickerControl", "ActionIcon")
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		theme.set_color(state, "PickerControl", p.ink)
	for state in ["normal", "focus", "read_only"]:
		var face := ControlFrame.new()
		face.face = theme.get_stylebox(state, "SettingsLineEdit")
		face.set_content_margin_all(4.0)
		theme.set_stylebox(state, "TextEdit", face)
	for type in ["LineEdit", "TextEdit"]:
		theme.set_color("font_color", type, p.ink)
		theme.set_color("font_placeholder_color", type, p.muted)
		theme.set_color("font_selected_color", type, p.ink)
		theme.set_color("selection_color", type, Color(p.accent, 0.35))
		theme.set_color("caret_color", type, p.accent)
	theme.set_color("font_readonly_color", "TextEdit", p.disabled)
	theme.set_color("default_color", "RichTextLabel", p.ink)
	theme.set_color("selection_color", "RichTextLabel", Color(p.accent, 0.35))
	theme.set_color("font_selected_color", "RichTextLabel", p.ink)
	theme.set_color("font_color", "LinkButton", p.ink)
	for state in ["font_hover_color", "font_pressed_color", "font_focus_color"]:
		theme.set_color(state, "LinkButton", p.accent)
	theme.set_color("clear_button_color", "LineEdit", p.muted)
	theme.set_color("clear_button_color_pressed", "LineEdit", p.accent)
	for side in ["up", "down"]:
		theme.set_color(side + "_icon_modulate", "SpinBox", p.ink)
		theme.set_color(side + "_hover_icon_modulate", "SpinBox", p.ink)
		theme.set_color(side + "_pressed_icon_modulate", "SpinBox", p.ink)
		theme.set_color(side + "_disabled_icon_modulate", "SpinBox", p.disabled)
		theme.set_stylebox(side + "_background_hovered", "SpinBox", _flat(Color(p.accent, 0.16), p.line, 4))
		theme.set_stylebox(side + "_background_pressed", "SpinBox", _flat(Color(p.accent, 0.28), p.accent, 4))


static func _add_switches(theme: Theme, p: Dictionary) -> void:
	# Retain the effects chain's 32 x 16 footprint and knob position when disabled.
	const SWITCH := '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="16"><rect width="32" height="16" rx="8" fill="#%s"/><circle cx="%d" cy="8" r="6" fill="#%s"/></svg>'
	var switch_face := StyleBoxEmpty.new()
	switch_face.set_content_margin_all(4)
	switch_face.set_content_margin(SIDE_LEFT, 6)
	switch_face.set_content_margin(SIDE_RIGHT, 6)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		theme.set_stylebox(state, "CheckButton", switch_face)
	for state in ["checked", "unchecked", "checked_disabled", "unchecked_disabled"]:
		var checked: bool = state.begins_with("checked")
		var track: Color = _control_accent(p) if checked else Color(p.panel).lerp(p.ink, 0.42)
		if state.ends_with("disabled"): track = Color(p.panel).lerp(track, 0.38)
		var knob := "191919" if track.get_luminance() > 0.52 else "ffffff"
		theme.set_icon(state, "CheckButton", _icon(SWITCH % [track.to_html(false), 24 if checked else 8, knob]))
	theme.set_stylebox("focus", "CheckButton", theme.get_stylebox("focus", "CheckBox"))
	for color in ["font_color", "font_focus_color", "font_pressed_color"]:
		theme.set_color(color, "CheckButton", p.ink)
	for color in ["font_hover_color", "font_hover_pressed_color"]:
		theme.set_color(color, "CheckButton", _control_accent(p))
	theme.set_color("font_disabled_color", "CheckButton", p.disabled)


static func _add_menu_states(theme: Theme) -> void:
	# Some menus (notably wayfinding) use the opposite contrast to the page.
	var ink := theme.get_color("font_color", "PopupMenu")
	theme.set_color("font_accelerator_color", "PopupMenu", Color(ink, 0.8))
	theme.set_color("font_separator_color", "PopupMenu", Color(ink, 0.8))
	var rule := StyleBoxLine.new()
	rule.color = Color(ink, 0.26)
	for state in ["separator", "labeled_separator_left", "labeled_separator_right"]:
		theme.set_stylebox(state, "PopupMenu", rule)
	const CHEVRON := '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="16"><path d="%s" stroke="#%s" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" fill="none"/></svg>'
	theme.set_icon("submenu", "PopupMenu", _icon(CHEVRON % ["M4 4l4 4-4 4", ink.to_html(false)]))
	theme.set_icon("submenu_mirrored", "PopupMenu", _icon(CHEVRON % ["M8 4L4 8l4 4", ink.to_html(false)]))
	const RADIO := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><circle cx="8" cy="8" r="6" fill="none" stroke="#%s" stroke-width="1.5"/><circle cx="8" cy="8" r="3.5" fill="%s"/></svg>'
	for state in ["checked", "unchecked", "checked_disabled", "unchecked_disabled"]:
		var color := ink if not state.ends_with("disabled") else theme.get_color("font_disabled_color", "PopupMenu")
		var fill := "#" + color.to_html(false) if state.begins_with("checked") else "none"
		theme.set_icon("radio_" + state, "PopupMenu", _icon(RADIO % [color.to_html(false), fill]))
		theme.set_icon(state, "PopupMenu", theme.get_icon(state, "CheckBox"))


static func _add_scroll_controls(theme: Theme, p: Dictionary) -> void:
	# TransientScrollbars controls visibility. Preserve Godot's scroll and hit
	# dimensions so coloring a bar never changes a list's available width.
	var handle := _control_accent(p)
	for type in ["HScrollBar", "VScrollBar"]:
		var rail := _flat(Color(p.ink, 0.08), Color.TRANSPARENT, 0, 4)
		var horizontal: bool = type == "HScrollBar"
		rail.set_content_margin(SIDE_TOP if horizontal else SIDE_LEFT, 4)
		rail.set_content_margin(SIDE_BOTTOM if horizontal else SIDE_RIGHT, 4)
		theme.set_stylebox("scroll", type, rail)
		theme.set_stylebox("scroll_focus", type, rail)
		theme.set_stylebox("grabber", type, _flat(Color(handle, 0.66), Color.TRANSPARENT, 4, 4))
		theme.set_stylebox("grabber_highlight", type, _flat(handle, Color.TRANSPARENT, 4, 4))
		theme.set_stylebox("grabber_pressed", type, _flat(handle.lerp(p.ink, 0.28), Color.TRANSPARENT, 4, 4))
	for type in ["HSeparator", "VSeparator"]:
		var rule := StyleBoxLine.new()
		rule.vertical = type == "VSeparator"
		rule.color = Color(p.ink, 0.29)
		theme.set_stylebox("separator", type, rule)
	const THUMB := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><circle cx="8" cy="8" r="7" stroke="#%s" fill="#%s"/></svg>'
	for state in ["grabber", "grabber_highlight", "grabber_disabled"]:
		var fill: Color = p.disabled if state == "grabber_disabled" else (p.ink if state == "grabber_highlight" else handle)
		theme.set_icon(state, "HSlider", _icon(THUMB % [p.panel.to_html(false), fill.to_html(false)]))
