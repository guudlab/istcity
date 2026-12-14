class_name FormBuilder
extends RefCounted
## Special silhouettes for buildings whose map form is known (§13.5; Kaan, 14 Dec 2026:
## "mosques need domes and minarets, a church must read as a church, don't make
## everything a house"). Procedural, from the footprint; no external models.
##
## mosque: low hall, a central dome on a drum over the largest roof area, small domes
##   around it on big mosques, 1/2/4 minarets with a balcony and a lead cone.
## church: steep gable roof and a bell tower with a pyramid cap and a cross.
## synagogue: flat roof with a small dome. ruins: low roofless walls. canopy: thin roof slab.

const STONE := Color(0.95, 0.93, 0.88)
const LEAD := Color(0.60, 0.64, 0.71)
const CHURCH_WALL := Color(0.93, 0.88, 0.80)
const CHURCH_ROOF := Color(0.74, 0.33, 0.25)
const CROSS := Color(0.35, 0.33, 0.32)
const RUIN := Color(0.82, 0.76, 0.66)
const CANOPY := Color(0.72, 0.73, 0.74)
## Segments around domes, drums and minarets.
const DOME_SEGMENTS: int = 12
const DOME_RINGS: int = 4
const MINARET_SEGMENTS: int = 6


## Builds [param b] if it has a known form; returns false for ordinary buildings.
static func add(md: BuildingMeshBuilder.MeshData, b: BuildingRecord, box: OrientedBox, style: BuildingStyle) -> bool:
	match b.form:
		"mosque":
			_mosque(md, b, box, style)
		"church":
			_church(md, b, box)
		"synagogue":
			_synagogue(md, b, box)
		"ruins":
			_ruins(md, b)
		"canopy":
			_canopy(md, b)
		_:
			return false
	return true


## Hall height of a mosque: OSM heights of big mosques usually include the dome.
static func mosque_hall_height(b: BuildingRecord) -> float:
	if b.height > 18.0:
		return clampf(b.height * 0.35, 8.0, 16.0)
	return clampf(b.height * 0.75, 4.5, 9.0)


## Number of minarets by footprint area: mescit 1, mosque 2, great mosque 4.
static func minaret_count(area: float) -> int:
	if area < 600.0:
		return 1
	if area < 2500.0:
		return 2
	return 4


static func _mosque(md: BuildingMeshBuilder.MeshData, b: BuildingRecord, box: OrientedBox, style: BuildingStyle) -> void:
	var hall: float = mosque_hall_height(b)
	var wall := Color(STONE.r, STONE.g, STONE.b, BuildingMeshBuilder.KIND_FACADE)
	BuildingMeshBuilder._add_walls(md, b.outer, 0.0, hall, hall, wall)
	for hole in b.holes:
		BuildingMeshBuilder._add_walls(md, hole, 0.0, hall, hall, wall)
	BuildingMeshBuilder._add_roof(md, b, hall, _plain(STONE.darkened(0.04)))
	var inner: Vector3 = largest_inner_circle(b, box)
	var r: float = clampf(inner.z * 0.85, 2.2, 18.0)
	var centre := Vector2(inner.x, inner.y)
	var dome_top: float = add_dome(md, centre, hall, r, _plain(LEAD))
	var area: float = b.footprint_area()
	if area > 1200.0:
		# Smaller domes around the main one, where they still sit on the roof.
		for dir: Vector2 in [box.axis, -box.axis, box.cross_axis(), -box.cross_axis()]:
			var p: Vector2 = centre + dir * r * 1.35
			if PolygonUtils.point_in_polygon(p, b.outer, b.holes):
				add_dome(md, p, hall, r * 0.42, _plain(LEAD))
	var count: int = minaret_count(area)
	var mr: float = clampf(sqrt(area) * 0.03, 0.9, 2.2)
	var mh: float = maxf(dome_top * 1.3, hall + 14.0)
	for p in minaret_positions(b, box, count, mr, style.rand):
		add_minaret(md, p, mh, mr)


