class_name RooftopDetails
extends RefCounted
## Small rooftop props merged into the chunk mesh (§13.6.1): chimneys on pitched
## roofs; AC units, water tanks and solar panels on flat roofs. Deterministic per
## building id; no extra draw calls.

## Minimal look (Kaan, 14 Dec 2026): flat roofs stay clean; only some tiled roofs get a chimney.
const FLAT_PROPS_ENABLED: bool = false
## Share of pitched roofs with a chimney (by the building's random value).
const CHIMNEY_SHARE: float = 0.35
const CHIMNEY_COLOR := Color(0.93, 0.90, 0.84)
const AC_COLOR := Color(0.86, 0.87, 0.88)
const TANK_COLORS: Array[Color] = [Color(0.92, 0.92, 0.90), Color(0.78, 0.32, 0.28)]
const SOLAR_COLOR := Color(0.20, 0.32, 0.58)
## One flat-roof prop per this many square metres of roof, at most MAX_FLAT_PROPS.
const M2_PER_PROP: float = 150.0
const MAX_FLAT_PROPS: int = 3
## Props keep this distance from the facade (metres).
const EDGE_MARGIN: float = 1.0


## Chimney on a gable/hip roof, set off the ridge so it reads in the 45° view.
## Callers decide which buildings get one ([constant CHIMNEY_SHARE]).
static func add_pitched(md: BuildingMeshBuilder.MeshData, box: OrientedBox, h: float, ridge: float,
		style: BuildingStyle) -> void:
	if box.half_short < 1.5:
		return
	var along: float = (style.rand - 0.5) * box.half_long
	var across: float = box.half_short * 0.4 * (1.0 if style.rand > 0.5 else -1.0)
	var p: Vector2 = box.center + box.axis * along + box.cross_axis() * across
	var roof_y: float = h + ridge * (1.0 - absf(across) / (box.half_short + BuildingMeshBuilder.EAVE))
	add_box(md, p, box.axis, Vector2(0.35, 0.35), h, roof_y + 0.8, CHIMNEY_COLOR)


## AC units, water tanks and solar panels on a flat roof, inside the parapet.
static func add_flat(md: BuildingMeshBuilder.MeshData, b: BuildingRecord, box: OrientedBox, h: float,
		style: BuildingStyle) -> void:
	var count: int = mini(int(b.footprint_area() / M2_PER_PROP), MAX_FLAT_PROPS)
	if count <= 0:
		return
	# Props stand inside the footprint shrunk by their radius + margin: one
	# point-in-polygon test per candidate instead of sampling the prop's outline.
	var inner: Array[PackedVector2Array] = Geometry2D.offset_polygon(b.outer, -(1.0 + EDGE_MARGIN), Geometry2D.JOIN_MITER)
	if inner.is_empty():
		return
	var seed: int = BuildingStyle.fnv1a(b.id + "#props")
	var placed := PackedVector2Array()
	var tries: int = count * 3
	while placed.size() < count and tries > 0:
		tries -= 1
		seed = _next(seed)
		var fu: float = float(seed & 0xffff) / 65535.0 * 2.0 - 1.0
		seed = _next(seed)
		var fv: float = float(seed & 0xffff) / 65535.0 * 2.0 - 1.0
		var p: Vector2 = box.center + box.axis * (fu * maxf(box.half_long - EDGE_MARGIN - 1.0, 0.0)) \
				+ box.cross_axis() * (fv * maxf(box.half_short - EDGE_MARGIN - 1.0, 0.0))
		if not _inside_any(p, inner) or _too_close(p, placed, 2.4):
			continue
		if not b.holes.is_empty() and not _fits(p, 1.0 + EDGE_MARGIN, b):
			continue
		placed.append(p)
		seed = _next(seed)
		match seed % 3:
			0:
				add_box(md, p, box.axis, Vector2(0.6, 0.4), h, h + 0.7, AC_COLOR)
			1:
				add_prism(md, p, 0.7, h, h + 1.3, TANK_COLORS[(seed >> 3) % TANK_COLORS.size()])
			_:
				add_panel(md, p, box.axis, Vector2(0.9, 0.55), h + 0.2, 0.35)


## Axis-aligned (to [param axis]) box without a bottom face: 10 triangles.
static func add_box(md: BuildingMeshBuilder.MeshData, p: Vector2, axis: Vector2, half: Vector2,
		y0: float, y1: float, col: Color) -> void:
	var cr := Vector2(-axis.y, axis.x)
	var c: Array[Vector2] = [p - axis * half.x - cr * half.y, p + axis * half.x - cr * half.y,
			p + axis * half.x + cr * half.y, p - axis * half.x + cr * half.y]
	_sides(md, c, y0, y1, col)
	var t: Array[Vector3] = []
	for q in c:
		t.append(Vector3(q.x, y1, q.y))
	BuildingMeshBuilder.tri_auto(md, t[0], t[1], t[2], Vector3.UP, col)
	BuildingMeshBuilder.tri_auto(md, t[0], t[2], t[3], Vector3.UP, col)


