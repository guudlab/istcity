shader_type spatial;
// Flat ground with a faint metre grid: thin lines every 50 m, stronger at chunk
// borders (250 m). Cheap on mobile: no textures, fragment math only.

uniform vec3 base_color : source_color = vec3(0.58, 0.55, 0.49);
uniform vec3 line_color : source_color = vec3(0.45, 0.43, 0.38);
uniform float minor_step = 50.0;
uniform float major_step = 250.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grid_line(vec2 p, float step_size, float width_px) {
	vec2 g = abs(fract(p / step_size - 0.5) - 0.5) / fwidth(p / step_size);
	return 1.0 - clamp(min(g.x, g.y) / width_px, 0.0, 1.0);
}

void fragment() {
	float minor = grid_line(world_pos.xz, minor_step, 1.0) * 0.35;
	float major = grid_line(world_pos.xz, major_step, 1.5);
	ALBEDO = mix(base_color, line_color, max(minor, major));
	ROUGHNESS = 1.0;
}
