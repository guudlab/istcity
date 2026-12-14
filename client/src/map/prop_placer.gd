class_name PropPlacer
extends RefCounted
## Places street props into a chunk mesh (TECHNICAL_ARCHITECTURE.md §13.6.2).
##
## Pure and deterministic: OSM trees and lamps go where the map says; parks and
## cemeteries get a jittered grid of trees seeded by the area id, so the same chunk
## always looks the same. Props are merged into the chunk's building surface.

## Spacing of the scattered trees in parks and cemeteries (metres).
const PARK_SPACING: float = 11.0
## Trees keep this far from a park edge so canopies stay off paths and walls (metres).
const PARK_EDGE_MARGIN: float = 2.5
## Hard caps so a large park cannot blow the chunk triangle budget (§11).
const MAX_TREES_PER_CHUNK: int = 220
const MAX_LAMPS_PER_CHUNK: int = 80
## Area kinds that get scattered trees.
const WOODED_AREAS: Array[String] = ["park", "cemetery"]


## Positions for scattered trees inside [param ring]: a grid of [param spacing]
## metres, each point jittered by a hash of [param seed] and its cell, kept only when
## it lies inside the polygon and at least [constant PARK_EDGE_MARGIN] from its edge.
static func scatter_in_polygon(ring: PackedVector2Array, seed: int, spacing: float,
		max_count: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	if ring.size() < 3 or max_count <= 0:
		return out
	var lo: Vector2 = ring[0]
	var hi: Vector2 = lo
	for p in ring:
		lo = lo.min(p)
		hi = hi.max(p)
	var x0: float = floorf(lo.x / spacing) * spacing
	var z0: float = floorf(lo.y / spacing) * spacing
	var z: float = z0
	while z <= hi.y:
		var x: float = x0
		while x <= hi.x:
			var h: int = hash_cell(seed, int(roundf(x / spacing)), int(roundf(z / spacing)))
			var jx: float = (float(h & 0xFF) / 255.0 - 0.5) * spacing * 0.7
			var jz: float = (float((h >> 8) & 0xFF) / 255.0 - 0.5) * spacing * 0.7
			var p := Vector2(x + spacing * 0.5 + jx, z + spacing * 0.5 + jz)
			if Geometry2D.is_point_in_polygon(p, ring) and distance_to_ring(p, ring) >= PARK_EDGE_MARGIN:
				out.push_back(p)
				if out.size() >= max_count:
					return out
			x += spacing
		z += spacing
	return out


## Shortest distance from [param p] to the polygon outline.
static func distance_to_ring(p: Vector2, ring: PackedVector2Array) -> float:
	var best: float = INF
	var n: int = ring.size()
	for i in n:
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % n])
		best = minf(best, p.distance_to(q))
	return best


## FNV-1a style hash of a seed and a grid cell; stable across platforms.
static func hash_cell(seed: int, cx: int, cz: int) -> int:
	var h: int = 2166136261
	for v in [seed, cx, cz]:
		h = ((h ^ (v & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
	return h


## Scattered trees keep this far from a road's or path's edge (metres).
const ROAD_CLEARANCE: float = 1.5


## True when [param p] is off every road and path (half width + [constant ROAD_CLEARANCE])
## and outside every building footprint.
static func is_clear(p: Vector2, roads: Array[RoadRecord], buildings: Array[BuildingRecord]) -> bool:
	for r in roads:
		var reach: float = r.width * 0.5 + ROAD_CLEARANCE
		for i in r.points.size() - 1:
			var a: Vector2 = r.points[i]
			var b: Vector2 = r.points[i + 1]
			if p.x < minf(a.x, b.x) - reach or p.x > maxf(a.x, b.x) + reach \
					or p.y < minf(a.y, b.y) - reach or p.y > maxf(a.y, b.y) + reach:
				continue
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) < reach:
				return false
	for bld in buildings:
		if Geometry2D.is_point_in_polygon(p, bld.outer):
			return false
	return true


## Appends every prop of a chunk to [param md]: OSM trees and lamps, then park trees
## that stay clear of [param roads] and [param buildings]. Returns the props placed.
static func place(md: BuildingMeshBuilder.MeshData, lib: PropLibrary,
		areas: Array[AreaRecord], points: Array[MapPoint],
		roads: Array[RoadRecord] = [], buildings: Array[BuildingRecord] = []) -> int:
	if lib == null:
		return 0
	var trees: int = 0
	var lamps: int = 0
	for p in points:
		if p.kind == "tree" and lib.has_kind("tree") and trees < MAX_TREES_PER_CHUNK:
			_stamp(md, lib, "tree", p.pos, hash_cell(7, int(p.pos.x * 10.0), int(p.pos.y * 10.0)))
			trees += 1
		elif p.kind == "lamp" and lib.has_kind("lamp") and lamps < MAX_LAMPS_PER_CHUNK:
			_stamp(md, lib, "lamp", p.pos, hash_cell(11, int(p.pos.x * 10.0), int(p.pos.y * 10.0)))
			lamps += 1
	if lib.has_kind("tree"):
		for a in areas:
			if not WOODED_AREAS.has(a.kind) or trees >= MAX_TREES_PER_CHUNK:
				continue
			var seed: int = a.id.hash()
			for pos in scatter_in_polygon(a.ring, seed, PARK_SPACING, MAX_TREES_PER_CHUNK - trees):
				if not is_clear(pos, roads, buildings):
					continue
				_stamp(md, lib, "tree", pos, hash_cell(seed, int(pos.x), int(pos.y)))
				trees += 1
	return trees + lamps


## Copies one prop variant into the mesh at [param pos] with a hashed yaw and scale.
static func _stamp(md: BuildingMeshBuilder.MeshData, lib: PropLibrary, kind: String, pos: Vector2, h: int) -> void:
	var pm: PropLibrary.PropMesh = lib.variant(kind, h)
	var yaw: float = float((h >> 4) & 0xFF) / 255.0 * TAU
	var s: float = 1.0 if kind == "lamp" else 0.8 + float((h >> 12) & 0xFF) / 255.0 * 0.4
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
	var xf := Transform3D(basis, Vector3(pos.x, StreetBuilder.ROAD_Y, pos.y))
	var nb: Basis = Basis(Vector3.UP, yaw)
	for i in pm.vertices.size():
		md.vertices.push_back(xf * pm.vertices[i])
		md.normals.push_back(nb * pm.normals[i])
		md.colors.push_back(pm.colors[i])
		md.uvs.push_back(Vector2.ZERO)
		md.uvs2.push_back(Vector2.ZERO)
