shader_type canvas_item;

uniform vec2 shell_size;
uniform float corner_radius;
uniform float halo_width = 8.0;

void fragment() {
	vec2 half_shell = shell_size * 0.5;
	vec2 point = (UV - vec2(0.5)) * (shell_size + 2.0 * halo_width);
	vec2 q = abs(point) - half_shell + corner_radius;
	float distance_to_shell = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - corner_radius;
	float distance_outside = max(distance_to_shell, 0.0);
	float glow = exp(-0.5 * pow(distance_outside / 3.3, 2.0));
	glow *= 1.0 - smoothstep(halo_width - 1.5, halo_width, distance_outside);
	COLOR.a *= 0.58 * glow * smoothstep(-1.0, 0.0, distance_to_shell);
}
