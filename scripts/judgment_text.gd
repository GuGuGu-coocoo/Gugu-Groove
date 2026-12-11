extends RefCounted
## Appearance shared by live staff, TAB and the settings example.

const STYLE_IDS := ["a", "b", "c"]
const DEFAULT_STYLE := "b"
const HALO := preload("res://assets/notation/judgment_halo.tres")
const DARK_CONTRAST := Color(0.015, 0.022, 0.035)
const LIGHT_CONTRAST := Color(0.92, 0.95, 0.98)
const LIGHT_SURFACE_LUMINANCE := 0.20


static func normalize_style(style: String) -> String:
	return style if style in STYLE_IDS else DEFAULT_STYLE


static func grade_color(grade: String, timing_ms: float) -> Color:
	match grade:
		"PERFECT": return Color("83dfbd")
		"EARLY": return Color("98c9f7")
		"LATE": return Color("e8bd83")
		"MISS", "WRONG": return Color("e095a1")
	return Color("98c9f7") if timing_ms < 0.0 else Color("e8bd83")


static func contrast_color(surface: Color) -> Color:
	return DARK_CONTRAST if surface.srgb_to_linear().get_luminance() >= LIGHT_SURFACE_LUMINANCE else LIGHT_CONTRAST


static func draw_text(canvas: Control, font: Font, baseline: Vector2, caption: String,
		font_size: int, color: Color, style: String, caption_width := -1.0, contrast: Color = DARK_CONTRAST) -> void:
	var thin := maxi(1, roundi(font_size * 0.0625))
	var light_outline := contrast.get_luminance() >= 0.5
	var edge_opacity := contrast.a * (0.68 if light_outline else 1.0)
	match style:
		"a":
			var offset := Vector2(0, thin)
			canvas.draw_string(font, baseline + offset, caption, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size, Color(contrast, 0.12 * edge_opacity))
			canvas.draw_string_outline(font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size, thin, Color(contrast, 0.8 * edge_opacity))
		"c":
			var width := caption_width if caption_width >= 0.0 else font.get_string_size(
				caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			var halo_bounds := Rect2(baseline - Vector2(font_size * 0.66, font_size * 1.12),
				Vector2(width + font_size * 1.32, font_size * 1.58))
			var halo_opacity := contrast.a * (0.32 if light_outline else 1.0)
			canvas.draw_texture_rect(HALO, halo_bounds, false, Color(contrast, halo_opacity))
			canvas.draw_string_outline(font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size, thin, Color(contrast, 0.7 * edge_opacity))
		_:
			var outline := maxi(2, roundi(font_size * 0.135))
			var shadow_offset := Vector2(font_size * 0.04, font_size * 0.095).round()
			canvas.draw_string_outline(font, baseline + shadow_offset, caption, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size, outline + 1, Color(contrast, 0.52 * edge_opacity))
			canvas.draw_string_outline(font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size, outline, Color(contrast, 0.98 * edge_opacity))
	canvas.draw_string(font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