static func _church(md: BuildingMeshBuilder.MeshData, b: BuildingRecord, box: OrientedBox) -> void:
	var h: float = maxf(b.height, 6.0)
	var wall := Color(CHURCH_WALL.r, CHURCH_WALL.g, CHURCH_WALL.b, BuildingMeshBuilder.KIND_FACADE)
	BuildingMeshBuilder._add_walls(md, b.outer, 0.0, h, h, wall)
	for hole in b.holes:
		BuildingMeshBuilder._add_walls(md, hole, 0.0, h, h, wall)
	var ridge: float = clampf(box.half_short * 0.9, 2.0, 7.0)
	RoofBuilder.add_pitched(md, box, h, ridge, false, _plain(CHURCH_ROOF), _plain(CHURCH_WALL))
	# Bell tower at the west end of the nave (negative long axis), inside the box.
	var t: float = clampf(box.half_short * 0.7, 2.5, 6.0)
	var p: Vector2 = box.center - box.axis * maxf(box.half_long - t * 0.5, 0.0)
	var top: float = h + ridge + t * 1.8
	RooftopDetails.add_box(md, p, box.axis, Vector2(t, t) * 0.5, 0.0, top, _plain(CHURCH_WALL))
	add_pyramid(md, p, box.axis, t * 0.5 + 0.15, top, top + t * 0.9, _plain(CHURCH_ROOF))
	var cross_y: float = top + t * 0.9
	RooftopDetails.add_box(md, p, box.axis, Vector2(0.12, 0.12), cross_y, cross_y + 1.8, _plain(CROSS))
	RooftopDetails.add_box(md, p + Vector2.ZERO, box.cross_axis(), Vector2(0.55, 0.12), cross_y + 1.0, cross_y + 1.25, _plain(CROSS))


static func _synagogue(md: BuildingMeshBuilder.MeshData, b: BuildingRecord, box: OrientedBox) -> void:
	var h: float = maxf(b.height, 6.0)
	var wall := Color(CHURCH_WALL.r, CHURCH_WALL.g, CHURCH_WALL.b, BuildingMeshBuilder.KIND_FACADE)
	BuildingMeshBuilder._add_walls(md, b.outer, 0.0, h, h, wall)
	BuildingMeshBuilder._add_roof(md, b, h, _plain(STONE))
	var inner: Vector3 = largest_inner_circle(b, box)
	add_dome(md, Vector2(inner.x, inner.y), h, clampf(inner.z * 0.6, 1.5, 6.0), _plain(LEAD))


static func _ruins(md: BuildingMeshBuilder.MeshData, b: BuildingRecord) -> void:
	var h: float = clampf(b.height * 0.45, 1.5, 5.0)
	BuildingMeshBuilder._add_walls(md, b.outer, 0.0, h, 0.0, _plain(RUIN))
	var inset: Array[PackedVector2Array] = Geometry2D.offset_polygon(b.outer, -0.6, Geometry2D.JOIN_MITER)
	if inset.size() == 1 and inset[0].size() >= 3:
		var ring: PackedVector2Array = inset[0]
		if PolygonUtils.signed_area(ring) > 0.0:
			ring.reverse()
		BuildingMeshBuilder._add_walls(md, ring, 0.0, h, 0.0, _plain(RUIN.darkened(0.12)))


static func _canopy(md: BuildingMeshBuilder.MeshData, b: BuildingRecord) -> void:
	var h: float = clampf(b.height, 3.0, 8.0)
	BuildingMeshBuilder._add_walls(md, b.outer, h - 0.3, h, 0.0, _plain(CANOPY.darkened(0.1)))
	BuildingMeshBuilder._add_roof(md, b, h, _plain(CANOPY))


