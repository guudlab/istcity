class_name StreetBuilder
extends RefCounted
## Street layer of a chunk (§13.6.2): sidewalks under traffic roads, asphalt with
## lane markings, footways, ground areas and zebra crossings. Appends to the
## road_* arrays of [BuildingMeshBuilder.MeshData]; all flat, one surface.
##
## Layering (y): water 0.01 < areas 0.02 < sidewalks 0.03 < footways 0.04 <
## asphalt 0.05 < crossings 0.06. Overlaps of the same layer share one colour, so
## junctions need no special geometry.

const WATER_Y: float = 0.01
## Squares sit under parks so a park drawn inside a square never z-fights.
const SQUARE_Y: float = 0.02
const AREA_Y: float = 0.03
const SIDEWALK_Y: float = 0.04
const FOOTWAY_Y: float = 0.05
const ROAD_Y: float = 0.06
const CROSSING_Y: float = 0.07
## Sidewalk width on each side of a traffic road (metres).
const SIDEWALK_W: float = 2.2
## Crossing depth along the road (metres).
const CROSSING_DEPTH: float = 3.0

const ASPHALT := Color(0.66, 0.67, 0.70)
const SIDEWALK := Color(0.90, 0.89, 0.86)
const FOOTWAY := Color(0.88, 0.86, 0.82)
const ZEBRA := Color(0.66, 0.67, 0.70)
const AREA_COLORS: Dictionary = {
	"park": Color(0.60, 0.78, 0.46),
	"cemetery": Color(0.52, 0.68, 0.44),
	"square": Color(0.91, 0.89, 0.85),
	"water": Color(0.46, 0.70, 0.86),
}
## Classes that carry traffic: asphalt + sidewalks. Mirrors VEHICLE_ROADS in the pipeline.
const VEHICLE_CLASSES: Array[String] = ["motorway", "trunk", "primary", "secondary", "tertiary",
		"residential", "unclassified", "living_street", "service"]


## A road: traffic classes get sidewalks and asphalt with markings; paths are paving.
static func add_road(md: BuildingMeshBuilder.MeshData, r: RoadRecord) -> void:
	if r.road_class in VEHICLE_CLASSES:
		_ribbon(md, r.points, r.width * 0.5 + SIDEWALK_W, SIDEWALK_Y, _plain(SIDEWALK), Vector2.ZERO)
		var col := Color(ASPHALT.r, ASPHALT.g, ASPHALT.b, BuildingMeshBuilder.KIND_ASPHALT)
		_ribbon(md, r.points, r.width * 0.5, ROAD_Y, col, Vector2(r.width, 1.0))
	else:
		_ribbon(md, r.points, r.width * 0.5, FOOTWAY_Y, _plain(FOOTWAY), Vector2.ZERO)


## A flat ground fill at its layer height. Unknown kinds are skipped.
static func add_area(md: BuildingMeshBuilder.MeshData, a: AreaRecord) -> void:
	if not AREA_COLORS.has(a.kind):
		return
	var idx: PackedInt32Array = Geometry2D.triangulate_polygon(a.ring)
	var y: float = AREA_Y
	if a.kind == "water":
		y = WATER_Y
	elif a.kind == "square":
		y = SQUARE_Y
	var col: Color = _plain(AREA_COLORS[a.kind])
	for t in range(0, idx.size(), 3):
		var p0: Vector2 = a.ring[idx[t]]
		var p1: Vector2 = a.ring[idx[t + 1]]
		var p2: Vector2 = a.ring[idx[t + 2]]
		_flat_tri(md, Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y), Vector3(p2.x, y, p2.y), col,
				Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)


## A zebra crossing across the road at [param p] (needs its angle and width).
static func add_crossing(md: BuildingMeshBuilder.MeshData, p: MapPoint) -> void:
	if p.width <= 0.0:
		return
	var along := Vector2(cos(p.angle), sin(p.angle))
	var across := Vector2(-along.y, along.x)
	var hw: float = p.width * 0.5
	var hd: float = CROSSING_DEPTH * 0.5
	var c: Array[Vector2] = [p.pos - along * hd - across * hw, p.pos + along * hd - across * hw,
			p.pos + along * hd + across * hw, p.pos - along * hd + across * hw]
	var u: Array[Vector2] = [Vector2(0, 0), Vector2(0, 1), Vector2(p.width, 1), Vector2(p.width, 0)]
	var col := Color(ZEBRA.r, ZEBRA.g, ZEBRA.b, BuildingMeshBuilder.KIND_ZEBRA)
	var v: Array[Vector3] = []
	for q in c:
		v.append(Vector3(q.x, CROSSING_Y, q.y))
	_flat_tri(md, v[0], v[1], v[2], col, u[0], u[1], u[2], Vector2.ZERO)
	_flat_tri(md, v[0], v[2], v[3], col, u[0], u[2], u[3], Vector2.ZERO)


## Flat ribbon of half width [param hw] along [param pts]. UV = (metres along the
## polyline, metres across from the centre line); UV2 = [param u2] (road width, markings).
static func _ribbon(md: BuildingMeshBuilder.MeshData, pts: PackedVector2Array, hw: float, y: float,
		col: Color, u2: Vector2) -> void:
	var dist: float = 0.0
	for i in pts.size() - 1:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var d: Vector2 = b - a
		var len: float = d.length()
		if len < 1e-3:
			continue
		var dir: Vector2 = d / len
		var off := Vector2(-dir.y, dir.x) * hw
		var ext: Vector2 = dir * minf(hw * 0.5, 2.0)  # small overlap hides joint gaps
		var q0: Vector2 = a - ext + off
		var q1: Vector2 = b + ext + off
		var q2: Vector2 = b + ext - off
		var q3: Vector2 = a - ext - off
		var d0: float = dist - ext.length()
		var d1: float = dist + len + ext.length()
		var v0 := Vector3(q0.x, y, q0.y)
		var v1 := Vector3(q1.x, y, q1.y)
		var v2 := Vector3(q2.x, y, q2.y)
		var v3 := Vector3(q3.x, y, q3.y)
		_flat_tri(md, v0, v1, v2, col, Vector2(d0, hw), Vector2(d1, hw), Vector2(d1, -hw), u2)
		_flat_tri(md, v0, v2, v3, col, Vector2(d0, hw), Vector2(d1, -hw), Vector2(d0, -hw), u2)
		dist += len


static func _plain(c: Color) -> Color:
	return Color(c.r, c.g, c.b, BuildingMeshBuilder.KIND_PLAIN)


## Up-facing triangle with Godot's clockwise front-face winding.
static func _flat_tri(md: BuildingMeshBuilder.MeshData, a: Vector3, b: Vector3, c: Vector3, col: Color,
		ua: Vector2, ub: Vector2, uc: Vector2, u2: Vector2) -> void:
	if (b - a).cross(c - a).y > 0.0:
		var t: Vector3 = b; b = c; c = t
		var tu: Vector2 = ub; ub = uc; uc = tu
	md.road_vertices.push_back(a)
	md.road_vertices.push_back(b)
	md.road_vertices.push_back(c)
	for k in 3:
		md.road_normals.push_back(Vector3.UP)
		md.road_colors.push_back(col)
		md.road_uvs2.push_back(u2)
	md.road_uvs.push_back(ua)
	md.road_uvs.push_back(ub)
	md.road_uvs.push_back(uc)
