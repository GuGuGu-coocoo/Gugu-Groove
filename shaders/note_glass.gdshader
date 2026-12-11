shader_type canvas_item;
render_mode unshaded;
#include "res://shaders/passed_note.gdshaderinc"

// Samples the live board once copied before all bricks; no baked glass image.
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform vec4 glass_tint : source_color = vec4(0.3, 0.6, 0.9, 1.0);
uniform vec2 brick_size = vec2(120.0, 36.0);
// Bricks use near-semicircular end caps. The square fret marker supplies its own radius.
uniform float corner_radius = -1.0;
uniform float halo_size = 0.0;
uniform float line_contact = 0.0;
// Shared canvas-space line, including the halos around the glass geometry.
uniform float passed_before_x = -1e20;
uniform float sounding = 0.0;
uniform float missed = 0.0;
uniform float edge_flash = 0.0;
uniform float vibrato_amount = 0.0;
uniform float vibrato_offset = 0.0;
uniform float wave_wavelength = 96.0;
uniform sampler2D vibrato_mask : hint_default_white, filter_linear, repeat_disable;
uniform float vibrato_length = 1.0;
uniform bool bend_enabled = false;
uniform sampler2D bend_profile : hint_default_black, filter_linear, repeat_disable;
uniform float bend_min = 0.0;
uniform float bend_span = 1.0;
uniform float bend_scale = 0.0;
uniform float bend_margin = 0.0;
uniform float note_length = 0.0;
uniform bool palm_mute = false;
uniform bool hammer_cracks = false;
uniform bool shattered = false;
uniform float pull_flex = 0.0;
uniform bool harmonic_ripples = false;
uniform bool let_ring_flow = false;
uniform bool cue_on_fretboard = false;
// Seconds on the performance timeline. Both views stop together on pause or wait.
uniform float cue_time = 0.0;
// Technique starts inside joined ties, in original note pixels (harmonic, let ring).
uniform vec2 cue_start_px = vec2(0.0);
uniform float cue_release = 1.0;
// Extra tail length in pixels, bounded by the written bar in the highway view.
uniform float filament_reach = 0.0;
// Fade the actual glass on the left, right, top or bottom respectively.
uniform vec4 slide_fade = vec4(0.0);
// Upcoming ordinary bricks share a material and carry their geometry in the mesh.
uniform bool retained_bricks = false;
uniform vec2 retained_window = vec2(0.0);
varying vec2 glass_uv;
varying float canvas_x;
varying flat vec2 retained_extent;
varying flat vec3 retained_tint;

float vibrato_y(float note_x) {
	float strength = textureLod(vibrato_mask, vec2(note_x / max(vibrato_length, 1.0), 0.5), 0.0).r;
	// Zero slope at both ramp ends keeps the rounded cap and its reflection smooth.
	strength = smoothstep(0.0, 1.0, strength);
	return vibrato_amount * strength * sin(TAU * note_x / max(wave_wavelength, 1.0));
}

float pitch_y(float note_x) {
	float y = vibrato_amount > 0.0 ? vibrato_y(note_x) : 0.0;
	if (bend_enabled) {
		float value = textureLod(bend_profile, vec2(note_x / max(vibrato_length, 1.0), 0.5), 0.0).r;
		y -= (bend_min + value * bend_span) * bend_scale;
	}
	return y;
}

// Reserve space for the outer halo and the wave, without scaling the glass.
void vertex() {
	vec2 extent = brick_size;
	bool outside_window = false;
	if (retained_bricks) {
		extent = CUSTOM0.xy;
		retained_extent = extent;
		retained_tint = COLOR.rgb;
		float left = (MODEL_MATRIX * vec4(CUSTOM0.z, 0.0, 0.0, 1.0)).x;
		float right = (MODEL_MATRIX * vec4(CUSTOM0.z + extent.x, 0.0, 0.0, 1.0)).x;
		outside_window = left <= retained_window.x || right >= retained_window.y;
	}
	float ripple_margin = harmonic_ripples ? extent.y * 0.40 : 0.0;
	float filament_margin = let_ring_flow ? filament_reach : 0.0;
	float filament_halo = let_ring_flow ? extent.y * 0.60 : 0.0;
	float vertical_halo = max(max(2.5, halo_size), ripple_margin);
	if (!cue_on_fretboard) {
		vertical_halo = max(vertical_halo, filament_halo);
	}
	float margin = (UV.y * 2.0 - 1.0) * (vertical_halo + vibrato_amount + bend_margin
			+ abs(pull_flex) * extent.y * 0.57);
	vec2 padding = vec2((UV.x * 2.0 - 1.0) * ripple_margin, margin);
	if (cue_on_fretboard) {
		padding.x += (UV.x * 2.0 - 1.0) * filament_halo;
		padding.y += UV.y * filament_margin;
	} else {
		padding.x += UV.x * filament_margin;
	}
	// An edge/contact brick is drawn by the live layer until it has fully
	// entered. Collapse the retained quad before rasterization in that interval.
	VERTEX = outside_window ? vec2(0.0) : VERTEX + padding;
	canvas_x = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).x;
	glass_uv = UV + padding / max(vec2(1.0), extent);
}

