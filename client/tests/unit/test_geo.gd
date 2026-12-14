extends GutTest
## GeoProjection, ChunkCoord: must match the pipeline's shared fixture.

const FIXTURE := "../tools/osm-pipeline/test/fixtures/geo_projection.json"


func _fixture() -> Dictionary:
	var path: String = ProjectSettings.globalize_path("res://").path_join(FIXTURE)
	var json := JSON.new()
	assert_eq(json.parse(FileAccess.get_file_as_string(path)), OK, "fixture readable at %s" % path)
	return json.data


func test_matches_pipeline_fixture() -> void:
	var f: Dictionary = _fixture()
	var tol: float = f["tolerance_m"]
	for p: Dictionary in f["points"]:
		var xz: Vector2 = GeoProjection.project(p["lat"], p["lon"])
		assert_almost_eq(xz.x, float(p["x"]), tol, "x for %s,%s" % [p["lat"], p["lon"]])
		assert_almost_eq(xz.y, float(p["z"]), tol, "z for %s,%s" % [p["lat"], p["lon"]])


func test_unproject_roundtrip() -> void:
	# Round trip goes through single-precision metres: ~1e-7° (≈1 cm) is the expected limit.
	var ll: PackedFloat64Array = GeoProjection.unproject(GeoProjection.project(41.0086, 28.9802))
	assert_almost_eq(ll[0], 41.0086, 1e-6)
	assert_almost_eq(ll[1], 28.9802, 1e-6)


func test_north_is_negative_z() -> void:
	assert_lt(GeoProjection.project(AppConfig.WORLD_ORIGIN_LAT + 0.01, AppConfig.WORLD_ORIGIN_LON).y, 0.0)


func test_chunk_of_point() -> void:
	assert_eq(ChunkCoord.of_point(Vector2(0, 0), 250.0), Vector2i(0, 0))
	assert_eq(ChunkCoord.of_point(Vector2(249.99, 250.0), 250.0), Vector2i(0, 1))
	assert_eq(ChunkCoord.of_point(Vector2(-0.01, -250.0), 250.0), Vector2i(-1, -1))
	assert_eq(ChunkCoord.key(Vector2i(-1, 2)), "-1_2")


func test_chunk_distance() -> void:
	assert_eq(ChunkCoord.distance_to(Vector2i(0, 0), Vector2(100, 100), 250.0), 0.0)
	assert_almost_eq(ChunkCoord.distance_to(Vector2i(1, 0), Vector2(100, 100), 250.0), 150.0, 1e-6)
	assert_eq(ChunkCoord.center(Vector2i(-1, 0), 250.0), Vector2(-125, 125))
