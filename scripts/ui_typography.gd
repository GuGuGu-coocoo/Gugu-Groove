class_name GuitarUiTypography
extends RefCounted
## Logical typography tokens. Godot's canvas stretch handles pixels and DPI;
## callers pass logical viewport size, never physical screen resolution.

const REFERENCE_VIEWPORT := Vector2(1400, 1000)
const MAX_RESPONSIVE_SCALE := 1.15
const USER_SCALES := [1.0, 1.25, 1.5]
const ROLES := {
	"caption": 20,
	"body": 24,
	"button": 24,
	"compact_button": 16,
	"bpm_number": 30,
	"list": 26,
	"title": 34,
	"page_title": 32,
}
const GAPS := {"tight": 8, "content": 16, "section": 24}


static func responsive_scale(logical_viewport: Vector2, user_scale := 1.0) -> float:
	# Small windows reflow/scroll rather than shrinking text below its baseline.
	var available := minf(logical_viewport.x / REFERENCE_VIEWPORT.x,
		logical_viewport.y / REFERENCE_VIEWPORT.y)
	var viewport_scale := clampf(available, 1.0, MAX_RESPONSIVE_SCALE)
	var reading_scale := clampf(user_scale, USER_SCALES[0], USER_SCALES[-1]) if is_finite(user_scale) else 1.0
	return viewport_scale * reading_scale


static func size(role: StringName, logical_viewport: Vector2, user_scale := 1.0) -> int:
	return roundi(int(ROLES.get(role, ROLES.body)) * responsive_scale(logical_viewport, user_scale))


static func line_spacing(role: StringName, logical_viewport: Vector2, user_scale := 1.0) -> int:
	return maxi(4, roundi(size(role, logical_viewport, user_scale) * 0.22))


static func gap(token: StringName, logical_viewport: Vector2, user_scale := 1.0) -> int:
	return roundi(int(GAPS.get(token, GAPS.content)) * responsive_scale(logical_viewport, user_scale))


static func row_height(role: StringName, lines: int, logical_viewport: Vector2, user_scale := 1.0) -> int:
	# A layout minimum, not glyph fitting: controls still measure their own font.
	var text_height := ceilf(size(role, logical_viewport, user_scale) * 1.35 * maxi(lines, 1))
	return maxi(56, ceili(text_height) + gap(&"content", logical_viewport, user_scale) * 2)
