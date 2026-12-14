extends GutTest
## SelectionService against the real PoC region: ray-selects a building from a
## top-down orthographic camera and clears on empty ground.

var _mm: MapManager
var _cam: Camera3D
var _sel: SelectionService
var _hl: SelectionHighlight


func before_each() -> void:
	_mm = MapManager.new()
	_mm.load_radius_m = 100000.0
	_mm.unload_radius_m = 200000.0
	add_child_autofree(_mm)
	_mm.load_all_blocking()
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = 60.0
	_cam.far = 2000.0
	add_child_autofree(_cam)
	_cam.rotation_degrees = Vector3(-90, 0, 0)
	_cam.make_current()
	_sel = SelectionService.new()
	_sel.camera = _cam
	_sel.map_manager = _mm
	add_child_autofree(_sel)
	_hl = SelectionHighlight.new()
	_hl.selection = _sel
	add_child_autofree(_hl)
	watch_signals(EventBus)


func _sample_building() -> BuildingRecord:
	var src := FileChunkSource.new("historical_peninsula_poc")
	for c in _mm.manifest["chunks"]:
		var content: ChunkSource.ChunkContent = src.load_chunk(Vector2i(c["i"], c["j"]))
		for rec in content.buildings:
			if rec.holes.is_empty() and rec.footprint_area() > 150.0 \
					and PolygonUtils.point_in_ring(PolygonUtils.centroid(rec.outer), rec.outer):
				return rec
	return null


func _look_at_xz(xz: Vector2) -> Vector2:
	_cam.global_position = Vector3(xz.x, 500.0, xz.y)
	return _cam.unproject_position(Vector3(xz.x, 0.0, xz.y))


func test_tap_on_building_selects_it() -> void:
	var rec: BuildingRecord = _sample_building()
	assert_not_null(rec)
	var screen: Vector2 = _look_at_xz(PolygonUtils.centroid(rec.outer))
	await wait_physics_frames(2)
	var got: BuildingRecord = _sel.select_at_screen(screen)
	assert_not_null(got)
	if got == null:
		return
	assert_eq(got.id, rec.id)
	assert_signal_emitted_with_parameters(EventBus, "building_selected", [rec.id])
	assert_true(_hl.visible)
	assert_not_null(_hl.mesh)


func test_tap_on_empty_ground_clears() -> void:
	var rec: BuildingRecord = _sample_building()
	_look_at_xz(PolygonUtils.centroid(rec.outer))
	await wait_physics_frames(2)
	_sel.select_at_screen(_cam.unproject_position(_cam.global_position * Vector3(1, 0, 1)))
	assert_not_null(_sel.selected)
	var outside: Vector2 = _look_at_xz(Vector2(20000.0, 20000.0))
	await wait_physics_frames(2)
	assert_null(_sel.select_at_screen(outside))
	assert_null(_sel.selected)
	assert_signal_emitted(EventBus, "selection_cleared")
	assert_false(_hl.visible)
