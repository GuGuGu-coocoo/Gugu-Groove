extends RefCounted
## Material colors and scalable surfaces for the four rehearsal studio styles.

const IDS := ["pedalboard", "clipboard", "laminated", "wayfinding"]


static func palette(id: String) -> Dictionary:
	match id:
		"pedalboard":
			return {
				"background": Color("eee3d1"), "panel": Color("d2c7ba"),
				"ink": Color("28251c"), "muted": Color("544b3f"),
				"accent": Color("1e6070"), "line": Color("756f65"), "disabled": Color("665e53"),
				"select": Color("124e5b"), "focus": Color("f5e9d5")
			}
		"clipboard":
			return {
				"background": Color("f8f3ed"), "panel": Color("f3eee7"),
				"ink": Color("181e15"), "muted": Color("4f5548"),
				"accent": Color("3d5a39"), "line": Color("8c8b7e"), "disabled": Color("73796b"),
				"select": Color("d9e2cd"), "focus": Color("537448")
			}
		"laminated":
			return {
				"background": Color("f8eee3"), "panel": Color("bccac54d"),
				"ink": Color("0e1d19"), "muted": Color("263d36"),
				"accent": Color("84cfc3"), "line": Color("b2cdc9"), "disabled": Color("526760"),
				"select": Color("8bd5c88a"), "focus": Color("e0fff7")
			}
		_:
			return {
				"background": Color("efe0ca"), "panel": Color("e9ddcb"),
				"ink": Color("222323"), "muted": Color("51453b"),
				"accent": Color("a74c2e"), "line": Color("9f6952"), "disabled": Color("695d54"),
				"select": Color("e4c1ab"), "focus": Color("e6a787")
			}


static func colors_for_home(id: String, colors: Dictionary, overrides: Dictionary) -> Dictionary:
	var panel: Color = colors.panel
	var selected: Color = colors.select
	var line: Color = colors.line
	var selected_ink := ink_for_home(id, colors, overrides)
	if id == "pedalboard":
		panel = overrides.get("panel", Color("dcd1c4"))
		line = overrides.get("accent", Color("f1e7d7"))
		selected_ink = overrides.get("ink", Color("f5e4c4"))
	elif id == "wayfinding":
		panel = overrides.get("panel", Color("3b3a38"))
		selected = overrides.get("accent", Color("af4f2d"))
	return {"panel_surface": panel, "selected_surface": selected, "selected_ink": selected_ink,
		"accent": colors.accent, "line": line}


static func ink_for_home(id: String, colors: Dictionary, overrides: Dictionary) -> Color:
	if id == "wayfinding":
		return overrides.get("ink", Color("f5e8d1"))
	return colors.ink


static func surface(id: String, fill: Color, line: Color, margin: float, selected := false, panel := false, inset := false) -> StyleBox:
	var box := Surface.new()
	box.style_id = id
	box.fill = fill
	box.outline = line
	box.selected = selected
	box.panel = panel
	box.inset = inset
	box.outline_width = 1.8 if selected else 1.0
	box.set_content_margin_all(margin)
	if panel:
		if id == "pedalboard": box.content_margin_top += 14.0
		if id == "clipboard": box.content_margin_top += 22.0
	return box


static func settings_glass_color(tint: Color, ink: Color) -> Color:
	var neutral := Color("edf4ef") if ink.get_luminance() < 0.45 else Color("152623")
	return neutral.lerp(tint, 0.20)


static func settings_glass_panel(tint: Color, line: Color, ink: Color) -> StyleBox:
	var face := Color(tint, clampf(tint.a * 0.68, 0.10, 0.34))
	var pane := surface("laminated", face, line, 18.0, false, true) as Surface
	pane.backing = Color(settings_glass_color(tint, ink), 0.67)
	return pane


