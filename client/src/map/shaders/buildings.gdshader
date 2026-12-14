shader_type spatial;
// Stylised buildings and roads (TECHNICAL_ARCHITECTURE.md §13.6.1). One material for
// the whole map: vertex colour = base colour, its alpha = surface kind:
//   1.0 plain (roofs, roads, trims, props)   0.5 facade with windows
//   0.6 facade with a shop ground floor        0.8 striped awning   0.3 solar panel
//   0.7 asphalt (UV = metres along/across, UV2.x = road width)     0.9 zebra crossing
// Walls: UV = (metres along the edge, height), UV2 = (edge length, cornice height).
// No textures; window detail fades out when a window gets smaller than a few pixels.

uniform float albedo_scale = 0.5;
// Windows and shop fronts; off on the low quality tier (§13.7).
uniform bool facade_detail = true;
uniform float floor_h = 3.2;
uniform float bay_w = 3.6;
uniform vec3 glass : source_color = vec3(0.42, 0.47, 0.54);
uniform vec3 shop_glass : source_color = vec3(0.22, 0.28, 0.34);

float box_mask(vec2 p, vec2 lo, vec2 hi, vec2 aa) {
	vec2 a = smoothstep(lo - aa, lo + aa, p) * (1.0 - smoothstep(hi - aa, hi + aa, p));
	return a.x * a.y;
}

vec3 facade(vec3 base, float shop, vec2 uv, vec2 uv2) {
	float edge_len = uv2.x;
	float wall_h = uv2.y;
	vec3 trim = mix(base, vec3(1.0), 0.55);
	float v = uv.y;
	vec2 aa = max(fwidth(uv), vec2(1e-4));
	// Cornice band under the roof line (and the parapet above it).
	if (v > wall_h - 0.35) {
		return trim;
	}
	vec3 c = base * mix(0.9, 1.0, smoothstep(0.0, 2.5, v));  // soft ground darkening
	float n_bays = floor(edge_len / bay_w);
	if (n_bays < 1.0) {
		return c;
	}
	float bw = edge_len / n_bays;
	float lx = fract(uv.x / bw) * bw;
	float f = floor(v / floor_h);
	float ly = v - f * floor_h;
	// Fade windows once a metre is below ~1.5 px (far zoom): avoids shimmer.
	float fade = 1.0 - smoothstep(0.25, 0.55, max(aa.x, aa.y));
	if (f < 0.5 && shop > 0.5) {
		float m = box_mask(vec2(lx, ly), vec2(0.18 * bw, 0.25), vec2(0.82 * bw, 2.6), aa);
		float fr = box_mask(vec2(lx, ly), vec2(0.12 * bw, 0.15), vec2(0.88 * bw, 2.7), aa);
		c = mix(c, trim, fr * fade);
		return mix(c, shop_glass, m * fade);
	}
	if ((f + 1.0) * floor_h > wall_h - 0.2) {
		return c;  // no full storey left under the cornice
	}
	// Simple small windows, no frames or reflections: reads as a clean map icon.
	float half_w = min(0.45, bw * 0.22);
	vec2 lo = vec2(bw * 0.5 - half_w, 1.0);
	vec2 hi = vec2(bw * 0.5 + half_w, 2.2);
	float win = box_mask(vec2(lx, ly), lo, hi, aa);
	return mix(c, glass, win * fade * 0.85);
}

void fragment() {
	vec3 base = COLOR.rgb;
	float kind = COLOR.a;
	vec3 c = base;
	if (facade_detail && kind > 0.45 && kind < 0.7) {
		c = facade(base, step(0.55, kind), UV, UV2);
	} else if (kind > 0.65 && kind < 0.75) {
		// Asphalt: thin pale edge lines; a dashed centre line on roads of 7 m and more.
		float hw = UV2.x * 0.5;
		float aw = max(fwidth(UV.y), 1e-4);
		float edge = 1.0 - smoothstep(0.12, 0.12 + aw, abs(hw - 0.45 - abs(UV.y)));
		float dash = step(0.5, fract(UV.x / 6.0)) * step(7.0, UV2.x);
		float centre = (1.0 - smoothstep(0.08, 0.08 + aw, abs(UV.y))) * dash;
		float far_fade = 1.0 - smoothstep(0.3, 0.6, aw);
		c = mix(base, vec3(0.93, 0.93, 0.90), max(edge * step(5.0, UV2.x), centre) * far_fade);
	} else if (kind > 0.85 && kind < 0.95) {
		// Zebra crossing: white bars across the road.
		float bars = step(0.5, fract(UV.x / 1.0));
		float far_fade = 1.0 - smoothstep(0.3, 0.6, max(fwidth(UV.x), 1e-4));
		c = mix(base, vec3(0.95, 0.95, 0.93), bars * far_fade);
	} else if (kind > 0.75 && kind < 0.85) {
		float s = step(0.5, fract(UV.x / 1.0));
		c = mix(base, vec3(0.97, 0.96, 0.92), s);
	} else if (kind > 0.2 && kind < 0.4) {
		vec2 g = abs(fract(UV * 2.5) - 0.5);
		float line = 1.0 - smoothstep(0.42, 0.48, max(g.x, g.y));
		c = mix(base * 1.4, base, line);
	}
	ALBEDO = c * albedo_scale;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
