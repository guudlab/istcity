shader_type spatial;
// Far LOD tiles (TECHNICAL_ARCHITECTURE.md §13.4): plain vertex colours, no facade detail.
// UV2.x = sub-chunk index 0..15; a set bit in hide_mask collapses that part of the tile,
// because the loaded near chunk draws it in full detail.

uniform float albedo_scale = 0.5;
uniform int hide_mask = 0;
// 1 = context tile (§13.11): colours greyed by CONTEXT_GREY and darkened by CONTEXT_DARK.
uniform float dim = 0.0;
const float CONTEXT_GREY = 0.75;
const float CONTEXT_DARK = 0.12;

varying float water;

void vertex() {
	water = UV2.y;
	int sub = int(UV2.x + 0.5);
	if (((hide_mask >> sub) & 1) == 1) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec3 c = COLOR.rgb * albedo_scale;
	float luma = dot(c, vec3(0.299, 0.587, 0.114));
	// Water keeps its colour in context tiles, so the sea stays one sea across the region edge.
	float d = dim * (1.0 - water);
	ALBEDO = mix(c, vec3(luma), CONTEXT_GREY * d) * (1.0 - CONTEXT_DARK * d);
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
