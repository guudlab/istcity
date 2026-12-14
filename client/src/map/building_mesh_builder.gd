class_name BuildingMeshBuilder
extends RefCounted
## Turns building footprints and road polylines into flat-shaded triangle arrays.
##
## Pure and thread-safe: produces plain Packed*Arrays (see [MeshData]) that the
## main thread turns into an ArrayMesh. One merged surface for
## all buildings of a chunk (+ one for roads) keeps draw calls low (§6.4).

## Parapet on flat roofs: height above the roof and inset from the facade (metres).
const PARAPET_H: float = 0.6
const PARAPET_INSET: float = 0.45
## Pitched roofs: eave overhang and ridge height limits (metres).
const EAVE: float = 0.35
const RIDGE_MIN: float = 1.2
const RIDGE_MAX: float = 4.0
## Shop awnings: wall height of the top edge, depth, drop and minimum wall length.
const AWNING_TOP: float = 3.0
const AWNING_DEPTH: float = 1.0
const AWNING_DROP: float = 0.45
const AWNING_MIN_EDGE: float = 4.0
const AWNING_COLORS: Array[Color] = [
	Color(0.78, 0.34, 0.28), Color(0.36, 0.55, 0.45), Color(0.30, 0.42, 0.60),
]

## Surface kinds for the building shader, stored in the vertex colour's alpha (§13.6.1).
const KIND_PLAIN: float = 1.0
const KIND_FACADE: float = 0.5
const KIND_SHOPFRONT: float = 0.6
const KIND_AWNING: float = 0.8
const KIND_SOLAR: float = 0.3
const KIND_ASPHALT: float = 0.7
const KIND_ZEBRA: float = 0.9


## Output arrays for one chunk. Vertices are non-indexed triangles (3 per tri).
## Building UV: walls (metres along the edge, height); roofs (x, z).
## Building UV2: walls (edge length, wall height up to the cornice); zero elsewhere.
class MeshData:
	extends RefCounted
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var uvs2 := PackedVector2Array()
	var road_vertices := PackedVector3Array()
	var road_normals := PackedVector3Array()
	var road_colors := PackedColorArray()
	## Street layer UVs (see [StreetBuilder]): asphalt (metres along, metres across).
	var road_uvs := PackedVector2Array()
	var road_uvs2 := PackedVector2Array()
	## Footprints whose roof could not be triangulated (walls still built).
	var roof_failures: int = 0
	## Merged surface arrays, filled by [method BuildingMeshBuilder.prepare_arrays]
	## on the worker so the main thread only uploads them.
	var surface: Array = []

	func triangle_count() -> int:
		return vertices.size() / 3


## Builds geometry for a chunk: buildings, roads and, when given, ground areas,
## road crossings and street props from [param props] (§13.6.2). [param details] false
## leaves out rooftop details and awnings (low quality tier, §13.7).
static func build(buildings: Array[BuildingRecord], roads: Array[RoadRecord],
		areas: Array[AreaRecord] = [], points: Array[MapPoint] = [],
		props: PropLibrary = null, details: bool = true) -> MeshData:
	var md := MeshData.new()
	for b in buildings:
		add_building(md, b, details)
	for a in areas:
		StreetBuilder.add_area(md, a)
	for r in roads:
		add_road(md, r)
	for p in points:
		if p.kind == "crossing":
			StreetBuilder.add_crossing(md, p)
	PropPlacer.place(md, props, areas, points, roads, buildings)
	return md


## Appends one stylised building: facade walls, a flat roof with parapet or a
## gable/hip roof, rooftop details and shop awnings (§13.6.1).
static func add_building(md: MeshData, b: BuildingRecord, details: bool = true) -> void:
	var h: float = maxf(b.height, 1.0)
	var box: OrientedBox = OrientedBox.of(b.outer)
	var style: BuildingStyle = BuildingStyle.of(b, box)
	if not b.form.is_empty() and FormBuilder.add(md, b, box, style):
		return
	var facade: Color = style.facade
	facade.a = KIND_SHOPFRONT if style.shopfront else KIND_FACADE
	var flat: bool = style.roof_kind == BuildingStyle.Roof.FLAT
	_add_walls(md, b.outer, 0.0, h + (PARAPET_H if flat else 0.0), h, facade)
	for hole in b.holes:
		_add_walls(md, hole, 0.0, h, h, facade)
	if flat:
		_add_roof(md, b, h, _plain(style.roof))
		_add_parapet(md, b.outer, h, _plain(style.trim))
		if details and RooftopDetails.FLAT_PROPS_ENABLED:
			RooftopDetails.add_flat(md, b, box, h, style)
	else:
		var ridge: float = RoofBuilder.ridge_height(box)
		RoofBuilder.add_pitched(md, box, h, ridge, style.roof_kind == BuildingStyle.Roof.HIP,
				_plain(style.roof), _plain(style.facade))
		if details and style.rand < RooftopDetails.CHIMNEY_SHARE:
			RooftopDetails.add_pitched(md, box, h, ridge, style)
	if details and style.shopfront and h >= AWNING_TOP + 0.5:
		_add_awnings(md, b.outer, style)


