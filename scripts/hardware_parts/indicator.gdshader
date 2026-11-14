shader_type canvas_item;

uniform bool lit = false;
uniform vec4 glow_color : source_color = vec4(1.0, 0.69, 0.2, 1.0);
varying vec4 tint;

void vertex() {
	tint = COLOR;
}

void fragment() {
	vec2 tex_uv = (UV - vec2(0.5)) * 1.35 + vec2(0.5);
	float radius = length(tex_uv - vec2(0.5));
	vec4 part = texture(TEXTURE, clamp(tex_uv, vec2(0.0), vec2(1.0)));
	part.a *= 1.0 - smoothstep(0.49, 0.51, radius);
	float lens = 1.0 - smoothstep(0.34, 0.435, radius);
	if (lit) {
		float halo = 0.28 * (1.0 - smoothstep(0.32, 0.69, radius));
		part.rgb += glow_color.rgb * 0.5 * lens * (1.0 - radius);
		float alpha = part.a + halo * (1.0 - part.a);
		part.rgb = (part.rgb * part.a + glow_color.rgb * halo * (1.0 - part.a)) / max(alpha, 0.0001);
		part.a = alpha;
	} else {
		part.rgb *= mix(1.0, 0.19, lens);
	}
	COLOR = part * tint;
}