## Hexagonal prism (water tank) without a bottom face: 18 triangles.
static func add_prism(md: BuildingMeshBuilder.MeshData, p: Vector2, r: float, y0: float, y1: float, col: Color) -> void:
	var c: Array[Vector2] = []
	for k in 6:
		var a: float = TAU * k / 6.0
		c.append(p + Vector2(cos(a), sin(a)) * r)
	_sides(md, c, y0, y1, col)
	var top_c := Vector3(p.x, y1, p.y)
	for k in 6:
		var a: Vector2 = c[k]
		var b: Vector2 = c[(k + 1) % 6]
		BuildingMeshBuilder.tri_auto(md, top_c, Vector3(a.x, y1, a.y), Vector3(b.x, y1, b.y), Vector3.UP, col)


## Tilted solar panel: a quad raised [param tilt] metres at its back edge, plus its back.
static func add_panel(md: BuildingMeshBuilder.MeshData, p: Vector2, axis: Vector2, half: Vector2,
		y: float, tilt: float) -> void:
	var cr := Vector2(-axis.y, axis.x)
	var col := Color(SOLAR_COLOR.r, SOLAR_COLOR.g, SOLAR_COLOR.b, BuildingMeshBuilder.KIND_SOLAR)
	var f0: Vector2 = p - axis * half.x - cr * half.y
	var f1: Vector2 = p + axis * half.x - cr * half.y
	var b1: Vector2 = p + axis * half.x + cr * half.y
	var b0: Vector2 = p - axis * half.x + cr * half.y
	var v := [Vector3(f0.x, y, f0.y), Vector3(f1.x, y, f1.y), Vector3(b1.x, y + tilt, b1.y), Vector3(b0.x, y + tilt, b0.y)]
	BuildingMeshBuilder.tri_auto(md, v[0], v[1], v[2], Vector3.UP, col)
	BuildingMeshBuilder.tri_auto(md, v[0], v[2], v[3], Vector3.UP, col)
	var back := Color(0.55, 0.56, 0.58)
	var out := Vector3(cr.x, 0.0, cr.y)
	BuildingMeshBuilder.tri_auto(md, Vector3(b0.x, y - 0.2, b0.y), Vector3(b1.x, y - 0.2, b1.y), v[2], out, back)
	BuildingMeshBuilder.tri_auto(md, Vector3(b0.x, y - 0.2, b0.y), v[2], v[3], out, back)


static func _sides(md: BuildingMeshBuilder.MeshData, c: Array[Vector2], y0: float, y1: float, col: Color) -> void:
	var n: int = c.size()
	var centre := Vector2.ZERO
	for q in c:
		centre += q
	centre /= n
	for k in n:
		var a: Vector2 = c[k]
		var b: Vector2 = c[(k + 1) % n]
		var mid: Vector2 = (a + b) * 0.5 - centre
		var hint := Vector3(mid.x, 0.0, mid.y)
		BuildingMeshBuilder.tri_auto(md, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y), hint, col)
		BuildingMeshBuilder.tri_auto(md, Vector3(a.x, y0, a.y), Vector3(b.x, y1, b.y), Vector3(a.x, y1, a.y), hint, col)


## True when a disc of radius [param r] around [param p] lies inside the footprint
## (centre and 8 points on the circle, holes respected).
static func _fits(p: Vector2, r: float, b: BuildingRecord) -> bool:
	if not PolygonUtils.point_in_polygon(p, b.outer, b.holes):
		return false
	for k in 8:
		var a: float = TAU * k / 8.0
		if not PolygonUtils.point_in_polygon(p + Vector2(cos(a), sin(a)) * r, b.outer, b.holes):
			return false
	return true


static func _inside_any(p: Vector2, polys: Array[PackedVector2Array]) -> bool:
	for poly in polys:
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


static func _too_close(p: Vector2, placed: PackedVector2Array, d: float) -> bool:
	for q in placed:
		if p.distance_squared_to(q) < d * d:
			return true
	return false


## xorshift32 step (deterministic, platform independent).
static func _next(x: int) -> int:
	x ^= (x << 13) & 0xffffffff
	x ^= x >> 17
	x ^= (x << 5) & 0xffffffff
	return x & 0xffffffff
