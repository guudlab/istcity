extends GutTest

func _rec(outer: Array, h: float = 10.0, holes: Array = [], cat: String = "residential", id: String = "w1") -> BuildingRecord:
	return BuildingRecord.from_dict({"id": id, "cat": cat, "h": h, "outer": outer, "holes": holes})


func _flat(outer: Array, h: float = 10.0, holes: Array = []) -> BuildingRecord:
	# "public" never gets a pitched roof, shop awnings or (under 90 m²) rooftop props.
	return _rec(outer, h, holes, "public")


func _small_flat() -> BuildingRecord:
	return _flat([[0, 0], [9, 0], [9, 9], [0, 9]])


func test_flat_square_walls_roof_and_parapet() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _small_flat())
	# 4 outer walls + 2 roof triangles + 4 inner parapet walls; 81 m² has no props.
	assert_eq(md.triangle_count(), 4 * 2 + 2 + 4 * 2)
	assert_eq(md.roof_failures, 0)
	assert_eq(md.normals.size(), md.vertices.size())
	assert_eq(md.colors.size(), md.vertices.size())
	assert_eq(md.uvs.size(), md.vertices.size())
	assert_eq(md.uvs2.size(), md.vertices.size())


func test_flat_heights_include_parapet() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _flat([[0, 0], [9, 0], [9, 9], [0, 9]], 17.5))
	var max_y: float = 0.0
	for v in md.vertices:
		max_y = maxf(max_y, v.y)
	assert_almost_eq(max_y, 17.5 + BuildingMeshBuilder.PARAPET_H, 1e-5)


func test_outer_wall_normals_point_outward() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _small_flat())
	var center := Vector3(4.5, 0, 4.5)
	var outer_walls: int = 0
	for i in range(0, md.vertices.size(), 3):
		var n: Vector3 = md.normals[i]
		if absf(n.y) > 0.5:
			assert_eq(n, Vector3.UP, "roof normal is up")
			continue
		var mid: Vector3 = (md.vertices[i] + md.vertices[i + 1] + md.vertices[i + 2]) / 3.0
		var out := Vector3(mid.x - center.x, 0, mid.z - center.z)
		var on_facade: bool = minf(minf(mid.x, 9.0 - mid.x), minf(mid.z, 9.0 - mid.z)) < 0.01
		if on_facade:
			outer_walls += 1
			assert_gt(n.dot(out), 0.0, "facade normal points away from the centre")
		else:
			assert_lt(n.dot(out), 0.0, "parapet inner face points towards the roof")
	assert_eq(outer_walls, 8)


func test_triangles_are_clockwise_front_faces() -> void:
	# Godot culls counter-clockwise faces: geometric normal must oppose the shading normal.
	for rec: BuildingRecord in [_small_flat(), _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 9.0, [], "residential", "w5")]:
		var md := BuildingMeshBuilder.MeshData.new()
		BuildingMeshBuilder.add_building(md, rec)
		for i in range(0, md.vertices.size(), 3):
			var a: Vector3 = md.vertices[i]
			var g: Vector3 = (md.vertices[i + 1] - a).cross(md.vertices[i + 2] - a)
			assert_lt(g.dot(md.normals[i]), 0.0)


func test_courtyard_building() -> void:
	var r := _flat([[0, 0], [30, 0], [30, 30], [0, 30]], 10.0, [[[10, 10], [10, 20], [20, 20], [20, 10]]])
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, r)
	assert_eq(md.roof_failures, 0)
	# Holes never get pitched roofs; the courtyard walls are facades too.
	assert_eq(BuildingStyle.roof_for(r, OrientedBox.of(r.outer), 1 << 12), BuildingStyle.Roof.FLAT)
	var courtyard_walls: int = 0
	for i in range(0, md.vertices.size(), 3):
		var mid: Vector3 = (md.vertices[i] + md.vertices[i + 1] + md.vertices[i + 2]) / 3.0
		if absf(md.normals[i].y) < 0.1 and mid.x > 9.9 and mid.x < 20.1 and mid.z > 9.9 and mid.z < 20.1:
			courtyard_walls += 1
	assert_eq(courtyard_walls, 8)