class Surface extends StyleBox:
	const CLIP_TEXTURE_PATH := "res://assets/ui/rehearsal/clipboard_clip_detail.png"
	static var _material_grains: Dictionary[String, CanvasTexture] = {}
	static var _clip_texture: Texture2D

	var style_id := ""
	var fill := Color.TRANSPARENT
	var outline := Color.TRANSPARENT
	var outline_width := 1.0
	var selected := false
	var panel := false
	var inset := false
	var backing := Color.TRANSPARENT

	static func draw_material_grain(canvas: RID, points: PackedVector2Array, origin: Vector2,
			opacity: float, material_id: String) -> void:
		if not _material_grains.has(material_id):
			var path := "res://assets/ui/rehearsal/grain_%s.png" % material_id
			if not ResourceLoader.exists(path): return
			var grain := CanvasTexture.new()
			grain.diffuse_texture = load(path)
			grain.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			grain.texture_repeat = CanvasItem.TEXTURE_REPEAT_MIRROR
			_material_grains[material_id] = grain
		var texture := _material_grains[material_id]
		var uv := PackedVector2Array()
		for point in points: uv.append((point - origin) / texture.diffuse_texture.get_size())
		RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([Color(1, 1, 1, opacity)]), uv, texture.get_rid())


	static func _draw_clip(canvas: RID, rect: Rect2) -> void:
		if _clip_texture == null and ResourceLoader.exists(CLIP_TEXTURE_PATH):
			_clip_texture = load(CLIP_TEXTURE_PATH)
		if _clip_texture != null:
			var clip_size := _clip_texture.get_size()
			var height := clampf(rect.size.y * 0.16, 29.0, 47.0)
			var scale := minf(0.72, minf(height / clip_size.y, rect.size.x * 0.27 / clip_size.x))
			var extent := clip_size * scale
			# Position the lower jaw on the sheet edge, with room for the tab row above.
			var top := rect.position.y + maxf(-6.0, 14.0 - extent.y * 0.71)
			var clip := Rect2(Vector2(rect.get_center().x - extent.x * 0.5, top), extent)
			RenderingServer.canvas_item_add_texture_rect(canvas, clip, _clip_texture.get_rid())
			return
		# Low-profile spring clip remains visible even before texture import.
		var center := Vector2(rect.get_center().x, rect.position.y + 17.0)
		RenderingServer.canvas_item_add_rect(canvas, Rect2(center + Vector2(-8.0, -12.0), Vector2(16, 18)), Color("46443d"))
		RenderingServer.canvas_item_add_rect(canvas, Rect2(center + Vector2(-32.0, 2.0), Vector2(64, 8)), Color("38372f"))
		RenderingServer.canvas_item_add_line(canvas, center + Vector2(-30.0, 2.0), center + Vector2(30.0, 2.0), Color("938d81"), 1.0, true)


	static func _rolled_corners(vertices: PackedVector2Array, radius: float) -> PackedVector2Array:
		var shape := PackedVector2Array()
		for index in range(vertices.size()):
			var center := vertices[index]
			var from := vertices[posmod(index - 1, vertices.size())]
			var to := vertices[(index + 1) % vertices.size()]
			var radius_here := minf(radius, minf(center.distance_to(from), center.distance_to(to)) * 0.42)
			var a := center.move_toward(from, radius_here)
			var b := center.move_toward(to, radius_here)
			for step in range(5):
				var t := float(step) / 4.0
				shape.append(a.lerp(center, t).lerp(center.lerp(b, t), t))
		return shape

	func _shape(rect: Rect2) -> PackedVector2Array:
		var first := rect.position
		var last := rect.end
		var chamfer := minf(rect.size.x * 0.12, rect.size.y * 0.29)
		if inset:
			var corners := PackedVector2Array([first, Vector2(last.x, first.y), last, Vector2(first.x, last.y)])
			return _rolled_corners(corners, 4.0 if style_id == "clipboard" else 8.0)
		match style_id:
			"laminated":
				if panel:
					var corners := PackedVector2Array([first, Vector2(last.x, first.y), last, Vector2(first.x, last.y)])
					return _rolled_corners(corners, 13.0)
			"pedalboard":
				var step := minf(31.0 if panel else (12.0 if selected else 4.0), rect.size.y * 0.24)
				var shoulder := first.x + rect.size.x * (0.74 if panel else 0.80)
				var corner := shoulder + minf(minf(42.0, maxf(9.0, step * 1.4)), rect.size.x * 0.11)
				var high := first.y if panel else first.y + step
				var low := first.y + step if panel else first.y
				return _rolled_corners(PackedVector2Array([Vector2(first.x, high), Vector2(shoulder, high),
					Vector2(corner, low), Vector2(last.x, low), last, Vector2(first.x, last.y)]),
					12.0 if panel else 6.0)
			"clipboard":
				if panel:
					var cut := minf(35.0, chamfer)
					first.y += 13.0
					return PackedVector2Array([first, Vector2(last.x, first.y), Vector2(last.x, last.y - cut),
						Vector2(last.x - cut, last.y), Vector2(first.x, last.y)])
			"wayfinding":
				var cut := minf(31.0 if panel else 11.0, chamfer)
				if panel:
					return _rolled_corners(PackedVector2Array([first, Vector2(last.x - cut, first.y), Vector2(last.x, first.y + cut),
						last, Vector2(first.x, last.y)]), 13.0)
				return PackedVector2Array([first, Vector2(last.x, first.y), Vector2(last.x, last.y - cut),
					Vector2(last.x - cut, last.y), Vector2(first.x, last.y)])
		return PackedVector2Array([first, Vector2(last.x, first.y), last, Vector2(first.x, last.y)])

	func _draw(canvas: RID, rect: Rect2) -> void:
		if rect.size.x <= 2.0 or rect.size.y <= 2.0: return
		var surface := rect.grow(-0.9)
		if style_id == "laminated" and inset and surface.size.y > 18.0:
			surface = surface.grow_individual(0, -3.0, 0, -3.0)
		var points := _shape(surface)
		if style_id == "laminated":
			_draw_glass(canvas, surface, points)
			return
		if fill.a > 0.0:
			if panel:
				for offset in [5.0, 3.0, 1.0]:
					var shadow := _shape(Rect2(surface.position + Vector2(1.0, offset), surface.size).grow(offset * 0.4))
					RenderingServer.canvas_item_add_polygon(canvas, shadow, PackedColorArray([Color(0.075, 0.067, 0.048, 0.12)]))
				if style_id == "pedalboard":
					var side := _shape(Rect2(surface.position + Vector2(0, 3.2), surface.size))
					RenderingServer.canvas_item_add_polygon(canvas, side, PackedColorArray([Color(fill.darkened(0.49), fill.a)]))
			var colors := PackedColorArray()
			for point in points:
				var height := (point.y - surface.position.y) / surface.size.y
				var highlight := (1.0 - height) * (0.10 if selected else 0.045)
				var shade := fill.lightened(highlight).darkened(height * (0.065 if style_id == "pedalboard" else 0.027))
				colors.append(Color(shade, fill.a))
			RenderingServer.canvas_item_add_polygon(canvas, points, colors)
			draw_material_grain(canvas, points, surface.position, fill.a * (0.50 if inset else 1.0), style_id)
		if outline.a <= 0.0: return
		points.append(points[0])
		RenderingServer.canvas_item_add_polyline(canvas, points, PackedColorArray([outline]), outline_width, true)
		if inset:
			if style_id == "pedalboard" and fill.a > 0.0:
				var inner := _shape(surface.grow(-1.5))
				inner.append(inner[0])
				RenderingServer.canvas_item_add_polyline(canvas, inner, PackedColorArray([Color("fff0d9", fill.a * 0.72)]), 1.25, true)
			return
		if style_id == "clipboard" and panel:
			var paper_edge := PackedColorArray([Color("fffcf7", 0.9), Color("fffdf7", 0.74), Color("fffdf7", 0.25),
					Color("fdf5e8", 0.72), Color("665f52", 0.27), Color("fdf5e8", 0.72)])
			RenderingServer.canvas_item_add_polyline(canvas, points, paper_edge, 1.1, true)
			_draw_clip(canvas, surface)
		if style_id == "pedalboard" or (style_id == "wayfinding" and panel):
			var bevel := PackedColorArray()
			for point in points:
				var t := clampf((point.y - surface.position.y) / surface.size.y, 0.0, 1.0)
				var lip := maxf(1.0 - smoothstep(0.0, 0.23, t), smoothstep(0.88, 1.0, t) * 0.72)
				bevel.append(Color("fff9ef", (0.93 if selected else 0.86) * lip * fill.a))
			RenderingServer.canvas_item_add_polyline(canvas, points, bevel, 2.5 if style_id == "pedalboard" and panel else 1.35, true)
			if style_id == "pedalboard" and minf(surface.size.x, surface.size.y) > 6.0:
				var inner := _shape(surface.grow(-2.6))
				inner.append(inner[0])
				RenderingServer.canvas_item_add_polyline(canvas, inner, PackedColorArray([Color("e9dfcf", 0.58 * fill.a)]), 0.95, true)


	func _draw_glass(canvas: RID, rect: Rect2, points: PackedVector2Array) -> void:
		if backing.a > 0.0 and minf(rect.size.x, rect.size.y) > 10.0:
			var shadow := _shape(Rect2(rect.position + Vector2(0, 4.0), rect.size))
			RenderingServer.canvas_item_add_polygon(canvas, shadow, PackedColorArray([Color(0.04, 0.08, 0.07, 0.16)]))
			# A tinted backing below the clear glass evens out the video under the text.
			var underlay := _shape(rect.grow(-2.1))
			var colors := PackedColorArray()
			for point in underlay:
				var height := (point.y - rect.position.y) / rect.size.y
				colors.append(backing.lightened(0.065 * (1.0 - height)).darkened(0.045 * height))
			RenderingServer.canvas_item_add_polygon(canvas, underlay, colors)
		if fill.a > 0.0:
			var face := PackedColorArray()
			for point in points:
				var uv := (point - rect.position) / rect.size
				var frost := (1.0 - uv.x) * 0.12 + (1.0 - uv.y) * 0.06
				var transmission := 1.0 if inset else lerpf(1.10, 0.63, uv.x)
				face.append(Color(fill.lightened(frost), clampf(fill.a * transmission, 0.0, 1.0)))
			RenderingServer.canvas_item_add_polygon(canvas, points, face)
		if outline.a <= 0.0: return
		var rim := points.duplicate()
		rim.append(rim[0])
		RenderingServer.canvas_item_add_polyline(canvas, rim, PackedColorArray([Color(outline, outline.a * (0.87 if inset else 0.48))]), 1.1, true)
		# Thin cyan / warm / white bands mimic the reflected skylight along the polished edge.
		var tint := outline.lerp(Color("aeffed"), 0.44)
		var white := tint.lerp(Color.WHITE, 0.88)
		var warmth := tint.lerp(Color("ffe4ba"), 0.63)
		var left := rect.position.x + minf(6.0, rect.size.x * 0.12)
		var right := rect.end.x - (left - rect.position.x)
		var thickness := 1.55 if panel else (1.65 if selected else 1.05)
		var strength := outline.a * (0.60 if inset and not selected else 1.0)
		for lower in [false, true]:
			var y := rect.end.y - 0.55 if lower else rect.position.y + 0.45
			var a := Vector2(left, y)
			var b := Vector2(right, y)
			var peak := 0.82 if lower else 0.30
			var lip := PackedVector2Array([a, a.lerp(b, peak * 0.65), a.lerp(b, peak), a.lerp(b, (peak + 1.0) * 0.5), b])
			var light := PackedColorArray([Color(tint, 0.82 * strength), Color(tint, 0.17 * strength),
					Color(white, strength), Color(warmth, strength * 0.64), Color(tint, strength * 0.89)])
			RenderingServer.canvas_item_add_polyline(canvas, lip, light, thickness, true)
		if selected:
			var x := rect.position.x + (2.0 if inset else 1.0)
			var from := Vector2(x, rect.position.y + 3.0)
			var to := Vector2(x, rect.end.y - 3.0)
			var light := tint.lerp(Color.WHITE, 0.40)
			RenderingServer.canvas_item_add_line(canvas, from, to, Color(tint, strength * 0.19), 5.5, true)
			RenderingServer.canvas_item_add_line(canvas, from, to, Color(light, strength), 2.1, true)
