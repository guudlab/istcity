extends GutTest
## SelectionService against the real PoC region: ray-selects a building from a
## top-down orthographic camera and clears on empty ground.

var _mm: MapManager
var _cam: Camera3D
var _sel: SelectionService
var _hl: SelectionHighlight


func before_each() -> void:
	_mm = MapManager.new()
	_mm.region_id = "historical_peninsula_poc"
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


func _touch(index: int, pos: Vector2, pressed: bool, gui_swallows: bool = false) -> void:
	var t := InputEventScreenTouch.new()
	t.index = index
	t.position = pos
	t.pressed = pressed
	_sel._input(t)
	if not gui_swallows:
		_sel._unhandled_input(t)


func _drag(index: int, pos: Vector2) -> void:
	var d := InputEventScreenDrag.new()
	d.index = index
	d.position = pos
	_sel._unhandled_input(d)


func test_touch_tap_selects_after_a_pinch_with_swallowed_releases() -> void:
	# Regression (Kaan, 14 Dec 2026): after selecting and pinching, taps stopped
	# selecting because the GUI swallowed a release and the finger count got stuck.
	var rec: BuildingRecord = _sample_building()
	var screen: Vector2 = _look_at_xz(PolygonUtils.centroid(rec.outer))
	_touch(0, screen, true)
	_touch(0, screen, false)
	assert_eq(_sel.selected.id if _sel.selected else "", rec.id, "first tap selects")
	_sel.clear()
	# Pinch: both releases land on the panel and the GUI consumes them.
	_touch(0, screen + Vector2(-50, 0), true)
	_touch(1, screen + Vector2(50, 0), true)
	_drag(0, screen + Vector2(-80, 0))
	_drag(1, screen + Vector2(80, 0))
	_touch(1, screen + Vector2(80, 0), false, true)
	_touch(0, screen + Vector2(-80, 0), false, true)
	assert_eq(_sel.touches_down(), 0)
	assert_null(_sel.selected, "a pinch never selects")
	_touch(0, screen, true)
	_touch(0, screen, false)
	assert_not_null(_sel.selected, "tap after the pinch selects again")


func test_second_finger_cancels_tap() -> void:
	var rec: BuildingRecord = _sample_building()
	var screen: Vector2 = _look_at_xz(PolygonUtils.centroid(rec.outer))
	_touch(0, screen, true)
	_touch(1, screen + Vector2(100, 0), true)
	_touch(1, screen + Vector2(100, 0), false)
	_touch(0, screen, false)
	assert_null(_sel.selected)
