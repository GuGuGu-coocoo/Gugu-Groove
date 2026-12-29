shader_type canvas_item;
render_mode unshaded;

// Bars and filled spectrum. The single line uses individual FFT vertices.
uniform vec2 extent;
uniform float baseline = 1.0;
uniform int style = 0;
uniform float bands[128];
uniform float peaks[128];

float bar_coverage(float u, float y, float span) {
	float slot = u * 128.0;
	int index = clamp(int(slot), 0, 127);
	float height = bands[index] * span;
	float width = extent.x / 128.0;
	float radius = width * 0.29;
	float x = (fract(slot) - 0.5) * width;
	float distance_px = length(vec2(x, max(0.0, y - height + radius))) - radius;
	return (1.0 - smoothstep(-0.6, 0.6, distance_px)) * min(1.0, height);
}

// Interpolate adjacent samples without overshooting at a peak.
float smooth_sample(vec4 v, float t) {
	float slope = v.z - v.y;
	float left = (v.z - v.x) * 0.5;
	float right = (v.w - v.y) * 0.5;
	float limit = abs(slope) * 2.0;
	left = left * slope > 0.0 ? clamp(left, -limit, limit) : 0.0;
	right = right * slope > 0.0 ? clamp(right, -limit, limit) : 0.0;
	return mix(v.y, v.z, t*t*(3.0 - 2.0*t)) + t*(1.0 - t)*mix(left, -right, t);
}

float trace(float distance_px) {
	// Screen-space width stays steady even on steep transients.
	float d = abs(distance_px) * inversesqrt(1.0 + pow(abs(dFdx(distance_px)), 2.0));
	return 1.0 - smoothstep(0.45, 1.55, d) + 0.17 * (1.0 - smoothstep(1.0, 3.6, d));
}

void fragment() {
	// Mirror around the middle in a single pass, keeping stroke widths in pixels.
	float y = abs(UV.y - baseline) * extent.y;
	float span = max(baseline, 1.0 - baseline) * extent.y;
	if (style == 0) {
		COLOR.a *= bar_coverage(UV.x, y, span);
	} else {
		float strength = COLOR.a;
		float ink = 1.0 - pow(1.0 - strength, 5.0);
		// Each slot is centered exactly like the corresponding bar.
		float slot = UV.x * 128.0 - 0.5;
		float s = clamp(slot, 0.0, 127.0);
		int i = min(int(s), 126);
		int l = max(0, i-1);
		int r = min(127, i+2);
		float t = s - float(i);
		float top = smooth_sample(vec4(bands[l], bands[i], bands[i+1], bands[r]), t) * span;
		float hold = smooth_sample(vec4(peaks[l], peaks[i], peaks[i+1], peaks[r]), t) * span;
		float fill = strength * 1.35 * y / max(1.0, top) * step(y, top);
		float line = trace(y - top) * ink * min(1.0, top);
		float peak = trace(y - hold) * strength * smoothstep(1.0, 6.0, hold - top);
		float alpha = max(max(fill, line), peak);
		// Leave the two lower-right switches legible without moving them.
		float footer = step(1.0, baseline) * smoothstep(0.76, 0.83, UV.x) * (1.0 - smoothstep(52.0, 91.0, y));
		COLOR.a = min(1.0, alpha) * (1.0 - 0.83 * footer);
	}
}
