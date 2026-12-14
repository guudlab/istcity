extends GutTest
## Context districts around the region (§13.11): streamed as dimmed far tiles from
## context/<I>_<J>.bin, never pickable, off on the low tier; ground dimmed outside the mask.

const FIXTURE_BIN := "../tools/osm-pipeline/test/fixtures/lod_v1.bin"


## Source with no near chunks and one context tile (the shared LOD fixture).
class ContextSource:
	extends ChunkSource
	var tile: LodTileReader.LodTile

	func load_manifest() -> Dictionary:
		return {
			"chunk_size_m": 250, "chunks": [], "lod": {"tile_chunks": 4, "tiles": []},
			"bounds_m": {"min_x": -100.0, "min_z": -100.0, "max_x": 100.0, "max_z": 100.0},
			"context": {"tile_chunks": 4, "tiles": [{"i": tile.coord.x, "j": tile.coord.y}]},
		}

	func load_context_tile(coord: Vector2i) -> LodTileReader.LodTile:
		return tile if coord == tile.coord else null


func _fixture() -> LodTileReader.LodTile:
	var path: String = ProjectSettings.globalize_path("res://").path_join(FIXTURE_BIN)
	return LodTileReader.decode(FileAccess.get_file_as_bytes(path))


func _manager() -> MapManager:
	var src := ContextSource.new()
	src.tile = _fixture()
	var mm := MapManager.new()
	mm.source = src
	add_child_autofree(mm)
	return mm


func test_context_tiles_load_dimmed_and_without_shadows() -> void:
	var mm := _manager()
	mm.context_streamer.load_radius_m = 100000.0
	mm.load_all_blocking()
	assert_eq(mm.context_count(), 1)
	assert_gt(mm.context_triangles(), 0)
	assert_eq(mm.tile_count(), 0, "context is its own layer")
	var mi := mm.get_node("Context_%s" % ChunkCoord.key(_fixture().coord)) as MeshInstance3D
	assert_not_null(mi)
	assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var mat := mi.mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(mat, MapMaterials.context_tile(), "one shared material")
	assert_eq(float(mat.get_shader_parameter("dim")), 1.0)
	assert_eq(MapMaterials.lod_tile().get_shader_parameter("dim"), null, "far tiles stay undimmed")


func test_context_never_picks() -> void:
	var mm := _manager()
	mm.context_streamer.load_radius_m = 100000.0
	mm.load_all_blocking()
	var b: LodTileReader.LodBuilding = _fixture().buildings[0]
	var c := Vector2.ZERO
	for p in b.ring:
		c += p / b.ring.size()
	assert_eq(mm.building_at(Vector3(c.x, 0.0, c.y)), null, "context buildings are not selectable")
	assert_eq(mm.raycast_building(Vector3(c.x, 500.0, c.y), Vector3.DOWN), null)


func test_low_tier_drops_context() -> void:
	var mm := _manager()
	mm.context_streamer.load_radius_m = 100000.0
	mm.load_all_blocking()
	assert_eq(mm.context_count(), 1)
	mm.apply_quality(QualitySettings.for_tier(QualitySettings.Tier.LOW))
	assert_eq(mm.context_count(), 0)
	assert_eq(MapManager.context_radius_for(500.0, mm.quality), -1.0)


func test_context_radius_has_a_floor() -> void:
	var hi := QualitySettings.for_tier(QualitySettings.Tier.HIGH)
	assert_eq(MapManager.context_radius_for(100.0, hi), AppConfig.CONTEXT_MIN_RADIUS_M)
	assert_eq(MapManager.context_radius_for(6000.0, hi), ChunkStreamer.far_radius_for(6000.0))


func test_region_ground_mask() -> void:
	var m := {"mask_m": [[0, 0], [10, 0], [10, 10]]}
	assert_eq(RegionGround.mask_from(m), PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10)]))
	assert_eq(RegionGround.mask_from({}).size(), 0)
	var big: Array = []
	for k in RegionGround.MAX_MASK_POINTS + 1:
		big.append([k, 0])
	assert_eq(RegionGround.mask_from({"mask_m": big}).size(), 0, "oversized mask is ignored")
	var mat := ShaderMaterial.new()
	mat.shader = load("res://src/map/shaders/ground_grid.gdshader")
	RegionGround.apply(mat, Rect2(-5, -5, 20, 20), RegionGround.mask_from(m))
	assert_true(mat.get_shader_parameter("use_region"))
	assert_eq(int(mat.get_shader_parameter("mask_n")), 3)
	assert_eq((mat.get_shader_parameter("mask_pts") as PackedVector2Array).size(), RegionGround.MAX_MASK_POINTS)
