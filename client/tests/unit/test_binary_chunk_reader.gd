extends GutTest
## BinaryChunkReader: must decode the pipeline's shared fixture exactly (§13.2).

const FIXTURE_BIN := "../tools/osm-pipeline/test/fixtures/chunk_v2.bin"
const FIXTURE_JSON := "../tools/osm-pipeline/test/fixtures/chunk_v2.json"


func _path(rel: String) -> String:
	return ProjectSettings.globalize_path("res://").path_join(rel)


func _bytes() -> PackedByteArray:
	return FileAccess.get_file_as_bytes(_path(FIXTURE_BIN))


func _expected() -> Dictionary:
	var json := JSON.new()
	assert_eq(json.parse(FileAccess.get_file_as_string(_path(FIXTURE_JSON))), OK)
	return json.data


func _assert_ring(actual: PackedVector2Array, expected: Array, what: String) -> void:
	assert_eq(actual.size(), expected.size(), what + " size")
	for k in mini(actual.size(), expected.size()):
		assert_almost_eq(actual[k].x, float(expected[k][0]), 0.006, "%s[%d].x" % [what, k])
		assert_almost_eq(actual[k].y, float(expected[k][1]), 0.006, "%s[%d].z" % [what, k])


func test_decodes_shared_fixture() -> void:
	var c: ChunkSource.ChunkContent = BinaryChunkReader.decode(_bytes())
	assert_not_null(c)
	var e: Dictionary = _expected()
	assert_eq(c.coord, Vector2i(int(e["chunk"][0]), int(e["chunk"][1])))
	assert_eq(c.buildings.size(), (e["buildings"] as Array).size())
	for k in c.buildings.size():
		var b: BuildingRecord = c.buildings[k]
		var eb: Dictionary = e["buildings"][k]
		assert_eq(b.id, str(eb["id"]))
		assert_eq(b.category, str(eb["cat"]))
		assert_almost_eq(b.height, float(eb["h"]), 0.05)
		assert_eq(b.levels, int(eb["lv"]) if eb["lv"] != null else -1)
		assert_eq(b.display_name, str(eb.get("name", "")))
		assert_eq(b.address, str(eb.get("addr", "")))
		assert_eq(b.form, str(eb.get("form", "")))
		assert_eq(b.landmark, str(eb.get("lm", "")))
		assert_eq(b.use, str(eb["use"]))
		assert_almost_eq(b.frontage_m, float(eb["fr"]), 0.05)
		assert_eq(b.landmark_dist_m, -1.0 if eb["ld"] == null else float(eb["ld"]))
		assert_eq(b.eligible, bool(eb["el"]))
		_assert_ring(b.outer, eb["outer"], b.id + " outer")
		var holes: Array = eb.get("holes", [])
		assert_eq(b.holes.size(), holes.size(), b.id + " holes")
		for h in mini(b.holes.size(), holes.size()):
			_assert_ring(b.holes[h], holes[h], b.id + " hole")
	assert_eq(c.roads.size(), (e["roads"] as Array).size())
	for k in c.roads.size():
		var r: RoadRecord = c.roads[k]
		var er: Dictionary = e["roads"][k]
		assert_eq(r.id, str(er["id"]))
		assert_eq(r.road_class, str(er["cls"]))
		assert_almost_eq(r.width, float(er["w"]), 0.01)
		_assert_ring(r.points, er["pts"], r.id)


func test_decodes_areas_and_points() -> void:
	var c: ChunkSource.ChunkContent = BinaryChunkReader.decode(_bytes())
	var e: Dictionary = _expected()
	assert_eq(c.areas.size(), (e["areas"] as Array).size())
	for k in c.areas.size():
		assert_eq(c.areas[k].id, str(e["areas"][k]["id"]))
		assert_eq(c.areas[k].kind, str(e["areas"][k]["kind"]))
		_assert_ring(c.areas[k].ring, e["areas"][k]["ring"], c.areas[k].id)
	assert_eq(c.points.size(), (e["points"] as Array).size())
	for k in c.points.size():
		var ep: Dictionary = e["points"][k]
		assert_eq(c.points[k].kind, str(ep["kind"]))
		assert_almost_eq(c.points[k].pos.x, float(ep["p"][0]), 0.006)
		assert_almost_eq(c.points[k].pos.y, float(ep["p"][1]), 0.006)
		if ep.has("a"):
			assert_almost_eq(c.points[k].angle, float(ep["a"]), 0.001)
			assert_almost_eq(c.points[k].width, float(ep["w"]), 0.05)


func test_winding_survives_quantisation() -> void:
	var c: ChunkSource.ChunkContent = BinaryChunkReader.decode(_bytes())
	for b in c.buildings:
		assert_gt(PolygonUtils.signed_area(b.outer), 0.0, b.id)
		for h in b.holes:
			assert_lt(PolygonUtils.signed_area(h), 0.0, b.id + " hole")


func test_rejects_foreign_data() -> void:
	assert_null(BinaryChunkReader.decode("{\"schema\":1}".to_utf8_buffer()))
	assert_null(BinaryChunkReader.decode(PackedByteArray()))
	var bad_schema: PackedByteArray = _bytes()
	bad_schema.encode_u16(4, 2)
	assert_null(BinaryChunkReader.decode(bad_schema))


func test_rejects_truncated_and_trailing_data() -> void:
	var b: PackedByteArray = _bytes()
	assert_null(BinaryChunkReader.decode(b.slice(0, b.size() - 3)))
	assert_null(BinaryChunkReader.decode(b.slice(0, 40)))
	var longer: PackedByteArray = b.duplicate()
	longer.append(0)
	assert_null(BinaryChunkReader.decode(longer))