float segment_distance(vec2 point, vec2 start, vec2 end) {
	vec2 along = end - start;
	float t = clamp(dot(point - start, along) / max(dot(along, along), 0.001), 0.0, 1.0);
	return length(point - start - t * along);
}

// Uneven shard sizes, concentrated near the upper-right point of impact.
const vec2 SHARD_CENTERS[12] = {
	vec2(0.03, 0.15), vec2(0.28, 0.52), vec2(0.22, 0.05), vec2(0.48, 0.16),
	vec2(0.60, 0.30), vec2(0.56, 0.55), vec2(0.70, 0.10), vec2(0.80, 0.33),
	vec2(0.96, 0.45), vec2(0.91, 0.92), vec2(0.55, 0.88), vec2(0.12, 0.93)
};

vec3 fracture_facet(vec2 p, vec2 region) {
	vec2 first = vec2(0.0);
	vec2 second = vec2(0.0);
	vec2 distances = vec2(1e12);
	float facet = 0.0;
	for (int i = 0; i < 12; i++) {
		vec2 site = SHARD_CENTERS[i] * region;
		float d = dot(site - p, site - p);
		if (d < distances.x) {
			distances = vec2(d, distances.x);
			second = first;
			first = site;
			facet = fract(float(i) * 0.618);
		} else if (d < distances.y) {
			distances.y = d;
			second = site;
		}
	}
	vec2 normal = second - first;
	float span = max(length(normal), 0.01);
	float seam = (distances.y - distances.x) / (2.0 * span);
	float facing = dot(normal / span, vec2(-0.58, -0.82));
	return vec3(seam, facet, facing);
}

// One family of expanding, coplanar elliptical wavefronts. Measure ridge width in
// pixels, so the long sides and the tips of an ellipse are equally fine.
float water_rings(vec2 point, vec2 radii) {
	vec2 unit = point / radii;
	float radius = length(unit);
	float radial_pixel = length(unit / radii) / max(0.001, radius);
	float phase = radius / 0.43 - cue_time * 0.72;
	float to_crest = abs(fract(phase + 0.5) - 0.5) * 0.43;
	float ridge = 1.0 - smoothstep(0.0, radial_pixel * 1.45 + 0.001, to_crest);
	float bloom = 1.0 - smoothstep(0.0, radial_pixel * 3.8 + 0.001, to_crest);
	float envelope = smoothstep(0.16, 0.44, radius) * (1.0 - smoothstep(1.03, 1.32, radius));
	// The upturned surface catches more light on two opposing arcs.
	float glint = abs(dot(unit, vec2(0.55, -0.83))) / max(radius, 0.001);
	return (0.76 * ridge + 0.24 * bloom) * envelope * (0.47 + 0.53 * glint);
}

float harmonic_field(vec2 pos, vec2 body) {
	// Space wave sources across the entire original glass, including the sustain
	// tail. Add the adjacent source in the overlap to keep crests continuous.
	float count = max(1.0, ceil(body.x / (body.y * 4.8)));
	float span = body.x / count;
	float cell = clamp(floor(pos.x / span), 0.0, count - 1.0);
	vec2 local = vec2(pos.x - (cell + 0.5) * span, pos.y - 0.5 * body.y);
	vec2 radii = vec2(span * 0.5 + min(body.y * 0.19, span * 0.2), body.y * 0.64);
	float rings = water_rings(local, radii);
	float neighbor = sign(local.x);
	if (cell + neighbor >= 0.0 && cell + neighbor < count && neighbor != 0.0) {
		rings = max(rings, water_rings(local - vec2(neighbor * span, 0.0), radii));
	}
	// At the ends of a long brick the outermost arc can be much wider than
	// the gutter. Let it fade out before it reaches the padded quad's edge.
	float past_cap = max(-pos.x, pos.x - body.x);
	return rings * (1.0 - smoothstep(body.y * 0.10, body.y * 0.39, past_cap));
}