## Point inside the footprint (holes respected) farthest from its edges, sampled on
## a 12 × 12 grid over the oriented box: Vector3(x, z, distance to the nearest edge).
static func largest_inner_circle(b: BuildingRecord, box: OrientedBox) -> Vector3:
	var best := Vector3(box.center.x, box.center.y, 0.0)
	const N: int = 12
	for i in N:
		for j in N:
			var fu: float = (i + 0.5) / N * 2.0 - 1.0
			var fv: float = (j + 0.5) / N * 2.0 - 1.0
			var p: Vector2 = box.center + box.axis * (fu * box.half_long) + box.cross_axis() * (fv * box.half_short)
			if not PolygonUtils.point_in_polygon(p, b.outer, b.holes):
				continue
			var d: float = _edge_distance(p, b.outer)
			for hole in b.holes:
				d = minf(d, _edge_distance(p, hole))
			if d > best.z:
				best = Vector3(p.x, p.y, d)
	return best


## Minaret sites: corners of the oriented box pulled inside the footprint.
## One minaret: a corner picked by [param rand]; two: both corners of one short end.
static func minaret_positions(b: BuildingRecord, box: OrientedBox, count: int, r: float, rand: float) -> PackedVector2Array:
	var corners: Array[int] = []
	match count:
		1:
			corners = [int(rand * 4.0) % 4]
		2:
			corners = [0, 3]
		_:
			corners = [0, 1, 2, 3]
	var out := PackedVector2Array()
	for k in corners:
		var c: Vector2 = box.corner(k)
		var to_centre: Vector2 = (box.center - c).normalized()
		var p: Vector2 = c + to_centre * (r * 1.5)
		for step in 8:
			if PolygonUtils.point_in_polygon(p, b.outer, b.holes):
				out.append(p)
				break
			p += to_centre * maxf(r, 1.0)
	return out


## Dome on a short drum at [param base_y]; returns the height of its top.
static func add_dome(md: BuildingMeshBuilder.MeshData, c: Vector2, base_y: float, r: float, col: Color) -> float:
	var drum: float = r * 0.3
	add_prism(md, c, r, base_y - 0.2, base_y + drum, DOME_SEGMENTS, col, false)
	var y0: float = base_y + drum
	var height: float = r * 0.9
	var prev_r: float = r
	var prev_y: float = y0
	for ring in range(1, DOME_RINGS + 1):
		var phi: float = PI * 0.5 * ring / DOME_RINGS
		var rr: float = r * cos(phi)
		var yy: float = y0 + height * sin(phi)
		for k in DOME_SEGMENTS:
			var a0: float = TAU * k / DOME_SEGMENTS
			var a1: float = TAU * (k + 1) / DOME_SEGMENTS
			var d0 := Vector2(cos(a0), sin(a0))
			var d1 := Vector2(cos(a1), sin(a1))
			var p00 := Vector3(c.x + d0.x * prev_r, prev_y, c.y + d0.y * prev_r)
			var p01 := Vector3(c.x + d1.x * prev_r, prev_y, c.y + d1.y * prev_r)
			var p10 := Vector3(c.x + d0.x * rr, yy, c.y + d0.y * rr)
			var p11 := Vector3(c.x + d1.x * rr, yy, c.y + d1.y * rr)
			var hint := Vector3((d0.x + d1.x) * 0.5, 0.6, (d0.y + d1.y) * 0.5)
			BuildingMeshBuilder.tri_auto(md, p00, p01, p11, hint, col)
			if rr > 1e-3:
				BuildingMeshBuilder.tri_auto(md, p00, p11, p10, hint, col)
		prev_r = rr
		prev_y = yy
	return y0 + height


