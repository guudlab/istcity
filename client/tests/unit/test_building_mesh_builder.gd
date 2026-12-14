extends GutTest

func _rec(outer: Array, h: float = 10.0, holes: Array = [], cat: String = "residential") -> BuildingRecord:
	return BuildingRecord.from_dict({"id": "w1", "cat": cat, "h": h, "outer": outer, "holes": holes})


func _square() -> BuildingRecord:
	return _rec([[0, 0], [10, 0], [10, 10], [0, 10]])


func test_square_has_four_walls_and_a_roof() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _square())
	assert_eq(md.triangle_count(), 4 * 2 + 2)
	assert_eq(md.roof_failures, 0)
	assert_eq(md.normals.size(), md.vertices.size())
	assert_eq(md.colors.size(), md.vertices.size())


func test_heights() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _rec([[0, 0], [10, 0], [10, 10], [0, 10]], 17.5))
	var max_y: float = 0.0
	for v in md.vertices:
		max_y = maxf(max_y, v.y)
	assert_almost_eq(max_y, 17.5, 1e-6)


func test_wall_normals_point_outward() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _square())
	var center := Vector3(5, 0, 5)
	for i in range(0, md.vertices.size(), 3):
		var n: Vector3 = md.normals[i]
		if absf(n.y) > 0.5:
			assert_eq(n, Vector3.UP, "roof normal is up")
			continue
		var mid: Vector3 = (md.vertices[i] + md.vertices[i + 1] + md.vertices[i + 2]) / 3.0
		var out := Vector3(mid.x - center.x, 0, mid.z - center.z)
		assert_gt(n.dot(out), 0.0, "wall normal points away from the centre")


func test_triangles_are_clockwise_front_faces() -> void:
	# Godot culls counter-clockwise faces: geometric normal must oppose the shading normal.
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, _square())
	for i in range(0, md.vertices.size(), 3):
		var a: Vector3 = md.vertices[i]
		var g: Vector3 = (md.vertices[i + 1] - a).cross(md.vertices[i + 2] - a)
		assert_lt(g.dot(md.normals[i]), 0.0)


func test_courtyard_building() -> void:
	var r := _rec([[0, 0], [30, 0], [30, 30], [0, 30]], 10.0, [[[10, 10], [10, 20], [20, 20], [20, 10]]])
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, r)
	assert_eq(md.roof_failures, 0)
	# 8 wall quads + roof of a bridged 10-vertex polygon (8 triangles)
	assert_eq(md.triangle_count(), 8 * 2 + 8)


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
	var b: Array[BuildingRecord] = [_square()]
	var r: Array[RoadRecord] = [road]
	var mesh: ArrayMesh = BuildingMeshBuilder.to_array_mesh(BuildingMeshBuilder.build(b, r), MapMaterials.buildings())
	var md := BuildingMeshBuilder.build(b, r)
	assert_eq(mesh.get_surface_count(), 1, "one draw call per chunk")
	assert_eq(mesh.surface_get_array_len(0), md.vertices.size() + md.road_vertices.size())
