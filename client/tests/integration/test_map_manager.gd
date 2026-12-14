extends GutTest
## Loads the real PoC region from res://data/map and checks streaming + lookup.

var _mm: MapManager


func before_each() -> void:
	_mm = MapManager.new()
	_mm.region_id = "historical_peninsula_poc"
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


func test_far_tiles_load_and_hide_under_near_chunks() -> void:
	assert_false((_mm.manifest.get("lod", {}) as Dictionary).is_empty(), "manifest lists LOD tiles")
	_mm.tile_streamer.load_radius_m = 100000.0
	_mm.load_all_blocking()
	assert_eq(_mm.tile_count(), (_mm.manifest["lod"]["tiles"] as Array).size())
	assert_gt(_mm.tile_triangles(), 1000)
	var t := Vector2i(int(_mm.manifest["lod"]["tiles"][0]["i"]), int(_mm.manifest["lod"]["tiles"][0]["j"]))
	var mask: int = _mm.tile_hide_mask(t)
	assert_ne(mask, 0, "resident chunks hide their part of the tile")
	var expected: int = 0
	for dj in 4:
		for di in 4:
			if _mm.streamer.available.has(Vector2i(t.x * 4 + di, t.y * 4 + dj)):
				expected |= 1 << (dj * 4 + di)
	assert_eq(mask, expected, "all chunks resident: every existing sub-chunk hidden")
	assert_false(_mm.is_far_view(), "no camera rig: never a far view")