func test_wall_uvs_feed_the_facade_shader() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _small_flat())
	var facade_tris: int = 0
	for i in range(0, md.vertices.size(), 3):
		if is_equal_approx(md.colors[i].a, BuildingMeshBuilder.KIND_FACADE):
			facade_tris += 1
			assert_almost_eq(md.uvs2[i].x, 9.0, 1e-4, "UV2.x = edge length")
			assert_almost_eq(md.uvs2[i].y, 10.0, 1e-4, "UV2.y = cornice height")
			for k in 3:
				assert_almost_eq(md.uvs[i + k].y, md.vertices[i + k].y, 1e-4, "UV.y = height")
				assert_between(md.uvs[i + k].x, 0.0, 9.0001, "UV.x along the edge")
	assert_eq(facade_tris, 8)


func test_shop_gets_awnings_and_shopfront_kind() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _rec([[0, 0], [20, 0], [20, 15], [0, 15]], 12.0, [], "retail"))
	var awning: int = 0
	var shop: int = 0
	for i in range(0, md.vertices.size(), 3):
		var k: float = md.colors[i].a
		if is_equal_approx(k, BuildingMeshBuilder.KIND_AWNING):
			awning += 1
			assert_between(md.vertices[i].y, BuildingMeshBuilder.AWNING_TOP - 0.8, BuildingMeshBuilder.AWNING_TOP + 0.01)
		elif is_equal_approx(k, BuildingMeshBuilder.KIND_SHOPFRONT):
			shop += 1
	assert_eq(awning, 4 * 4, "4 edges × (slope 2 + valance 2)")
	assert_eq(shop, 8)


func test_pitched_roof_rises_above_walls() -> void:
	# Find a small residential id whose hash picks a gable or hip roof.
	var rec: BuildingRecord = null
	for k in 50:
		var r := _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 9.0, [], "residential", "w%d" % k)
		if BuildingStyle.of(r, OrientedBox.of(r.outer)).roof_kind != BuildingStyle.Roof.FLAT:
			rec = r
			break
	assert_not_null(rec)
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, rec)
	var max_y: float = 0.0
	for v in md.vertices:
		max_y = maxf(max_y, v.y)
	var ridge: float = RoofBuilder.ridge_height(OrientedBox.of(rec.outer))
	assert_gt(max_y, 9.0 + ridge - 0.01, "ridge (plus chimney) above the walls")


func test_degenerate_footprint_does_not_crash() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _rec([[0, 0], [10, 0], [20, 0]]))
	assert_true(md.roof_failures >= 0)


func test_roads_are_flat_ribbons() -> void:
	var road := RoadRecord.from_dict({"id": "w9", "cls": "primary", "w": 10, "pts": [[0, 0], [100, 0], [100, 50]]})
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_road(md, road)
	assert_eq(md.road_vertices.size(), 2 * 2 * 3)
	for v in md.road_vertices:
		assert_almost_eq(v.y, BuildingMeshBuilder.ROAD_Y, 1e-6)


func test_array_mesh_surfaces() -> void:
	var road := RoadRecord.from_dict({"id": "w9", "cls": "primary", "w": 10, "pts": [[0, 0], [100, 0]]})
	var b: Array[BuildingRecord] = [_small_flat()]
	var r: Array[RoadRecord] = [road]
	var mesh: ArrayMesh = BuildingMeshBuilder.to_array_mesh(BuildingMeshBuilder.build(b, r), MapMaterials.buildings())
	var md := BuildingMeshBuilder.build(b, r)
	assert_eq(mesh.get_surface_count(), 1, "one draw call per chunk")
	assert_eq(mesh.surface_get_array_len(0), md.vertices.size() + md.road_vertices.size())
