shader_type canvas_item;
render_mode unshaded;

uniform sampler2D room : hint_screen_texture, repeat_disable, filter_linear;
uniform vec4 clear_tint : source_color;
uniform vec4 selected_tint : source_color;
uniform vec4 edge_tint : source_color;
uniform vec4 polished_edge : source_color;
varying flat vec4 plate_state;

void vertex() {
	plate_state = COLOR;
}

// Distances use the reference plate's dimensions; derivatives keep the bevel
// and displacement proportional as the window is resized.
float square(float x) {
	return x * x;
}

void fragment() {
	vec2 size = vec2(510.0, 75.0);
	vec2 p = UV * size;
	vec2 pixel_span = max(fwidth(p), vec2(0.001));
	vec2 screen_step = SCREEN_PIXEL_SIZE / pixel_span;
	float aa = max(0.32, max(pixel_span.x, pixel_span.y) * 0.55);
	float focus = smoothstep(0.0, 1.0, plate_state.r);
	float sheet = plate_state.b;
	float strength = plate_state.a;
	vec4 tint = mix(clear_tint, selected_tint, focus);

	vec2 centered = p - size * 0.5;
	vec2 corner = abs(centered) - size * 0.5 + 2.4;
	float distance = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - 2.4;
	float coverage = 1.0 - smoothstep(-aa, aa, distance);
	vec2 edge_distance = min(p, size - p);
	vec2 normal = sign(centered) * exp(-max(edge_distance, vec2(0.0)) * 0.42);

	// Transmit the moving room through the pane. Only the ground bevel
	// bends it appreciably; four close taps soften its transmitted detail.
	vec2 through = SCREEN_UV + (vec2(1.1, -1.4) + 3.6 * normal) * screen_step;
	vec2 spread = screen_step * (1.6 + 1.2 * length(normal));
	vec3 scene = texture(room, through).rgb * 0.40;
	scene += texture(room, through + spread).rgb * 0.15;
	scene += texture(room, through - spread).rgb * 0.15;
	scene += texture(room, through + vec2(spread.x, -spread.y)).rgb * 0.15;
	scene += texture(room, through - vec2(spread.x, -spread.y)).rgb * 0.15;

	vec3 ice = mix(polished_edge.rgb, vec3(0.94, 1.0, 0.98), 0.62);
	vec3 mint = mix(edge_tint.rgb, vec3(0.015, 0.99, 0.87), 0.79);
	float skylight = exp(-5.0 * square(UV.x + 0.17 * UV.y - 0.20 - 0.025 * sheet));
	float top_light = 1.0 - smoothstep(0.0, 0.90, UV.y);
	vec3 face = mix(scene, tint.rgb, tint.a * mix(0.91, 0.58, clamp(UV.x, 0.0, 1.0)));
	face = mix(face, ice, skylight * (0.035 + 0.055 * top_light + focus * (0.09 + 0.23 * top_light)));
	float broad_gloss = exp(-square((UV.x + 0.11 * UV.y - 0.25) / 0.38));
	face = mix(face, vec3(0.94, 1.0, 0.98), focus * broad_gloss * exp(-max(p.y, 0.0) / 23.0) * 0.61);
	face = mix(face, polished_edge.rgb, 0.12 * exp(-max(p.y, 0.0) * 0.44) * skylight);
	float thicker_base = smoothstep(0.22, 1.0, UV.y) * (1.0 - smoothstep(0.40, 1.0, UV.x));
	face = mix(face, edge_tint.rgb * vec3(0.66, 0.97, 0.92), 0.31 * focus * thicker_base);
	face = mix(face, mint, focus * 0.48 * exp(-max(p.x, 0.0) / 17.0));

	// Top and bottom planes catch opposite sides of the skylight. A narrow
	// cyan / honey fringe stays in the cut edge rather than tinting the face.
	float across = UV.x + 0.014 * sheet;
	float honey = exp(-square((across - 0.935) / 0.027));
	float lilac = exp(-square((across - 0.875) / 0.030));
	float aqua = exp(-square((across - 0.067) / 0.021)) + exp(-square((across - 0.970) / 0.019));
	vec3 prism = mix(ice, vec3(0.81, 0.76, 1.0), lilac * 0.82);
	prism = mix(prism, vec3(1.0, 0.91, 0.61), honey * 0.87);
	prism = mix(prism, mint, min(1.0, aqua) * 0.90);
	float top = exp(-square((p.y - 0.85) / (0.76 + aa)));
	float bottom = exp(-square((size.y - p.y - 1.25) / (1.12 + aa)));
	float side = exp(-square((edge_distance.x - 0.95) / (0.67 + aa)));
	float top_lobe = exp(-square((across - 0.15) / 0.27));
	face = mix(face, ice, side * 0.55);
	face = mix(face, mix(ice, vec3(1.0), top_lobe * (0.26 + focus * 0.42)), top * (0.55 + 0.40 * top_lobe));
	face = mix(face, prism, bottom * (0.93 + 0.065 * focus));
	float back_edge = exp(-square((size.y - p.y - 3.1) / (0.63 + aa)));
	face = mix(face, edge_tint.rgb, back_edge * (0.20 + 0.17 * focus));

	float left_rim = 1.0 - smoothstep(3.0, 5.2, p.x);
	face = mix(face, mint, focus * left_rim * 0.94);
	float seam_tip = exp(-min(max(p.y, 0.0), max(size.y - p.y, 0.0)) / 8.5);
	face = mix(face, vec3(0.94, 1.0, 0.98), focus * left_rim * (0.04 + 0.75 * seam_tip));
	float catch_x = (UV.y < 0.5) ? 0.19 : 0.927;
	float catch_y = (UV.y < 0.5) ? 0.9 : size.y - 1.3;
	vec2 from_catch = vec2((UV.x - catch_x) * size.x, p.y - catch_y);
	vec2 spec_position = from_catch / vec2(27.0, 1.35 + aa);
	float catch_core = exp(-dot(spec_position, spec_position));
	float catch_halo = exp(-length(from_catch / vec2(20.0, 3.8)));
	face = mix(face, vec3(1.0), focus * clamp(catch_core + 0.42 * catch_halo, 0.0, 0.99));
	// One glint travels along the lip during the existing focus fade. At
	// rest there is no time uniform, pulse, or repeated sweep.
	float flare_x = 0.08 + 0.64 * focus;
	float sweep = sin(3.141593 * focus) * plate_state.g * strength;
	float flare = exp(-square((UV.x - flare_x) / 0.075));
	face = mix(face, vec3(1.0), 0.90 * sweep * flare * max(top, bottom * 0.48));
	float rim_glow = exp(-abs(p.x) * 0.36) * smoothstep(-3.0, 3.0, p.y)
		* (1.0 - smoothstep(size.y - 3.0, size.y + 3.0, p.y)) * 0.48;
	float edge_glow = exp(-max(distance, 0.0) * 0.65) * (0.14 * top_lobe + 0.38 * flare * sweep);
	// A pin reflection straddles the polished lip. The lower catch takes a
	// warmer cast from the floor; its short return is visible outside the pane.
	float pin = exp(-abs(from_catch.x + from_catch.y * 0.30) / 1.1 - abs(from_catch.y) / 4.4);
	vec3 return_light = mix(vec3(1.0, 1.0, 0.98), vec3(1.0, 0.97, 0.82), step(0.5, UV.y));
	face = mix(face, return_light, focus * pin * 0.94);
	float outer = focus * clamp(rim_glow + edge_glow + 0.56 * catch_halo + pin * 0.78, 0.0, 0.92);
	vec3 reflection = mix(mint, return_light, min(1.0, catch_halo + 1.6 * pin));
	COLOR = vec4(mix(reflection, face, coverage), (coverage + (1.0 - coverage) * outer) * strength);
}