## Plain extruded prism (walls + flat cap) of [param b]'s footprint up to [param h]:
## used for the selection shell, which must cover any roof shape.
static func add_prism(md: MeshData, b: BuildingRecord, h: float) -> void:
	var col := Color(1, 1, 1, KIND_PLAIN)
	_add_walls(md, b.outer, 0.0, h, h, col)
	for hole in b.holes:
		_add_walls(md, hole, 0.0, h, h, col)
	_add_roof(md, b, h, col)


## Highest point of [param b]'s roof (ridge or parapet), without rooftop props.
## Special forms (domes, minarets) use the hall/wall height; the shell marks the body.
static func top_height(b: BuildingRecord) -> float:
	var h: float = maxf(b.height, 1.0)
	var spec: LandmarkSpec = LandmarkSpec.parse(b.landmark)
	if spec != null and b.form == "mosque":
		return spec.top()
	if b.form == "mosque":
		return FormBuilder.mosque_hall_height(b)
	if not b.form.is_empty():
		return h
	var box: OrientedBox = OrientedBox.of(b.outer)
	if BuildingStyle.of(b, box).roof_kind == BuildingStyle.Roof.FLAT:
		return h + PARAPET_H
	return h + RoofBuilder.ridge_height(box)


static func _plain(c: Color) -> Color:
	return Color(c.r, c.g, c.b, KIND_PLAIN)


## Vertical walls on every edge of [param ring] from [param y0] to [param y1].
## [param wall_h] is the cornice height passed to the facade shader in UV2.
static func _add_walls(md: MeshData, ring: PackedVector2Array, y0: float, y1: float, wall_h: float, col: Color) -> void:
	var n: int = ring.size()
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
		var a0 := Vector3(a.x, y0, a.y)
		var b0 := Vector3(b.x, y0, b.y)
		var a1 := Vector3(a.x, y1, a.y)
		var b1 := Vector3(b.x, y1, b.y)
		var u2 := Vector2(len, wall_h)
		tri(md, a0, b0, b1, nrm, col, Vector2(0, y0), Vector2(len, y0), Vector2(len, y1), u2)
		tri(md, a0, b1, a1, nrm, col, Vector2(0, y0), Vector2(len, y1), Vector2(0, y1), u2)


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
		tri(md, Vector3(p0.x, h, p0.y), Vector3(p1.x, h, p1.y), Vector3(p2.x, h, p2.y), Vector3.UP, col, p0, p1, p2)


## Inner face of the parapet: the footprint inset by PARAPET_INSET, walls facing the
## roof from [param h] to h + PARAPET_H. Skipped when the inset splits or vanishes.
static func _add_parapet(md: MeshData, outer: PackedVector2Array, h: float, col: Color) -> void:
	var inset: Array[PackedVector2Array] = Geometry2D.offset_polygon(outer, -PARAPET_INSET, Geometry2D.JOIN_MITER)
	if inset.size() != 1 or inset[0].size() < 3:
		return
	var ring: PackedVector2Array = inset[0]
	if PolygonUtils.signed_area(ring) > 0.0:
		ring.reverse()  # negative = faces point into the ring, towards the roof
	_add_walls(md, ring, h, h + PARAPET_H, 0.0, col)


