extends GutTest
## ChunkStreamer, BuildingSpatialIndex, BuildingRecord parsing.


func _streamer() -> ChunkStreamer:
	var s := ChunkStreamer.new()
	s.chunk_size = 250.0
	s.load_radius_m = 300.0
	s.unload_radius_m = 500.0
	for i in range(-5, 6):
		for j in range(-5, 6):
			s.available[Vector2i(i, j)] = true
	return s


func test_to_load_is_nearest_first_and_within_radius() -> void:
	var s := _streamer()
	var l: Array[Vector2i] = s.to_load(Vector2(125, 125), {})
	assert_eq(l[0], Vector2i(0, 0))
	for c in l:
		assert_lte(ChunkCoord.distance_to(c, Vector2(125, 125), 250.0), 300.0)
	assert_eq(l.size(), 9, "3x3 ring around the centre chunk")


func test_hysteresis() -> void:
	var s := _streamer()
	var resident := {Vector2i(2, 0): true, Vector2i(4, 0): true}
	var u: Array[Vector2i] = s.to_unload(Vector2(125, 125), resident)
	assert_false(u.has(Vector2i(2, 0)), "375 m away: beyond load radius but kept")
	assert_true(u.has(Vector2i(4, 0)), "875 m away: unloaded")


func test_only_available_chunks_load() -> void:
	var s := _streamer()
	s.available = {Vector2i(0, 0): true}
	assert_eq(s.to_load(Vector2(125, 125), {}), [Vector2i(0, 0)] as Array[Vector2i])


func test_spatial_index_lookup() -> void:
	var a: BuildingRecord = BuildingRecord.from_dict({"id": "a", "outer": [[0, 0], [10, 0], [10, 10], [0, 10]]})
	var b: BuildingRecord = BuildingRecord.from_dict({"id": "b", "outer": [[40, 40], [90, 40], [90, 90], [40, 90]]})
	var idx := BuildingSpatialIndex.new()
	idx.build([a, b] as Array[BuildingRecord])
	assert_eq(idx.building_at(Vector2(5, 5)).id, "a")
	assert_eq(idx.building_at(Vector2(80, 80)).id, "b")
	assert_null(idx.building_at(Vector2(20, 20)))


func test_record_parsing() -> void:
	var r: BuildingRecord = BuildingRecord.from_dict({"id": "r1", "cat": "religious", "h": 25, "lv": null,
		"outer": [[0, 0], [30, 0], [30, 30], [0, 30]], "holes": [[[10, 10], [10, 20], [20, 20], [20, 10]]],
		"name": "Test Camii"})
	assert_eq(r.category, "religious")
	assert_eq(r.levels, -1)
	assert_eq(r.holes.size(), 1)
	assert_almost_eq(r.footprint_area(), 800.0, 1e-6)
	assert_null(BuildingRecord.from_dict({"id": "x", "outer": [[0, 0], [1, 1]]}))