vec2 string_filament(vec2 pos, vec2 body) {
	// The near and far ends are fixed in the original note's coordinates, even
	// as the judgment line consumes it. Only packets of light travel along it.
	float along = cue_on_fretboard ? pos.y : pos.x;
	float across = cue_on_fretboard ? abs(pos.x - body.x * 0.5) : abs(pos.y - body.y * 0.5);
	float span = cue_on_fretboard ? body.y : body.x;
	// The written note fixes the glass; only its light extends into the gaps.
	float cap = 1.0 - smoothstep(filament_reach * 0.14 - body.y * 0.08, max(0.01, filament_reach), along - span);
	cap *= smoothstep(0.0, min(body.y * 0.20, span * 0.32), along);
	float tail = clamp((along - span) / max(0.01, filament_reach), 0.0, 1.0);
	float width = max(1.8, body.y * 0.14) * (1.0 - 0.75 * smoothstep(0.16, 1.0, tail));
	float line = exp2(-pow(across / width, 2.0));
	float light = exp2(-pow(across / (3.2 * width), 2.0));
	float interval = clamp(span * 0.90, body.y * 1.6, body.y * 4.1);
	float phase = fract(along / interval - cue_time * 0.68);
	float crest = min(phase, 1.0 - phase);
	float packet = exp2(-72.0 * crest * crest);
	return cap * vec2(line * (0.46 + 0.66 * packet), light * (0.10 + 0.30 * packet));
}

