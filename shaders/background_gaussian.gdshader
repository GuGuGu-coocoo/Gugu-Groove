shader_type canvas_item;
render_mode unshaded;

uniform vec2 direction = vec2(1.0, 0.0);
uniform float radius : hint_range(0.0, 4.0) = 1.6;

// A separable nine-tap Gaussian, using bilinear pairs to need five fetches.
// Its input is only the stage texture. Text and notes never enter this pass.
void fragment() {
	vec2 step_uv = TEXTURE_PIXEL_SIZE * direction * radius;
	vec3 color = texture(TEXTURE, UV).rgb * 0.2270270270;
	color += texture(TEXTURE, UV + step_uv * 1.3846153846).rgb * 0.3162162162;
	color += texture(TEXTURE, UV - step_uv * 1.3846153846).rgb * 0.3162162162;
	color += texture(TEXTURE, UV + step_uv * 3.2307692308).rgb * 0.0702702703;
	color += texture(TEXTURE, UV - step_uv * 3.2307692308).rgb * 0.0702702703;
	COLOR = vec4(color, 1.0);
}
