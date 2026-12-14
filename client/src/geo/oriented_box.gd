class_name OrientedBox
extends RefCounted
## Minimum-area oriented bounding rectangle of a polygon (rotating edge directions).
## Used to fit pitched roofs onto near-rectangular footprints (§13.6.1).

## Centre in (x, z).
var center := Vector2.ZERO
## Unit vector of the long side.
var axis := Vector2.RIGHT
## Half length along [member axis] (the long side) and across it.
var half_long: float = 0.0
var half_short: float = 0.0


## Unit vector across the long side.
func cross_axis() -> Vector2:
	return Vector2(-axis.y, axis.x)


## Rectangle area.
func area() -> float:
	return 4.0 * half_long * half_short


## Corner [param k] (0..3), counter-clockwise in (x, z): (-L,-S), (+L,-S), (+L,+S), (-L,+S).
func corner(k: int) -> Vector2:
	var sl: float = -1.0 if k == 0 or k == 3 else 1.0
	var ss: float = -1.0 if k < 2 else 1.0
	return center + axis * (half_long * sl) + cross_axis() * (half_short * ss)


## Fits the minimum-area rectangle; one candidate direction per polygon edge.
static func of(ring: PackedVector2Array) -> OrientedBox:
	var box := OrientedBox.new()
	var n: int = ring.size()
	if n == 0:
		return box
	var best_area: float = INF
	for i in n:
		var e: Vector2 = ring[(i + 1) % n] - ring[i]
		if e.length_squared() < 1e-8:
			continue
		var ax: Vector2 = e.normalized()
		var cr := Vector2(-ax.y, ax.x)
		var min_a: float = INF
		var max_a: float = -INF
		var min_c: float = INF
		var max_c: float = -INF
		for p in ring:
			var a: float = p.dot(ax)
			var c: float = p.dot(cr)
			min_a = minf(min_a, a)
			max_a = maxf(max_a, a)
			min_c = minf(min_c, c)
			max_c = maxf(max_c, c)
		var area: float = (max_a - min_a) * (max_c - min_c)
		if area < best_area - 1e-6:
			best_area = area
			var la: float = (max_a - min_a) * 0.5
			var lc: float = (max_c - min_c) * 0.5
			var mid: Vector2 = ax * ((max_a + min_a) * 0.5) + cr * ((max_c + min_c) * 0.5)
			box.center = mid
			if la >= lc:
				box.axis = ax
				box.half_long = la
				box.half_short = lc
			else:
				box.axis = cr
				box.half_long = lc
				box.half_short = la
	return box