void fragment() {
	vec2 extent = max(retained_bricks ? retained_extent : brick_size, vec2(1.0));
	vec2 lens_uv = glass_uv;
	float note_x = vibrato_offset + glass_uv.x * extent.x;
	float full_width = note_length > 0.0 ? note_length : extent.x;
	float wave_slope = 0.0;
	if (vibrato_amount > 0.0 || bend_enabled) {
		// Translate the whole cross-section, including both rounded edges.
		lens_uv.y -= pitch_y(note_x) / extent.y;
		wave_slope = (pitch_y(note_x + 1.0) - pitch_y(note_x - 1.0)) * 0.5;
	}
	if (pull_flex != 0.0) {
		float elastic_width = max(1.0, min(full_width, extent.y * 3.2));
		float u = clamp(note_x / elastic_width, 0.0, 1.0);
		float arm = 1.0 - u;
		float displacement = 0.37 * pull_flex * arm * arm * (1.0 - 2.4 * u);
		lens_uv.y = 0.5 + (lens_uv.y - 0.5 - displacement) / (1.0 + pull_flex * arm * 0.34);
		wave_slope -= 0.37 * pull_flex * arm * (4.4 - 7.2 * u) * extent.y / elastic_width;
	}
	vec2 body = vec2(full_width, extent.y);
	vec2 pos = vec2(note_x, lens_uv.y * extent.y);
	vec2 point = pos - body * 0.5;
	float radius = min(corner_radius < 0.0 ? extent.y * 0.465 : corner_radius, min(full_width, extent.y) * 0.5);
	vec2 corner = abs(point) - body * 0.5 + radius;
	float distance = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - radius;
	vec2 fade_span = max(vec2(0.5), min(body * vec2(0.32, 0.39), vec2(extent.y * 1.75)));
	vec2 from_start = mix(vec2(1.0), smoothstep(vec2(0.0), fade_span, pos), slide_fade.xz);
	vec2 from_end = mix(vec2(1.0), smoothstep(vec2(0.0), fade_span, body - pos), slide_fade.yw);
	float fade = from_start.x * from_end.x * from_start.y * from_end.y;
	float aa = max(fwidth(distance), 0.5);
	float softness = aa + (1.0 - fade) * 2.8;
	float mask = 1.0 - smoothstep(-softness, softness, distance);
	float depth = max(-distance, 0.0);
	float bevel_size = clamp(extent.y * 0.23, 2.0, 9.0);
	float bevel = 1.0 - smoothstep(0.0, bevel_size, depth);
	vec2 edge_normal;
	if (max(corner.x, corner.y) > 0.0) {
		edge_normal = normalize(max(corner, vec2(0.0))) * sign(point);
	} else if (corner.x > corner.y) {
		edge_normal = vec2(sign(point.x), 0.0);
	} else {
		edge_normal = vec2(0.0, sign(point.y));
	}
	edge_normal.x -= wave_slope * edge_normal.y;
	edge_normal /= max(length(edge_normal), 0.001);
	vec2 sample_uv = SCREEN_UV - edge_normal * bevel * SCREEN_PIXEL_SIZE * 7.5;
	vec3 transmitted = textureLod(screen_texture, clamp(sample_uv, SCREEN_PIXEL_SIZE, vec2(1.0) - SCREEN_PIXEL_SIZE), 0.0).rgb;
	vec3 color = retained_bricks ? retained_tint : glass_tint.rgb;
	float white = min(color.r, min(color.g, color.b)) * 0.8;
	vec3 tint = clamp((color - vec3(white)) / max(0.01, 1.0 - white), vec3(0.0), vec3(1.0));
	float visibility = (1.0 - missed * 0.65) * fade;
	vec3 glass = transmitted * mix(vec3(1.0), tint, 0.38) * 0.74 + tint * mix(0.32, 0.10, missed);
	float top = max(-edge_normal.y, 0.0);
	float bottom = max(edge_normal.y, 0.0);
	float left = max(-edge_normal.x, 0.0);
	float near_head = exp(-max(note_x, 0.0) / max(1.8 * extent.y, 1.0));
	float facing = clamp(dot(edge_normal, vec2(-0.58, -0.82)), 0.0, 1.0);
	float specular = exp2(-1.3 * pow((depth - 1.45) / max(1.25, aa), 2.0));
	float spot = pow(facing, 5.0) * near_head;
	glass += tint * bevel * (0.24 + bottom * 0.49) * visibility;
	glass += line_contact * (tint * 0.32 + vec3(0.045)) + sounding * tint * 0.07;
	// A broad colored shoulder under a fine, localized white reflection gives the bevel depth.
	glass = mix(glass, mix(tint, vec3(1.0), 0.85), bevel * bevel * (0.19 * top + 0.69 * spot) * visibility);
	glass += (tint * 0.55 + vec3(0.15)) * edge_flash * (0.1 + 0.8 * bevel);

	float ripples = 0.0;
	vec2 filament_light = vec2(0.0);
	vec3 resonance_color = mix(tint, vec3(1.0, 0.97, 0.86), 0.55);
	if (harmonic_ripples) {
		float entered = cue_start_px.x > 0.0 ? smoothstep(0.0, 3.0, note_x - cue_start_px.x) : 1.0;
		ripples = harmonic_field(pos, body) * entered * cue_release * (0.76 + 0.24 * sounding);
		glass = mix(glass, resonance_color, ripples * 0.73 * visibility);
	}
	if (let_ring_flow) {
		float entered = cue_start_px.y > 0.0 ? smoothstep(0.0, 3.0, note_x - cue_start_px.y) : 1.0;
		filament_light = string_filament(pos, body) * entered * cue_release * (0.77 + 0.23 * sounding);
		float filament = filament_light.x + filament_light.y;
		glass += mix(tint, vec3(1.0), 0.48) * filament * 0.87 * visibility;
	}

	vec2 head = vec2(max(1.0, min(full_width, extent.y * 1.65)), extent.y);
	if (palm_mute && pos.x <= head.x + 2.0) {
		// Cut the two crossing channels into the leading face. The far wall catches the light.
		float half_channel = max(1.1, min(head.x, head.y) * 0.13);
		vec2 inset = vec2(half_channel * 0.78);
		float a = segment_distance(pos, inset, head - inset);
		float b = segment_distance(pos, vec2(inset.x, head.y - inset.y), vec2(head.x - inset.x, inset.y));
		float groove = min(a, b) - half_channel;
		float cavity = 1.0 - smoothstep(-aa, aa, groove);
		float lip = 1.0 - smoothstep(0.0, 1.5 * aa, abs(groove + 0.3));
		vec2 slope = vec2(dFdx(groove), dFdy(groove));
		float inner_light = clamp(dot(slope / max(length(slope), 0.01), vec2(0.58, 0.82)), 0.0, 1.0);
		glass *= 1.0 - cavity * 0.60 * visibility;
		glass += mix(tint, vec3(1.0), 0.40) * lip * (0.09 + 0.58 * inner_light) * visibility;
	}
	float crack_width = min(full_width, extent.y * 2.25);
	if (hammer_cracks && pos.x < crack_width) {
		vec3 facet = fracture_facet(pos, vec2(crack_width, extent.y));
		vec2 digit_center = vec2(min(head.x * 0.5, extent.y * 0.54), extent.y * 0.50);
		float away_from_digit = smoothstep(0.63, 1.25, length((pos - digit_center) / (extent.y * vec2(0.31, 0.34))));
		float coverage = away_from_digit * (1.0 - smoothstep(0.84, 1.0, pos.x / crack_width)) * visibility;
		float seam = 1.0 - smoothstep(0.2, 1.95 * aa, facet.x);
		float split_lip = (1.0 - smoothstep(0.0, 1.2 * aa, abs(facet.x - 0.95))) * max(facet.z, 0.12);
		vec3 shard = glass * (0.78 + 0.47 * facet.y) + tint * facet.y * 0.10;
		shard = shard * (1.0 - 0.8 * seam) + mix(tint, vec3(1.0), 0.79) * split_lip * 0.93;
		glass = mix(glass, shard, coverage);
	}
	// The polished lip sits in front of the cut glass, including the grooved mute head.
	float shoulder = exp2(-pow((note_x / extent.y - 0.62) / 0.79, 2.0))
			* exp2(-pow((depth - 2.8) / 2.6, 2.0)) * facing * facing;
	glass = mix(glass, mix(tint, vec3(1.0), 0.94), 0.77 * shoulder * visibility);
	float lip_light = top * (0.42 + 0.58 * near_head) + 0.54 * left + 0.20 * bottom;
	glass = mix(glass, vec3(1.0), specular * min(1.0, lip_light) * visibility);
	// The curved face reflects the light source as an elongated patch at the upper lip.
	vec2 reflection_center = vec2(min(full_width * 0.32, extent.y * 0.78), extent.y * 0.12);
	vec2 lobe = (pos - reflection_center) / vec2(max(1.0, min(full_width * 0.49, extent.y * 1.25)), extent.y * 0.11);
	float polished_face = exp2(-1.55 * dot(lobe, lobe)) * visibility;
	glass = mix(glass, mix(tint, vec3(1.0), 0.94), polished_face * 0.80);
	float lower_caustic = exp2(-pow((depth - 2.0) / 1.55, 2.0)) * bottom * visibility;
	glass += mix(tint, vec3(1.0), 0.15) * lower_caustic * 0.46;
	glass += mix(tint, vec3(1.0), 0.18) * specular * max(edge_normal.x, 0.0) * 0.34 * visibility;
	float intact = 1.0;
	if (shattered) {
		// Remove the struck head in ORIGINAL note space, so the surviving sustain
		// crosses the line normally once the fractured edge has passed through it.
		float edge_x = extent.y * (0.65 + 0.36 * abs(fract(lens_uv.y * 1.9 + 0.08) * 2.0 - 1.0));
		float cut = note_x - edge_x;
		intact = full_width <= extent.y * 1.16 ? 0.0 : smoothstep(-aa, aa, cut);
		float cut_facet = 1.0 - smoothstep(0.0, 2.2, abs(cut - 0.8));
		glass = mix(glass, mix(tint, vec3(1.0), 0.58), cut_facet * 0.7);
	}
	float glow_range = max(2.5, halo_size);
	float glow = (0.12 * (0.35 + spot) + 0.48 * line_contact)
			* pow(1.0 - clamp(distance / glow_range, 0.0, 1.0), 2.0);
	float soft_alpha = clamp(glow + ripples * 0.88, 0.0, 1.0) * visibility;
	float core_alpha = clamp(filament_light.x * 1.05, 0.0, 1.0) * visibility;
	float halo_alpha = clamp(filament_light.y * 0.80, 0.0, 0.42) * visibility;
	float light_alpha = soft_alpha + core_alpha + halo_alpha;
	// Keep the moving luminous core and its colored halo after they leave the
	// glass mask. Outside glass has its own emission, rather than just tint.
	vec3 outside_light = mix(tint, resonance_color, min(1.0, ripples)) * soft_alpha
			+ mix(tint, vec3(1.0, 0.98, 0.94), 0.55) * 1.75 * core_alpha
			+ tint * 1.35 * halo_alpha;
	float outside_alpha = (1.0 - mask) * clamp(light_alpha, 0.0, 1.0);
	vec3 outside_color = outside_light / max(light_alpha, 0.001);
	float alpha = mask + outside_alpha;
	COLOR = vec4((glass * mask + outside_color * outside_alpha) / max(alpha, 0.001), alpha * fade * intact);
	if (canvas_x < passed_before_x) {
		// The written note remains legible behind the impact of a hammer-on.
		COLOR = passed_note(vec4(COLOR.rgb, alpha * fade));
	}
}
