// Welcome screen background: teal gradient, soft drifting light blobs and a faint
// isometric street grid sliding slowly (the city under the logo). One pass, no textures.
shader_type canvas_item;

uniform vec4 top_color : source_color = vec4(0.16, 0.74, 0.68, 1.0);
uniform vec4 bottom_color : source_color = vec4(0.07, 0.50, 0.58, 1.0);
uniform vec2 rect_size = vec2(720.0, 1280.0);
uniform float grid_px = 96.0;
uniform float speed = 1.0;

void fragment() {
	vec2 uv = UV;
	float t = TIME * speed;
	vec3 col = mix(top_color.rgb, bottom_color.rgb, smoothstep(0.0, 1.0, uv.y));
	// Soft light blobs.
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		vec2 p = vec2(0.5 + 0.38 * sin(t * (0.11 + fi * 0.03) + fi * 1.7),
				0.35 + 0.3 * cos(t * (0.09 + fi * 0.025) + fi * 2.3));
		float d = length((uv - p) * vec2(1.0, rect_size.y / rect_size.x));
		col += vec3(1.0) * 0.07 * smoothstep(0.55, 0.0, d);
	}
	// Isometric grid (2:1 diamonds), drifting diagonally.
	vec2 px = uv * rect_size + vec2(t * 14.0, t * 7.0);
	float a = (px.x * 0.5 + px.y) / grid_px;
	float b = (px.y - px.x * 0.5) / grid_px;
	float la = abs(fract(a) - 0.5);
	float lb = abs(fract(b) - 0.5);
	float w = 0.5 - 1.2 / grid_px;
	float line = max(smoothstep(w, 0.5, la), smoothstep(w, 0.5, lb));
	// Fade the grid towards the top so the logo sits on clean colour.
	col += vec3(1.0) * 0.08 * line * smoothstep(0.15, 0.75, uv.y);
	COLOR = vec4(col, 1.0);
}
