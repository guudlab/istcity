extends GutTest
## Far LOD tiles (§13.4): reader against the pipeline's shared fixture, mesh builder,
## zoom-driven streaming policy and camera distance.

const FIXTURE_BIN := "../tools/osm-pipeline/test/fixtures/lod_v1.bin"
const FIXTURE_JSON := "../tools/osm-pipeline/test/fixtures/lod_v1.json"


func _path(rel: String) -> String:
	return ProjectSettings.globalize_path("res://").path_join(rel)


func _tile() -> LodTileReader.LodTile:
	return LodTileReader.decode(FileAccess.get_file_as_bytes(_path(FIXTURE_BIN)))


func test_decodes_shared_fixture() -> void:
	var json := JSON.new()
	assert_eq(json.parse(FileAccess.get_file_as_string(_path(FIXTURE_JSON))), OK)
	var exp: Dictionary = json.data
	var t := _tile()
	assert_not_null(t)
	assert_eq(t.coord, Vector2i(int(exp["tile"][0]), int(exp["tile"][1])))
	assert_eq(t.tile_chunks, 4)
	assert_eq(t.buildings.size(), (exp["buildings"] as Array).size())
	for k in t.buildings.size():
		var b: LodTileReader.LodBuilding = t.buildings[k]
		var e: Dictionary = exp["buildings"][k]
		assert_eq(b.hash, int(e["hash"]))
		assert_eq(b.category, e["cat"])
		assert_eq(b.sub, int(e["sub"]))
		assert_almost_eq(b.height, float(e["h"]), 0.051)
		assert_eq(b.has_holes, bool(e["holes"]))
		assert_eq(b.ring.size(), (e["ring"] as Array).size())
		for v in b.ring.size():
			assert_almost_eq(b.ring[v].x, float(e["ring"][v][0]), 0.051)
			assert_almost_eq(b.ring[v].y, float(e["ring"][v][1]), 0.051)
	assert_eq(t.areas.size(), 1)
	assert_eq(t.areas[0].kind, "park")
	assert_eq(t.areas[0].sub, 5)


func test_rejects_foreign_data() -> void:
	assert_null(LodTileReader.decode(PackedByteArray([1, 2, 3])))
	assert_null(LodTileReader.decode("ICK2xxxxxxxxxxxxxxxx".to_ascii_buffer()))


func test_mesh_builder_prisms_areas_and_sub_index() -> void:
	var arr: Array = LodMeshBuilder.build(_tile())
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
	# 5-gon: 10 wall + 3 roof; quad: 8 + 2; park triangle: 1.
	assert_eq(verts.size() / 3, 13 + 10 + 1)
	assert_eq(uv2.size(), verts.size())
	assert_eq(uv2[0].x, 3.0, "first building lives in sub-chunk 3")
	assert_eq(uv2[uv2.size() - 1].x, 5.0, "the park lives in sub-chunk 5")
	assert_eq(uv2[uv2.size() - 1].y, 0.0, "UV2.y marks water only (§13.11)")
	var top: float = 0.0
	for v in verts:
		top = maxf(top, v.y)
	assert_almost_eq(top, 24.5, 0.051)
	assert_eq(LodMeshBuilder.build(LodTileReader.LodTile.new()), [])


func test_mesh_faces_point_outward_and_up() -> void:
	var t := LodTileReader.LodTile.new()
	var b := LodTileReader.LodBuilding.new()
	b.ring = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	b.height = 6.0
	t.buildings.append(b)
	var arr: Array = LodMeshBuilder.build(t)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	for i in range(0, verts.size(), 3):
		var n: Vector3 = normals[i]
		var centre: Vector3 = (verts[i] + verts[i + 1] + verts[i + 2]) / 3.0
		if n.y < 0.5:
			assert_gt(n.dot(centre - Vector3(5, centre.y, 5)), 0.0, "wall normal points out")
		# Godot front faces are clockwise seen from the normal side.
		var face: Vector3 = (verts[i + 1] - verts[i]).cross(verts[i + 2] - verts[i])
		assert_lt(face.dot(n), 0.0)


func test_lod_colours_follow_building_style() -> void:
	var b := LodTileReader.LodBuilding.new()
	b.category = "religious"
	b.hash = 7
	assert_eq(LodMeshBuilder.colours(b)[0], BuildingStyle.CATEGORY_FACADE["religious"])
	b.category = "residential"
	b.ring = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	b.hash = 3 << 12
	assert_true(LodMeshBuilder.colours(b)[1] in BuildingStyle.ROOF_PALETTE, "small house: tiled roof")
	b.hash = 0
	assert_false(LodMeshBuilder.colours(b)[1] in BuildingStyle.ROOF_PALETTE, "one in eight stays flat")


func test_zoom_policy() -> void:
	assert_eq(ChunkStreamer.near_radius_for(90.0), AppConfig.NEAR_RADIUS_MIN_M)
	assert_eq(ChunkStreamer.near_radius_for(250.0), 462.5)
	assert_eq(ChunkStreamer.near_radius_for(320.0), AppConfig.NEAR_RADIUS_MAX_M)
	assert_eq(ChunkStreamer.near_radius_for(1500.0), AppConfig.NEAR_RADIUS_MAX_M)
	assert_eq(ChunkStreamer.near_radius_for(AppConfig.NEAR_MAX_WIDTH_M + 1.0), 0.0)
	assert_gt(ChunkStreamer.far_radius_for(6000.0), ChunkStreamer.far_radius_for(320.0))
	# Near budget (§13.4): the largest radius wants at most 25 chunks of 250 m,
	# wherever the focus sits inside its chunk.
	var s := ChunkStreamer.new()
	s.load_radius_m = AppConfig.NEAR_RADIUS_MAX_M
	for i in range(-10, 10):
		for j in range(-10, 10):
			s.available[Vector2i(i, j)] = true
	for f in [Vector2(0, 0), Vector2(62.5, 0), Vector2(125, 125), Vector2(30, 90)]:
		assert_lte(s.to_load(f, {}).size(), 25, "focus %s" % f)


func test_camera_distance_grows_with_zoom() -> void:
	assert_eq(CameraState.camera_distance_for(320.0), AppConfig.CAMERA_DISTANCE_M)
	assert_eq(CameraState.camera_distance_for(6000.0), 12000.0)
