class_name BuildingMeshBuilder
extends RefCounted
## Turns building footprints and road polylines into flat-shaded triangle arrays.
##
## Pure and thread-safe: produces plain Packed*Arrays (see [MeshData]) that the
## main thread turns into an ArrayMesh and collision shape. One merged surface for
## all buildings of a chunk (+ one for roads) keeps draw calls low (§6.4).

## Category base colours (stylised, warm). Unknown categories use "other".
const CATEGORY_COLORS: Dictionary = {
	"residential": Color(0.86, 0.78, 0.66),
	"commercial": Color(0.93, 0.74, 0.52),
	"office": Color(0.70, 0.76, 0.86),
	"retail": Color(0.95, 0.84, 0.55),
	"hotel": Color(0.66, 0.80, 0.88),
	"religious": Color(0.92, 0.90, 0.84),
	"historic": Color(0.82, 0.66, 0.52),
	"public": Color(0.72, 0.84, 0.70),
	"industrial": Color(0.70, 0.70, 0.70),
	"other": Color(0.88, 0.84, 0.78),
}
## Terracotta tint mixed into roofs of ordinary buildings (Istanbul roofscape).
const ROOF_TINT := Color(0.74, 0.44, 0.33)
const ROOF_TINT_CATEGORIES: Array[String] = ["residential", "other", "commercial", "hotel"]
const ROAD_COLOR := Color(0.80, 0.79, 0.76)
const ROAD_Y: float = 0.05


## Output arrays for one chunk. Vertices are non-indexed triangles (3 per tri).
class MeshData:
	extends RefCounted
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var road_vertices := PackedVector3Array()
	var road_normals := PackedVector3Array()
	var road_colors := PackedColorArray()
	## Footprints whose roof could not be triangulated (walls still built).
	var roof_failures: int = 0

	func triangle_count() -> int:
		return vertices.size() / 3


## Builds geometry for a list of buildings and roads.
static func build(buildings: Array[BuildingRecord], roads: Array[RoadRecord]) -> MeshData:
	var md := MeshData.new()
	for b in buildings:
		add_building(md, b)
	for r in roads:
		add_road(md, r)
	return md


## Appends one extruded building (walls on all rings + flat roof).
static func add_building(md: MeshData, b: BuildingRecord) -> void:
	var base: Color = CATEGORY_COLORS.get(b.category, CATEGORY_COLORS["other"])
	var wall_col: Color = base
	var roof_col: Color = base.lerp(ROOF_TINT, 0.45) if b.category in ROOF_TINT_CATEGORIES else base.darkened(0.05)
	var h: float = maxf(b.height, 1.0)
	_add_walls(md, b.outer, h, wall_col)
	for hole in b.holes:
		_add_walls(md, hole, h, wall_col.darkened(0.1))
	_add_roof(md, b, h, roof_col)


static func _add_walls(md: MeshData, ring: PackedVector2Array, h: float, col: Color) -> void:
	var n: int = ring.size()
	var u: float = 0.0
	for i in n:
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % n]
		var d: Vector2 = b - a
		var len: float = d.length()
		if len < 1e-4:
			continue
		# Outer rings are positive (CCW in x,z) and holes negative, so (d.y, -d.x)
		# always points out of the solid.
		var nrm := Vector3(d.y, 0.0, -d.x) / len
		var a0 := Vector3(a.x, 0.0, a.y)
		var b0 := Vector3(b.x, 0.0, b.y)
		var a1 := Vector3(a.x, h, a.y)
		var b1 := Vector3(b.x, h, b.y)
		_tri(md, a0, b0, b1, nrm, col, Vector2(u, 0), Vector2(u + len, 0), Vector2(u + len, h))
		_tri(md, a0, b1, a1, nrm, col, Vector2(u, 0), Vector2(u + len, h), Vector2(u, h))
		u += len


static func _add_roof(md: MeshData, b: BuildingRecord, h: float, col: Color) -> void:
	var poly: PackedVector2Array = b.outer
	if not b.holes.is_empty():
		poly = PolygonUtils.bridge_holes(b.outer, b.holes)
		if poly.is_empty():
			poly = b.outer
			md.roof_failures += 1
	var idx: PackedInt32Array = Geometry2D.triangulate_polygon(poly)
	if idx.is_empty():
		md.roof_failures += 1
		return
	for t in range(0, idx.size(), 3):
		var p0: Vector2 = poly[idx[t]]
		var p1: Vector2 = poly[idx[t + 1]]
		var p2: Vector2 = poly[idx[t + 2]]
		_tri(md, Vector3(p0.x, h, p0.y), Vector3(p1.x, h, p1.y), Vector3(p2.x, h, p2.y), Vector3.UP, col, p0, p1, p2)


## Appends a flat ribbon per road segment at ROAD_Y.
static func add_road(md: MeshData, r: RoadRecord) -> void:
	var hw: float = r.width * 0.5
	for i in r.points.size() - 1:
		var a: Vector2 = r.points[i]
		var b: Vector2 = r.points[i + 1]
		var d: Vector2 = b - a
		if d.length_squared() < 1e-6:
			continue
		var off: Vector2 = Vector2(-d.y, d.x).normalized() * hw
		var ext: Vector2 = d.normalized() * hw * 0.5  # small overlap hides joint gaps
		var p := [a - ext + off, b + ext + off, b + ext - off, a - ext - off]
		var v: Array[Vector3] = []
		for q: Vector2 in p:
			v.append(Vector3(q.x, ROAD_Y, q.y))
		_road_tri(md, v[0], v[1], v[2])
		_road_tri(md, v[0], v[2], v[3])


## Adds a triangle with Godot's clockwise front-face winding for the given normal.
static func _tri(md: MeshData, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, ua: Vector2, ub: Vector2, uc: Vector2) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var tv: Vector3 = b; b = c; c = tv
		var tu: Vector2 = ub; ub = uc; uc = tu
	md.vertices.append_array([a, b, c])
	md.normals.append_array([n, n, n])
	md.colors.append_array([col, col, col])
	md.uvs.append_array([ua, ub, uc])


static func _road_tri(md: MeshData, a: Vector3, b: Vector3, c: Vector3) -> void:
	if (b - a).cross(c - a).y > 0.0:
		var t: Vector3 = b; b = c; c = t
	md.road_vertices.append_array([a, b, c])
	md.road_normals.append_array([Vector3.UP, Vector3.UP, Vector3.UP])
	md.road_colors.append_array([ROAD_COLOR, ROAD_COLOR, ROAD_COLOR])


## Creates the render mesh (main thread): one surface with buildings then roads.
## Buildings and roads share a material, so one surface means one draw call per
## chunk (plus one in the shadow pass), keeping the §11 draw-call budget.
static func to_array_mesh(md: MeshData, material: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if md.vertices.is_empty() and md.road_vertices.is_empty():
		return mesh
	var verts := md.vertices.duplicate()
	verts.append_array(md.road_vertices)
	var normals := md.normals.duplicate()
	normals.append_array(md.road_normals)
	var colors := md.colors.duplicate()
	colors.append_array(md.road_colors)
	var uvs := md.uvs.duplicate()
	uvs.resize(verts.size())  # roads have no UVs; new entries are zero
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_TEX_UV] = uvs
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, material)
	return mesh
