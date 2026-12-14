class_name HudIcon
extends Control
## Small vector icons for the top bar, drawn in code (no image assets):
## coin (Akçe), tulip (Lale), settings sliders, location pin and the online dot.

enum Kind { COIN, TULIP, SETTINGS, PIN, ONLINE }

const GOLD := Color(1.0, 0.76, 0.12)
const GOLD_DARK := Color(0.86, 0.56, 0.05)
const PINK := Color(0.93, 0.33, 0.45)
const NAVY := Color(0.12, 0.23, 0.43)
const RED := Color(0.95, 0.30, 0.37)
const TEAL := Color(0.10, 0.70, 0.62)

var kind: Kind = Kind.COIN


func _init(p_kind: Kind = Kind.COIN, px: float = 40.0) -> void:
	kind = p_kind
	custom_minimum_size = Vector2(px, px)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var s: float = minf(size.x, size.y)
	var c := size * 0.5
	var r: float = s * 0.5
	match kind:
		Kind.COIN:
			draw_circle(c, r, GOLD_DARK)
			draw_circle(c, r * 0.82, GOLD)
			draw_arc(c, r * 0.5, 0.0, TAU, 24, GOLD_DARK, maxf(2.0, s * 0.08), true)
		Kind.TULIP:
			draw_circle(c, r, PINK)
			var w := Color.WHITE
			# Stem and two leaves.
			draw_line(c + Vector2(0, r * 0.05), c + Vector2(0, r * 0.62), w, maxf(2.0, s * 0.07), true)
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, r * 0.55), c + Vector2(-r * 0.38, r * 0.22), c + Vector2(-r * 0.05, r * 0.42)]), w)
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, r * 0.55), c + Vector2(r * 0.38, r * 0.22), c + Vector2(r * 0.05, r * 0.42)]), w)
			# Cup with three points.
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-r * 0.36, -r * 0.48), c + Vector2(-r * 0.14, -r * 0.24), c + Vector2(0, -r * 0.56),
				c + Vector2(r * 0.14, -r * 0.24), c + Vector2(r * 0.36, -r * 0.48), c + Vector2(r * 0.30, -r * 0.02),
				c + Vector2(0, r * 0.12), c + Vector2(-r * 0.30, -r * 0.02)]), w)
		Kind.SETTINGS:
			var lw: float = maxf(2.5, s * 0.075)
			for k in 3:
				var y: float = c.y + (k - 1) * r * 0.55
				draw_line(Vector2(c.x - r * 0.6, y), Vector2(c.x + r * 0.6, y), NAVY, lw, true)
				var kx: float = c.x + [-0.25, 0.3, -0.05][k] * r
				draw_circle(Vector2(kx, y), r * 0.17, Color.WHITE)
				draw_arc(Vector2(kx, y), r * 0.17, 0.0, TAU, 16, NAVY, lw, true)
		Kind.PIN:
			var head := c + Vector2(0, -r * 0.22)
			draw_colored_polygon(PackedVector2Array([head + Vector2(-r * 0.5, r * 0.12), c + Vector2(0, r * 0.85), head + Vector2(r * 0.5, r * 0.12)]), RED)
			draw_circle(head, r * 0.55, RED)
			draw_circle(head, r * 0.22, Color.WHITE)
		Kind.ONLINE:
			draw_circle(c, r * 0.5, TEAL)
