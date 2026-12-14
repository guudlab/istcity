class_name RayPrismPicker
extends RefCounted
## Analytic ray vs building-prism intersection (TECHNICAL_ARCHITECTURE.md §13.3).
## A building is its footprint (outer minus holes) extruded from y = 0 to its height.
## Pure math: replaces physics collision shapes for tap selection.

const EPS: float = 1e-6


## Distance along [param dir] (any length; t is in units of [param dir]) from
## [param origin] to the first hit on [param rec]'s prism, or INF when missed.
static func intersect(origin: Vector3, dir: Vector3, rec: BuildingRecord) -> float:
	var best: float = INF
	var h: float = rec.height
	# Roof (and ground cap, for rays from below) via the horizontal planes.
	if absf(dir.y) > EPS:
		for plane_y: float in [h, 0.0]:
			var t: float = (plane_y - origin.y) / dir.y
			if t >= 0.0 and t < best:
				var p := Vector2(origin.x + dir.x * t, origin.z + dir.z * t)
				if PolygonUtils.point_in_polygon(p, rec.outer, rec.holes):
					best = t
	# Walls: every ring edge as a vertical quad.
	var d2 := Vector2(dir.x, dir.z)
	if d2.length_squared() > EPS:
		var o2 := Vector2(origin.x, origin.z)
		best = minf(best, _walls(o2, d2, origin.y, dir.y, h, rec.outer, best))
		for hole in rec.holes:
			best = minf(best, _walls(o2, d2, origin.y, dir.y, h, hole, best))
	return best


## Nearest wall hit on [param ring] closer than [param best].
static func _walls(o2: Vector2, d2: Vector2, oy: float, dy: float, h: float, ring: PackedVector2Array, best: float) -> float:
	var n: int = ring.size()
	for k in n:
		var a: Vector2 = ring[k]
		var e: Vector2 = ring[(k + 1) % n] - a
		var denom: float = d2.cross(e)
		if absf(denom) < EPS:
			continue
		var ao: Vector2 = a - o2
		var t: float = ao.cross(e) / denom
		var u: float = ao.cross(d2) / denom
		if t < 0.0 or t >= best or u < 0.0 or u > 1.0:
			continue
		var y: float = oy + dy * t
		if y >= -EPS and y <= h + EPS:
			best = t
	return best