## Striped awnings over the ground floor on every long enough facade edge.
static func _add_awnings(md: MeshData, ring: PackedVector2Array, style: BuildingStyle) -> void:
	var col: Color = AWNING_COLORS[int(style.rand * 997.0) % AWNING_COLORS.size()]
	col.a = KIND_AWNING
	var n: int = ring.size()
	for i in n:
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % n]
		var d: Vector2 = b - a
		var len: float = d.length()
		if len < AWNING_MIN_EDGE:
			continue
		var dir: Vector2 = d / len
		var out := Vector2(dir.y, -dir.x)
		var p0: Vector2 = a + dir * 0.6
		var p1: Vector2 = b - dir * 0.6
		var w: float = len - 1.2
		var top0 := Vector3(p0.x, AWNING_TOP, p0.y)
		var top1 := Vector3(p1.x, AWNING_TOP, p1.y)
		var e0: Vector2 = p0 + out * AWNING_DEPTH
		var e1: Vector2 = p1 + out * AWNING_DEPTH
		var y_low: float = AWNING_TOP - AWNING_DROP
		var low0 := Vector3(e0.x, y_low, e0.y)
		var low1 := Vector3(e1.x, y_low, e1.y)
		var slope_n: Vector3 = Vector3(out.x * AWNING_DROP, AWNING_DEPTH, out.y * AWNING_DROP).normalized()
		tri(md, top0, top1, low1, slope_n, col, Vector2(0, 1), Vector2(w, 1), Vector2(w, 0))
		tri(md, top0, low1, low0, slope_n, col, Vector2(0, 1), Vector2(w, 0), Vector2(0, 0))
		# Valance: short vertical strip at the front edge.
		var v0 := Vector3(e0.x, y_low - 0.25, e0.y)
		var v1 := Vector3(e1.x, y_low - 0.25, e1.y)
		var fn := Vector3(out.x, 0.0, out.y)
		tri(md, v0, v1, low1, fn, col, Vector2(0, 0), Vector2(w, 0), Vector2(w, 0))
		tri(md, v0, low1, low0, fn, col, Vector2(0, 0), Vector2(w, 0), Vector2(0, 0))


## Appends a road with its sidewalks (see [StreetBuilder], §13.6.2).
static func add_road(md: MeshData, r: RoadRecord) -> void:
	StreetBuilder.add_road(md, r)


## Adds a triangle with Godot's clockwise front-face winding for the given normal.
## [param u2] is the UV2 of all three vertices (wall data for the facade shader).
static func tri(md: MeshData, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color,
		ua: Vector2, ub: Vector2, uc: Vector2, u2: Vector2 = Vector2.ZERO) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var tv: Vector3 = b; b = c; c = tv
		var tu: Vector2 = ub; ub = uc; uc = tu
	# push_back (not append_array of literals): no temporary arrays per triangle.
	md.vertices.push_back(a)
	md.vertices.push_back(b)
	md.vertices.push_back(c)
	md.normals.push_back(n)
	md.normals.push_back(n)
	md.normals.push_back(n)
	md.colors.push_back(col)
	md.colors.push_back(col)
	md.colors.push_back(col)
	md.uvs.push_back(ua)
	md.uvs.push_back(ub)
	md.uvs.push_back(uc)
	md.uvs2.push_back(u2)
	md.uvs2.push_back(u2)
	md.uvs2.push_back(u2)


## Adds a triangle whose normal is its own geometric normal, flipped to point
## along [param hint] (e.g. up for roof slopes). UVs are the (x, z) positions.
static func tri_auto(md: MeshData, a: Vector3, b: Vector3, c: Vector3, hint: Vector3, col: Color) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	if n.dot(hint) < 0.0:
		n = -n
	tri(md, a, b, c, n, col, Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z))


## Concatenates buildings and roads into one surface's arrays (worker thread).
static func prepare_arrays(md: MeshData) -> void:
	if md.vertices.is_empty() and md.road_vertices.is_empty():
		md.surface = []
		return
	var verts := md.vertices.duplicate()
	verts.append_array(md.road_vertices)
	var normals := md.normals.duplicate()
	normals.append_array(md.road_normals)
	var colors := md.colors.duplicate()
	colors.append_array(md.road_colors)
	var uvs := md.uvs.duplicate()
	uvs.append_array(md.road_uvs)
	var uvs2 := md.uvs2.duplicate()
	uvs2.append_array(md.road_uvs2)
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_TEX_UV2] = uvs2
	md.surface = arr


## Creates the render mesh (main thread): one surface with buildings then roads.
## Buildings and roads share a material, so one surface means one draw call per
## chunk (plus one in the shadow pass), keeping the §11 draw-call budget.
## Uses the arrays from [method prepare_arrays] when the worker already built them.
static func to_array_mesh(md: MeshData, material: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if md.surface.is_empty():
		prepare_arrays(md)
	if md.surface.is_empty():
		return mesh
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, md.surface)
	mesh.surface_set_material(0, material)
	return mesh
