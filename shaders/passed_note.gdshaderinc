// Apply only to the portion of a scrolling note that has crossed the judgment line.
vec4 passed_note(vec4 ink) {
	float luminance = dot(ink.rgb, vec3(0.2126, 0.7152, 0.0722));
	return vec4(vec3(luminance), ink.a * 0.4);
}
