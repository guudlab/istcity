extends GutTest
## Landmark overrides (§13.5): spec parsing, landmark mosques, panel flag.

const SULTANAHMET := "hall=22;dome=11.7,43;half=4;min=6,64"


func _landmark(spec: String) -> BuildingRecord:
	return BuildingRecord.from_dict({"id": "r1", "cat": "religious", "h": 43, "form": "mosque", "lm": spec,
		"outer": [[0, 0], [70, 0], [70, 64], [0, 64]]})


func test_parse_spec() -> void:
	var s: LandmarkSpec = LandmarkSpec.parse(SULTANAHMET)
	assert_not_null(s)
	assert_eq(s.hall, 22.0)
	assert_eq(s.dome_r, 11.7)
	assert_eq(s.dome_top, 43.0)
	assert_eq(s.half_domes, 4)
	assert_eq(s.minarets, 6)
	assert_eq(s.minaret_h, 64.0)
	assert_eq(s.top(), 43.0)
	assert_eq(LandmarkSpec.parse("hall=85").top(), 85.0)
	assert_null(LandmarkSpec.parse(""))
	assert_null(LandmarkSpec.parse("dome=3"))
	assert_null(LandmarkSpec.parse("hall=10;dome=5"))
	assert_not_null(LandmarkSpec.parse("hall=10;future=1"), "unknown keys are ignored")


func test_landmark_mosque_uses_real_sizes() -> void:
	var b := _landmark(SULTANAHMET)
	assert_true(b.is_landmark())
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(md, b)
	var top: float = 0.0
	var dome_top: float = 0.0
	for v in md.vertices:
		top = maxf(top, v.y)
		if v.y < 45.0:  # below the minaret balconies (46 m)
			dome_top = maxf(dome_top, v.y)
	assert_almost_eq(top, 64.0, 0.01, "minarets reach the given height")
	assert_almost_eq(dome_top, 43.0, 0.5, "dome top at the given height")
	assert_eq(BuildingMeshBuilder.top_height(b), 43.0, "picking/selection up to the dome")


func test_six_minarets_all_on_the_footprint() -> void:
	var b := _landmark(SULTANAHMET)
	var box := OrientedBox.of(b.outer)
	var sites: PackedVector2Array = FormBuilder.minaret_positions(b, box, 6, 1.5, 0.0)
	assert_eq(sites.size(), 6)
	for p in sites:
		assert_true(PolygonUtils.point_in_ring(p, b.outer))
	assert_eq(FormBuilder.minaret_positions(b, box, 0, 1.5, 0.0).size(), 0)


func test_minarets_stand_free_on_an_irregular_footprint() -> void:
	# A plus shape: its box corners are far outside the walls (like Ayasofya's buttresses).
	var b := BuildingRecord.from_dict({"id": "w1", "cat": "religious", "h": 30, "form": "mosque",
		"outer": [[30, 0], [40, 0], [40, 30], [70, 30], [70, 40], [40, 40], [40, 70], [30, 70],
			[30, 40], [0, 40], [0, 30], [30, 30]]})
	var box := OrientedBox.of(b.outer)
	assert_eq(FormBuilder.minaret_positions(b, box, 4, 2.0, 0.0).size(), 4, "every requested minaret is placed")


func test_landmark_without_minarets_has_none() -> void:
	var with_min := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(with_min, _landmark("hall=10;dome=8.5,17;min=1,30"))
	var none := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_building(none, _landmark("hall=10;dome=8.5,17"))
	var top: float = 0.0
	for v in none.vertices:
		top = maxf(top, v.y)
	assert_almost_eq(top, 17.0, 0.5)
	assert_lt(none.vertices.size(), with_min.vertices.size())


func test_property_info_marks_landmarks() -> void:
	assert_true(PropertyInfo.from_building(_landmark(SULTANAHMET)).landmark)
	var plain := BuildingRecord.from_dict({"id": "w2", "outer": [[0, 0], [5, 0], [5, 5], [0, 5]]})
	assert_false(PropertyInfo.from_building(plain).landmark)
