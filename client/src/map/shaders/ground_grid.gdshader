shader_type spatial;
// Flat ground. Phase 2 (minimal look): only a very faint line at chunk borders. Phase 1 drew
// thin lines every 50 m, stronger at chunk
// borders (250 m). Cheap on mobile: no textures, fragment math only.

uniform vec3 base_color : source_color = vec3(0.56, 0.55, 0.52);
uniform vec3 line_color : source_color = vec3(0.45, 0.43, 0.38);
uniform float minor_step = 50.0;
uniform float major_step = 250.0;
// Outside the playable region (bbox and mask, §13.11) the ground is greyed and darkened
// like the context tiles on it. The mask test is one loop over ≤ 32 edges per pixel.
uniform bool use_region = false;
uniform vec4 region_rect = vec4(0.0); // min_x, min_z, max_x, max_z
uniform vec2 mask_pts[32];
uniform int mask_n = 0;
uniform float outside_grey = 0.5;
uniform float outside_dark = 0.12;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

bool in_region(vec2 p) {
	if (p.x < region_rect.x || p.y < region_rect.y || p.x > region_rect.z || p.y > region_rect.w) {
		return false;
	}
	bool inside = mask_n < 3;
	if (!inside) {
		for (int i = 0, j = mask_n - 1; i < mask_n; j = i++) {
			vec2 a = mask_pts[i];
			vec2 b = mask_pts[j];
			if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
				inside = !inside;
			}
		}
	}
	return inside;
}

float grid_line(vec2 p, float step_size, float width_px) {
	vec2 g = abs(fract(p / step_size - 0.5) - 0.5) / fwidth(p / step_size);
	return 1.0 - clamp(min(g.x, g.y) / width_px, 0.0, 1.0);
}

void fragment() {
	float minor = grid_line(world_pos.xz, minor_step, 1.0) * 0.0;  // minimal map look: no 50 m grid
	float major = grid_line(world_pos.xz, major_step, 1.5) * 0.25;
	// Fade the chunk grid out when zoomed out (> ~0.6 m per pixel) so wide views stay calm.
	major *= 1.0 - smoothstep(0.6, 1.5, length(fwidth(world_pos.xz)));
	vec3 col = mix(base_color, line_color, max(minor, major));
	if (use_region && !in_region(world_pos.xz)) {
		float luma = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(col, vec3(luma), outside_grey) * (1.0 - outside_dark);
	}
	ALBEDO = col;
	ROUGHNESS = 1.0;
}
