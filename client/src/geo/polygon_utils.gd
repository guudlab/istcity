class_name PolygonUtils
extends RefCounted
## Planar polygon helpers on (x, z) rings. Rings are open (first point not repeated).
## Winding: outer rings have a positive shoelace area, holes negative (pipeline convention).


## Signed shoelace area.
static func signed_area(ring: PackedVector2Array) -> float:
	var s: float = 0.0
	var n: int = ring.size()
	for i in n:
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % n]
		s += a.x * b.y - b.x * a.y
	return s * 0.5


## Area-weighted centroid; vertex mean for degenerate rings.
static func centroid(ring: PackedVector2Array) -> Vector2:
	var a: float = 0.0
	var c := Vector2.ZERO
	var n: int = ring.size()
	for i in n:
		var p: Vector2 = ring[i]
		var q: Vector2 = ring[(i + 1) % n]
		var cr: float = p.x * q.y - q.x * p.y
		a += cr
		c += (p + q) * cr
	if absf(a) < 1e-9:
		var m := Vector2.ZERO
		for p in ring:
			m += p
		return m / maxf(1.0, ring.size())
	return c / (3.0 * a)


## Even-odd point-in-polygon test.
static func point_in_ring(p: Vector2, ring: PackedVector2Array) -> bool:
	var inside := false
	var n: int = ring.size()
	var j: int = n - 1
	for i in n:
		var pi: Vector2 = ring[i]
		var pj: Vector2 = ring[j]
		if (pi.y > p.y) != (pj.y > p.y) and p.x < (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y) + pi.x:
			inside = not inside
		j = i
	return inside


## True if p is inside the outer ring and not inside any hole.
static func point_in_polygon(p: Vector2, outer: PackedVector2Array, holes: Array[PackedVector2Array]) -> bool:
	if not point_in_ring(p, outer):
		return false
	for h in holes:
		if point_in_ring(p, h):
			return false
	return true


## Axis-aligned bounds of a ring as Rect2 in (x, z).
static func bounds(ring: PackedVector2Array) -> Rect2:
	if ring.is_empty():
		return Rect2()
	var r := Rect2(ring[0], Vector2.ZERO)
	for p in ring:
		r = r.expand(p)
	return r


## Merges holes into the outer ring with zero-width bridges so the result can be
## ear-clipped by Geometry2D.triangulate_polygon. Each hole is joined from its
## rightmost vertex to the nearest outer vertex whose bridge crosses no edge.
## Returns an empty array if a hole cannot be bridged.
static func bridge_holes(outer: PackedVector2Array, holes: Array[PackedVector2Array]) -> PackedVector2Array:
	var poly := PackedVector2Array(outer)
	var sorted: Array[PackedVector2Array] = holes.duplicate()
	sorted.sort_custom(func(a: PackedVector2Array, b: PackedVector2Array) -> bool:
		return _max_x(a) > _max_x(b))
	for hole in sorted:
		var hi: int = _rightmost_index(hole)
		var hp: Vector2 = hole[hi]
		var best: int = -1
		var best_d: float = INF
		for i in poly.size():
			var d: float = hp.distance_squared_to(poly[i])
			if d < best_d and _bridge_is_clear(hp, poly[i], poly, holes):
				best_d = d
				best = i
		if best == -1:
			return PackedVector2Array()
		var merged := PackedVector2Array()
		for i in best + 1:
			merged.append(poly[i])
		for k in hole.size() + 1:
			merged.append(hole[(hi + k) % hole.size()])
		for i in range(best, poly.size()):
			merged.append(poly[i])
		poly = merged
	return poly


static func _max_x(ring: PackedVector2Array) -> float:
	return ring[_rightmost_index(ring)].x


static func _rightmost_index(ring: PackedVector2Array) -> int:
	var idx: int = 0
	for i in ring.size():
		if ring[i].x > ring[idx].x:
			idx = i
	return idx


static func _bridge_is_clear(a: Vector2, b: Vector2, poly: PackedVector2Array, holes: Array[PackedVector2Array]) -> bool:
	# The bridge must run through solid area: not outside the outer ring, not across a hole.
	var mid: Vector2 = (a + b) * 0.5
	if not point_in_ring(mid, poly):
		return false
	for h in holes:
		if point_in_ring(mid, h):
			return false
	var rings: Array[PackedVector2Array] = [poly]
	rings.append_array(holes)
	for ring in rings:
		var n: int = ring.size()
		for i in n:
			var p: Vector2 = ring[i]
			var q: Vector2 = ring[(i + 1) % n]
			if p.is_equal_approx(a) or p.is_equal_approx(b) or q.is_equal_approx(a) or q.is_equal_approx(b):
				continue
			if Geometry2D.segment_intersects_segment(a, b, p, q) != null:
				return false
	return true
