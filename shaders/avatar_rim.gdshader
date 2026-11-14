shader_type canvas_item;
render_mode unshaded;

uniform float border_fraction = 0.0441176471;

void fragment() {
	float distance_from_center = length(UV - vec2(0.5));
	float aa = fwidth(distance_from_center);
	float outer = 1.0 - smoothstep(0.5 - aa, 0.5, distance_from_center);
	float inner_radius = 0.5 - border_fraction;
	float inner = 1.0 - smoothstep(inner_radius - aa, inner_radius, distance_from_center);
	COLOR.a *= outer - inner;
}
