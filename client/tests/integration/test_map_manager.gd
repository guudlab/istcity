extends GutTest
## Loads the real PoC region from res://data/map and checks streaming + lookup.

var _mm: MapManager


func before_each() -> void:
	_mm = MapManager.new()
	_mm.load_radius_m = 100000.0
	_mm.unload_radius_m = 200000.0
	add_child_autofree(_mm)


func test_manifest_loaded() -> void:
	assert_false(_mm.manifest.is_empty())
	assert_string_contains(str(_mm.manifest.get("attribution")), "OpenStreetMap")
	assert_gt(_mm.bounds_xz().size.x, 500.0)


func test_all_chunks_load_and_lookup_works() -> void:
	_mm.load_all_blocking()
	assert_eq(_mm.resident_count(), (_mm.manifest["chunks"] as Array).size())
	assert_gt(_mm.resident_triangles(), 10000)
	var src := FileChunkSource.new("historical_peninsula_poc")
	var first: Dictionary = _mm.manifest["chunks"][0]
	var content: ChunkSource.ChunkContent = src.load_chunk(Vector2i(first["i"], first["j"]))
	var probes: int = 0
	for rec in content.buildings:
		if not rec.holes.is_empty():
			continue
		var c: Vector2 = PolygonUtils.centroid(rec.outer)
		if not PolygonUtils.point_in_ring(c, rec.outer):
			continue  # concave footprint whose centroid falls outside
		var found: BuildingRecord = _mm.building_at(Vector3(c.x, 0, c.y))
		assert_not_null(found, rec.id)
		if found != null:
			assert_eq(found.id, rec.id)
		probes += 1
		if probes >= 20:
			break
	assert_gt(probes, 0)


func test_unload_frees_chunks() -> void:
	_mm.load_all_blocking()
	var before: int = _mm.resident_count()
	_mm.unload_radius_m = -1.0
	_mm.streamer.unload_radius_m = -1.0
	_mm.load_radius_m = -1.0
	_mm.streamer.load_radius_m = -1.0
	_mm._process(0.0)
	assert_gt(before, 0)
	assert_eq(_mm.resident_count(), 0)


func test_building_by_id() -> void:
	_mm.load_all_blocking()
	var first: Dictionary = _mm.manifest["chunks"][0]
	var content: ChunkSource.ChunkContent = FileChunkSource.new("historical_peninsula_poc").load_chunk(Vector2i(first["i"], first["j"]))
	var id: String = content.buildings[0].id
	assert_eq(_mm.building_by_id(id).id, id)
	assert_null(_mm.building_by_id("does-not-exist"))
	var info: PropertyInfo = MapDerivedPropertySource.new(_mm).get_property(id)
	assert_eq(info.building_id, id)
	assert_false(info.ownership_available)
