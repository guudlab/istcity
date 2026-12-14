shader_type spatial;
// Far LOD tiles (TECHNICAL_ARCHITECTURE.md §13.4): plain vertex colours, no facade detail.
// UV2.x = sub-chunk index 0..15; a set bit in hide_mask collapses that part of the tile,
// because the loaded near chunk draws it in full detail.

uniform float albedo_scale = 0.5;
uniform int hide_mask = 0;

void vertex() {
	int sub = int(UV2.x + 0.5);
	if (((hide_mask >> sub) & 1) == 1) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = COLOR.rgb * albedo_scale;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
