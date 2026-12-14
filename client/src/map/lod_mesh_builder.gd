class_name LodMeshBuilder
extends RefCounted
## Builds the far LOD mesh of one tile (TECHNICAL_ARCHITECTURE.md §13.4): every building
## is a plain prism in its facade colour with a flat top in its roof colour; green and
## water areas are flat. UV2.x holds the building's sub-chunk index (0..15) so the tile
## shader can hide the parts that loaded near chunks already draw.
##
## Pure and thread-safe: returns surface arrays for [method ArrayMesh.add_surface_from_arrays].

## Height of LOD areas: same layer as near-chunk areas (§13.6.2).
const AREA_Y: float = 0.03


## Surface arrays for [param tile]; empty Array when the tile has nothing to draw.
static func build(tile: LodTileReader.LodTile) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uv2 := PackedVector2Array()
	for b in tile.buildings:
		_add_building(b, verts, normals, colors, uv2)
	for a in tile.areas:
		_add_area(a, verts, normals, colors, uv2)
	if verts.is_empty():
		return []
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	return arr


## Facade and roof colours of a LOD building, following [BuildingStyle] from the id hash
## (the outline is a hull, so the rectangularity test is skipped).
static func colours(b: LodTileReader.LodBuilding) -> Array[Color]:
	var h: int = b.hash
	var facade: Color = BuildingStyle.CATEGORY_FACADE.get(b.category,
			BuildingStyle.FACADE_PALETTE[h % BuildingStyle.FACADE_PALETTE.size()])
	var area: float = absf(_signed_area(b.ring))
	var pitched: bool = b.category in BuildingStyle.PITCHED_CATEGORIES and not b.has_holes \
			and area <= BuildingStyle.PITCHED_MAX_AREA_M2 and b.height <= BuildingStyle.PITCHED_MAX_HEIGHT_M \
			and (h >> 12) % 8 != 0
	var roof: Color
	if pitched:
		roof = BuildingStyle.ROOF_PALETTE[(h >> 4) % BuildingStyle.ROOF_PALETTE.size()]
	else:
		roof = BuildingStyle.FLAT_ROOF.darkened(float((h >> 8) % 5) * 0.03)
	return [facade, roof]


static func _add_building(b: LodTileReader.LodBuilding, verts: PackedVector3Array,
		normals: PackedVector3Array, colors: PackedColorArray, uv2: PackedVector2Array) -> void:
	var n: int = b.ring.size()
	if n < 3:
		return
	var cols: Array[Color] = colours(b)
	var wall: Color = cols[0]
	var roof: Color = cols[1]
	wall.a = BuildingMeshBuilder.KIND_PLAIN
	roof.a = BuildingMeshBuilder.KIND_PLAIN
	var sub := Vector2(float(b.sub), 0.0)
	var ccw: bool = _signed_area(b.ring) > 0.0
	for k in n:
		var p0: Vector2 = b.ring[k]
		var p1: Vector2 = b.ring[(k + 1) % n]
		var d: Vector2 = p1 - p0
		if d.length_squared() < 1e-6:
			continue
		# Outward normal for a counter-clockwise ring in (x, z) is (d.y, -d.x).
		var o := Vector2(d.y, -d.x).normalized()
		if not ccw:
			o = -o
		var nrm := Vector3(o.x, 0.0, o.y)
		var a0 := Vector3(p0.x, 0.0, p0.y)
		var a1 := Vector3(p1.x, 0.0, p1.y)
		var b0 := Vector3(p0.x, b.height, p0.y)
		var b1 := Vector3(p1.x, b.height, p1.y)
		_tri(verts, normals, colors, uv2, a0, a1, b1, nrm, wall, sub)
		_tri(verts, normals, colors, uv2, a0, b1, b0, nrm, wall, sub)
	for k in range(1, n - 1):  # convex outline: a fan is enough
		_tri(verts, normals, colors, uv2,
				Vector3(b.ring[0].x, b.height, b.ring[0].y),
				Vector3(b.ring[k].x, b.height, b.ring[k].y),
				Vector3(b.ring[k + 1].x, b.height, b.ring[k + 1].y), Vector3.UP, roof, sub)


static func _add_area(a: LodTileReader.LodArea, verts: PackedVector3Array,
		normals: PackedVector3Array, colors: PackedColorArray, uv2: PackedVector2Array) -> void:
	if not StreetBuilder.AREA_COLORS.has(a.kind):
		return
	var idx: PackedInt32Array = Geometry2D.triangulate_polygon(a.ring)
	var col: Color = StreetBuilder.AREA_COLORS[a.kind]
	col.a = BuildingMeshBuilder.KIND_PLAIN
	var y: float = StreetBuilder.WATER_Y if a.kind == "water" else AREA_Y
	# UV2.y = 1 marks water: context tiles darken it but keep its colour (§13.11).
	var sub := Vector2(float(a.sub), 1.0 if a.kind == "water" else 0.0)
	for t in range(0, idx.size(), 3):
		var p0: Vector2 = a.ring[idx[t]]
		var p1: Vector2 = a.ring[idx[t + 1]]
		var p2: Vector2 = a.ring[idx[t + 2]]
		_tri(verts, normals, colors, uv2, Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y),
				Vector3(p2.x, y, p2.y), Vector3.UP, col, sub)


## Appends one triangle with Godot's clockwise front face toward [param n].
static func _tri(verts: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray,
		uv2: PackedVector2Array, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, sub: Vector2) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t: Vector3 = b; b = c; c = t
	verts.push_back(a)
	verts.push_back(b)
	verts.push_back(c)
	for k in 3:
		normals.push_back(n)
		colors.push_back(col)
		uv2.push_back(sub)


static func _signed_area(r: PackedVector2Array) -> float:
	var s: float = 0.0
	var n: int = r.size()
	for k in n:
		s += r[k].x * r[(k + 1) % n].y - r[(k + 1) % n].x * r[k].y
	return s * 0.5
