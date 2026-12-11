shader_type canvas_item;
render_mode unshaded;

#include "res://shaders/passed_note.gdshaderinc"

uniform float judgment_x;
varying float canvas_x;

void vertex() {
	canvas_x = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).x;
}

void fragment() {
	if (canvas_x < judgment_x) {
		COLOR = passed_note(COLOR);
	}
}
