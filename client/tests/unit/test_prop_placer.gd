extends GutTest
## PropPlacer / PropLibrary: deterministic park scatter, caps and OSM-point props.


func _square(x0: float, z0: float, size: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, z0), Vector2(x0 + size, z0),
			Vector2(x0 + size, z0 + size), Vector2(x0, z0 + size)])


func _lib() -> PropLibrary:
	var lib := PropLibrary.new()
	var pm := PropLibrary.PropMesh.new()
	pm.vertices = PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 2, 0)])
	pm.normals = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	pm.colors = PackedColorArray([Color.GREEN, Color.GREEN, Color.GREEN])
	lib.meshes["tree"] = [pm]
	lib.meshes["lamp"] = [pm]
	return lib


func test_scatter_is_deterministic_and_inside() -> void:
	var ring := _square(0, 0, 60)
	var a := PropPlacer.scatter_in_polygon(ring, 42, 11.0, 500)
	var b := PropPlacer.scatter_in_polygon(ring, 42, 11.0, 500)
	assert_eq(a, b)
	assert_gt(a.size(), 15)
	for p in a:
		assert_true(Geometry2D.is_point_in_polygon(p, ring))
		assert_true(PropPlacer.distance_to_ring(p, ring) >= PropPlacer.PARK_EDGE_MARGIN)


func test_scatter_respects_cap_and_tiny_areas() -> void:
	assert_eq(PropPlacer.scatter_in_polygon(_square(0, 0, 200), 1, 11.0, 5).size(), 5)
	assert_eq(PropPlacer.scatter_in_polygon(_square(0, 0, 4), 1, 11.0, 50).size(), 0)
	assert_eq(PropPlacer.scatter_in_polygon(PackedVector2Array(), 1, 11.0, 50).size(), 0)


func test_distance_to_ring() -> void:
	assert_almost_eq(PropPlacer.distance_to_ring(Vector2(5, 3), _square(0, 0, 10)), 3.0, 1e-4)


func test_place_stamps_points_and_parks() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	var park := AreaRecord.new()
	park.id = "w1"; park.kind = "park"; park.ring = _square(0, 0, 50)
	var square := AreaRecord.new()
	square.id = "w2"; square.kind = "square"; square.ring = _square(100, 0, 50)
	var tree := MapPoint.new(); tree.kind = "tree"; tree.pos = Vector2(-20, 5)
	var lamp := MapPoint.new(); lamp.kind = "lamp"; lamp.pos = Vector2(-30, 5)
	var bench := MapPoint.new(); bench.kind = "bench"; bench.pos = Vector2(-40, 5)
	var n: int = PropPlacer.place(md, _lib(), [park, square] as Array[AreaRecord],
			[tree, lamp, bench] as Array[MapPoint])
	var in_park: int = PropPlacer.scatter_in_polygon(park.ring, "w1".hash(), PropPlacer.PARK_SPACING, 999).size()
	assert_eq(n, 1 + in_park, "OSM tree + park trees; lamps, benches and squares get nothing")
	assert_eq(md.vertices.size(), n * 3)
	assert_eq(md.uvs.size(), md.vertices.size())
	assert_eq(md.colors[0].a, BuildingMeshBuilder.KIND_PLAIN)


func test_place_caps_trees_and_handles_missing_library() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	var park := AreaRecord.new()
	park.id = "w9"; park.kind = "park"; park.ring = _square(0, 0, 400)
	var n: int = PropPlacer.place(md, _lib(), [park] as Array[AreaRecord], [] as Array[MapPoint])
	assert_eq(n, PropPlacer.MAX_TREES_PER_CHUNK)
	assert_eq(PropPlacer.place(md, null, [park] as Array[AreaRecord], [] as Array[MapPoint]), 0)


func test_normalise_scales_to_height_and_centres_base() -> void:
	var pm := PropLibrary.PropMesh.new()
	pm.vertices = PackedVector3Array([Vector3(2, 1, 2), Vector3(4, 1, 4), Vector3(3, 3, 3)])
	PropLibrary.normalise(pm, 6.0)
	assert_almost_eq(pm.vertices[0], Vector3(-3, 0, -3), Vector3.ONE * 1e-4)
	assert_almost_eq(pm.vertices[2].y, 6.0, 1e-4)


func test_kit_models_load() -> void:
	var lib := PropLibrary.load_default()
	assert_true(lib.has_kind("tree"))
	assert_false(lib.has_kind("lamp"), "street lamps were removed (Kaan, 14 Dec)")
	for pm: PropLibrary.PropMesh in lib.meshes["tree"]:
		assert_between(pm.triangle_count(), 20, 400)
		assert_eq(pm.colors.size(), pm.vertices.size())


func test_park_trees_avoid_roads_and_buildings() -> void:
	var road := RoadRecord.new()
	road.width = 4.0
	road.points = PackedVector2Array([Vector2(-10, 25), Vector2(70, 25)])
	var bld := BuildingRecord.new()
	bld.outer = _square(0, 0, 20)
	var roads: Array[RoadRecord] = [road]
	var blds: Array[BuildingRecord] = [bld]
	assert_false(PropPlacer.is_clear(Vector2(30, 26), roads, blds), "on the path")
	assert_false(PropPlacer.is_clear(Vector2(10, 10), roads, blds), "inside a building")
	assert_true(PropPlacer.is_clear(Vector2(40, 40), roads, blds))
	var park := AreaRecord.new()
	park.id = "w3"; park.kind = "park"; park.ring = _square(0, 0, 60)
	var md := BuildingMeshBuilder.MeshData.new()
	var n: int = PropPlacer.place(md, _lib(), [park] as Array[AreaRecord], [] as Array[MapPoint], roads, blds)
	var all: int = PropPlacer.scatter_in_polygon(park.ring, "w3".hash(), PropPlacer.PARK_SPACING, 999).size()
	assert_between(n, 1, all - 1)
	for i in range(0, md.vertices.size(), 3):
		var p := Vector2(md.vertices[i].x, md.vertices[i].z)
		assert_false(Geometry2D.is_point_in_polygon(p, bld.outer))
