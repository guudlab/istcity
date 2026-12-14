extends GutTest
## StreetBuilder (§13.6.2): sidewalks, asphalt, footways, areas, crossings; FormBuilder shapes.


func _road(cls: String, w: float) -> RoadRecord:
	return RoadRecord.from_dict({"id": "w9", "cls": cls, "w": w, "pts": [[0, 0], [100, 0], [100, 50]]})


func _ys(md: BuildingMeshBuilder.MeshData) -> Dictionary:
	var ys := {}
	for v in md.road_vertices:
		ys[snappedf(v.y, 0.001)] = true
	return ys


func test_traffic_road_has_sidewalk_under_asphalt() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	StreetBuilder.add_road(md, _road("primary", 10))
	assert_eq(md.road_vertices.size(), 2 * 2 * 2 * 3, "2 segments × (sidewalk + asphalt) × 2 triangles")
	assert_eq(_ys(md).keys().size(), 2)
	assert_true(_ys(md).has(snappedf(StreetBuilder.SIDEWALK_Y, 0.001)))
	assert_true(_ys(md).has(snappedf(StreetBuilder.ROAD_Y, 0.001)))
	assert_eq(md.road_uvs.size(), md.road_vertices.size())
	assert_eq(md.road_uvs2.size(), md.road_vertices.size())
	var asphalt: int = 0
	for i in md.road_vertices.size():
		if is_equal_approx(md.road_colors[i].a, BuildingMeshBuilder.KIND_ASPHALT):
			asphalt += 1
			assert_almost_eq(md.road_uvs2[i].x, 10.0, 1e-4, "UV2.x = road width for markings")
			assert_between(md.road_uvs[i].y, -5.0001, 5.0001, "UV.y = metres across")
	assert_eq(asphalt, 12)


func test_footway_is_paving_without_sidewalk() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	StreetBuilder.add_road(md, _road("footway", 2))
	assert_eq(md.road_vertices.size(), 2 * 2 * 3)
	assert_eq(_ys(md).keys(), [snappedf(StreetBuilder.FOOTWAY_Y, 0.001)])


func test_road_triangles_face_up_clockwise() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	StreetBuilder.add_road(md, _road("residential", 5))
	for i in range(0, md.road_vertices.size(), 3):
		var a: Vector3 = md.road_vertices[i]
		var g: Vector3 = (md.road_vertices[i + 1] - a).cross(md.road_vertices[i + 2] - a)
		assert_lt(g.y, 0.0)


func test_areas_by_kind() -> void:
	var md := BuildingMeshBuilder.MeshData.new()
	for kind in ["park", "water", "unknown"]:
		var a := AreaRecord.new()
		a.kind = kind
		a.ring = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
		StreetBuilder.add_area(md, a)
	assert_eq(md.road_vertices.size(), 2 * 2 * 3, "unknown kinds are skipped")
	assert_true(_ys(md).has(snappedf(StreetBuilder.WATER_Y, 0.001)))
	assert_true(_ys(md).has(snappedf(StreetBuilder.AREA_Y, 0.001)))


func test_crossing_spans_the_road() -> void:
	var p := MapPoint.new()
	p.kind = "crossing"
	p.pos = Vector2(50, 0)
	p.angle = 0.0
	p.width = 10.0
	var md := BuildingMeshBuilder.MeshData.new()
	StreetBuilder.add_crossing(md, p)
	assert_eq(md.road_vertices.size(), 6)
	var zmin: float = INF
	var zmax: float = -INF
	for v in md.road_vertices:
		zmin = minf(zmin, v.z)
		zmax = maxf(zmax, v.z)
		assert_almost_eq(v.y, StreetBuilder.CROSSING_Y, 1e-5)
	assert_almost_eq(zmax - zmin, 10.0, 1e-3, "across the full road width")
	var none := MapPoint.new()
	none.kind = "crossing"
	StreetBuilder.add_crossing(md, none)
	assert_eq(md.road_vertices.size(), 6, "no width: skipped")


func _mosque(area_side: float, h: float = 12.0) -> BuildingRecord:
	var s: float = area_side
	return BuildingRecord.from_dict({"id": "w7", "cat": "religious", "h": h, "form": "mosque",
		"outer": [[0, 0], [s, 0], [s, s * 0.8], [0, s * 0.8]]})


func test_mosque_has_dome_and_minarets() -> void:
	for side: float in [15.0, 40.0, 70.0]:
		var b: BuildingRecord = _mosque(side)
		var box: OrientedBox = OrientedBox.of(b.outer)
		var md := BuildingMeshBuilder.MeshData.new()
		BuildingMeshBuilder.add_building(md, b)
		var hall: float = FormBuilder.mosque_hall_height(b)
		var top: float = 0.0
		for v in md.vertices:
			top = maxf(top, v.y)
		assert_gt(top, hall + 10.0, "minarets rise well above the hall")
		var expected: int = FormBuilder.minaret_count(b.footprint_area())
		assert_eq(FormBuilder.minaret_positions(b, box, expected, 1.0, 0.3).size(), expected)
		for p in FormBuilder.minaret_positions(b, box, expected, 1.0, 0.3):
			assert_true(PolygonUtils.point_in_ring(p, b.outer), "minaret on the footprint")


func test_minaret_counts() -> void:
	assert_eq(FormBuilder.minaret_count(200.0), 1)
	assert_eq(FormBuilder.minaret_count(1500.0), 2)
	assert_eq(FormBuilder.minaret_count(5000.0), 4)


func test_dome_sits_on_the_roof_not_in_the_courtyard() -> void:
	# 60 × 30 mosque whose eastern half is an open courtyard.
	var b := BuildingRecord.from_dict({"id": "r1", "cat": "religious", "h": 12, "form": "mosque",
		"outer": [[0, 0], [60, 0], [60, 30], [0, 30]], "holes": [[[32, 3], [32, 27], [57, 27], [57, 3]]]})
	var c: Vector3 = FormBuilder.largest_inner_circle(b, OrientedBox.of(b.outer))
	assert_lt(c.x, 32.0, "dome centre over the prayer hall")
	assert_gt(c.z, 8.0)


func test_church_has_a_tall_tower_with_a_cross() -> void:
	var b := BuildingRecord.from_dict({"id": "w8", "cat": "religious", "h": 10, "form": "church",
		"outer": [[0, 0], [30, 0], [30, 14], [0, 14]]})
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, b)
	var top: float = 0.0
	for v in md.vertices:
		top = maxf(top, v.y)
	assert_gt(top, 10.0 + 7.0 + 5.0, "tower and cross above the nave ridge")


func test_ordinary_buildings_are_not_special() -> void:
	var b := BuildingRecord.from_dict({"id": "w9", "cat": "other", "h": 9, "outer": [[0, 0], [9, 0], [9, 9], [0, 9]]})
	assert_false(FormBuilder.add(BuildingMeshBuilder.MeshData.new(), b, OrientedBox.of(b.outer), BuildingStyle.of(b, null)))