## Minaret: shaft, balcony, upper shaft and a lead cone; top at [param h].
static func add_minaret(md: BuildingMeshBuilder.MeshData, p: Vector2, h: float, r: float) -> void:
	var stone := _plain(STONE)
	var y_balcony: float = h * 0.72
	add_prism(md, p, r, 0.0, y_balcony, MINARET_SEGMENTS, stone, false)
	add_prism(md, p, r * 1.5, y_balcony, y_balcony + 0.6, MINARET_SEGMENTS, stone, true)
	add_prism(md, p, r * 0.8, y_balcony + 0.6, h * 0.86, MINARET_SEGMENTS, stone, false)
	add_cone(md, p, r * 0.85, h * 0.86, h, MINARET_SEGMENTS, _plain(LEAD))


## Vertical prism with [param seg] sides; optional flat top.
static func add_prism(md: BuildingMeshBuilder.MeshData, c: Vector2, r: float, y0: float, y1: float,
		seg: int, col: Color, top: bool) -> void:
	for k in seg:
		var a0: float = TAU * k / seg
		var a1: float = TAU * (k + 1) / seg
		var q0: Vector2 = c + Vector2(cos(a0), sin(a0)) * r
		var q1: Vector2 = c + Vector2(cos(a1), sin(a1)) * r
		var mid: Vector2 = (q0 + q1) * 0.5 - c
		var hint := Vector3(mid.x, 0.0, mid.y)
		BuildingMeshBuilder.tri_auto(md, Vector3(q0.x, y0, q0.y), Vector3(q1.x, y0, q1.y), Vector3(q1.x, y1, q1.y), hint, col)
		BuildingMeshBuilder.tri_auto(md, Vector3(q0.x, y0, q0.y), Vector3(q1.x, y1, q1.y), Vector3(q0.x, y1, q0.y), hint, col)
		if top:
			BuildingMeshBuilder.tri_auto(md, Vector3(c.x, y1, c.y), Vector3(q0.x, y1, q0.y), Vector3(q1.x, y1, q1.y), Vector3.UP, col)


## Cone from radius [param r] at [param y0] to a point at [param y1].
static func add_cone(md: BuildingMeshBuilder.MeshData, c: Vector2, r: float, y0: float, y1: float, seg: int, col: Color) -> void:
	var tip := Vector3(c.x, y1, c.y)
	for k in seg:
		var a0: float = TAU * k / seg
		var a1: float = TAU * (k + 1) / seg
		var q0: Vector2 = c + Vector2(cos(a0), sin(a0)) * r
		var q1: Vector2 = c + Vector2(cos(a1), sin(a1)) * r
		var mid: Vector2 = (q0 + q1) * 0.5 - c
		BuildingMeshBuilder.tri_auto(md, Vector3(q0.x, y0, q0.y), Vector3(q1.x, y0, q1.y), tip, Vector3(mid.x, 0.5, mid.y), col)


## Four-sided pyramid aligned to [param axis] (tower caps).
static func add_pyramid(md: BuildingMeshBuilder.MeshData, c: Vector2, axis: Vector2, half: float, y0: float, y1: float, col: Color) -> void:
	var cr := Vector2(-axis.y, axis.x)
	var q: Array[Vector2] = [c - axis * half - cr * half, c + axis * half - cr * half, c + axis * half + cr * half, c - axis * half + cr * half]
	var tip := Vector3(c.x, y1, c.y)
	for k in 4:
		var a: Vector2 = q[k]
		var b2: Vector2 = q[(k + 1) % 4]
		var mid: Vector2 = (a + b2) * 0.5 - c
		BuildingMeshBuilder.tri_auto(md, Vector3(a.x, y0, a.y), Vector3(b2.x, y0, b2.y), tip, Vector3(mid.x, 0.5, mid.y), col)


static func _edge_distance(p: Vector2, ring: PackedVector2Array) -> float:
	var d: float = INF
	var n: int = ring.size()
	for i in n:
		var cp: Vector2 = Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % n])
		d = minf(d, p.distance_to(cp))
	return d


static func _plain(c: Color) -> Color:
	return Color(c.r, c.g, c.b, BuildingMeshBuilder.KIND_PLAIN)
