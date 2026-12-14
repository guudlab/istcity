extends GutTest
## CameraState math: screen <-> ground, pan, zoom-at-point, limits, smoothing.

const VP := Vector2(720, 1280)


func _state() -> CameraState:
	var s := CameraState.new()
	s.focus = Vector2(100, -50)
	return s


func test_screen_centre_is_focus() -> void:
	var s := _state()
	var g: Vector2 = s.screen_to_ground(VP * 0.5, VP)
	assert_almost_eq(g.x, 100.0, 1e-3)
	assert_almost_eq(g.y, -50.0, 1e-3)


func test_screen_width_matches_zoom() -> void:
	var s := _state()
	var left: Vector2 = s.screen_to_ground(Vector2(0, 640), VP)
	var right: Vector2 = s.screen_to_ground(Vector2(720, 640), VP)
	assert_almost_eq(left.distance_to(right), s.zoom_m, 1e-2)


func test_pan_keeps_ground_under_finger() -> void:
	var s := _state()
	var finger := Vector2(200, 900)
	var under: Vector2 = s.screen_to_ground(finger, VP)
	s.pan_by_screen(Vector2(80, -150), VP)
	var after: Vector2 = s.screen_to_ground(finger + Vector2(80, -150), VP)
	assert_almost_eq(after.x, under.x, 1e-2)
	assert_almost_eq(after.y, under.y, 1e-2)


func test_zoom_at_keeps_anchor_fixed() -> void:
	var s := _state()
	var anchor := Vector2(600, 300)
	var before: Vector2 = s.screen_to_ground(anchor, VP)
	s.zoom_at(0.5, anchor, VP)
	assert_almost_eq(s.zoom_m, AppConfig.CAMERA_DEFAULT_WIDTH_M * 0.5, 1e-3)
	var after: Vector2 = s.screen_to_ground(anchor, VP)
	assert_almost_eq(after.x, before.x, 1e-2)
	assert_almost_eq(after.y, before.y, 1e-2)


func test_limits() -> void:
	var s := _state()
	s.zoom_at(0.0001, VP * 0.5, VP)
	assert_eq(s.zoom_m, s.min_zoom_m)
	s.tilt_by(90)
	assert_eq(s.pitch_deg, s.max_pitch_deg)
	s.rotate_by(-90)
	assert_almost_eq(s.yaw_deg, 315.0, 1e-4)
	s.bounds = Rect2(-10, -10, 20, 20)
	s.clamp_to_limits()
	assert_eq(s.focus, Vector2(10, -10))


func test_smoothing_is_frame_rate_independent() -> void:
	var target := _state()
	target.focus = Vector2(500, 500)
	target.zoom_m = 800.0
	var a := CameraState.new()
	var b := CameraState.new()
	for i in 60:
		a.approach(target, 10.0, 1.0 / 60.0)
	for i in 30:
		b.approach(target, 10.0, 1.0 / 30.0)
	assert_almost_eq(a.focus.x, b.focus.x, 1e-3)
	assert_almost_eq(a.zoom_m, b.zoom_m, 1e-3)
	assert_almost_eq(a.focus.x, 500.0, 1.0, "converges within a second")


func test_yaw_smoothing_takes_short_way() -> void:
	var a := CameraState.new()
	a.yaw_deg = 350.0
	var t := CameraState.new()
	t.yaw_deg = 10.0
	a.approach(t, 10.0, 0.05)
	var y: float = fposmod(a.yaw_deg, 360.0)
	assert_true(y > 350.0 or y < 10.0, "moved across 0°, got %f" % y)


func test_two_finger_gestures() -> void:
	var pinch: TouchGesture = TouchGesture.from_points(Vector2(300, 600), Vector2(400, 600), Vector2(250, 600), Vector2(450, 600))
	assert_almost_eq(pinch.zoom_factor, 0.5, 1e-4, "spread = zoom in")
	assert_almost_eq(pinch.twist_deg, 0.0, 1e-4)
	var twist: TouchGesture = TouchGesture.from_points(Vector2(300, 600), Vector2(400, 600), Vector2(350, 550), Vector2(350, 650))
	assert_almost_eq(absf(twist.twist_deg), 90.0, 1e-3)
	var tilt: TouchGesture = TouchGesture.from_points(Vector2(300, 600), Vector2(400, 600), Vector2(300, 620), Vector2(400, 620))
	assert_almost_eq(tilt.tilt_px, 20.0, 1e-4)
	assert_eq(tilt.pan, Vector2.ZERO)
	var drag: TouchGesture = TouchGesture.from_points(Vector2(300, 600), Vector2(400, 600), Vector2(330, 600), Vector2(430, 600))
	assert_eq(drag.pan, Vector2(30, 0))


func _bounded(zoom: float) -> CameraState:
	var s := CameraState.new()
	s.aspect = 2868.0 / 1320.0
	s.zoom_m = zoom
	s.view_bounds = Rect2(-7000, -5200, 11330, 8340)  # peninsula context, §13.11
	return s


func test_view_never_leaves_view_bounds() -> void:
	var s := _bounded(800.0)
	for target: Vector2 in [Vector2(-50000, 0), Vector2(50000, 50000), Vector2(0, -50000)]:
		s.focus = target
		s.clamp_to_limits()
		var h: Vector2 = s.view_half_extents()
		assert_true(s.view_bounds.grow(0.01).encloses(Rect2(s.focus - h, h * 2.0)), "view inside bounds at %s" % target)
	var vp := Vector2(1320, 2868)
	var g: Vector2 = s.screen_to_ground(Vector2.ZERO, vp)
	assert_true(s.view_bounds.grow(0.01).has_point(g), "top-left corner shows map")


func test_zoom_out_stops_where_the_map_fits() -> void:
	var s := _bounded(6000.0)
	s.clamp_to_limits()
	assert_lt(s.zoom_m, 6000.0)
	assert_gt(s.zoom_m, 1500.0, "still a wide overview")
	var h: Vector2 = s.view_half_extents()
	assert_true(h.x * 2.0 <= s.view_bounds.size.x + 0.01 and h.y * 2.0 <= s.view_bounds.size.y + 0.01)
	var before: float = s.zoom_m
	s.zoom_at(2.0, Vector2(660, 1434), Vector2(1320, 2868))
	assert_almost_eq(s.zoom_m, before, 0.5, "pinch-out past the edge does nothing")
	gut.p("max zoom in view: %.0f m" % s.zoom_m)


func test_no_view_bounds_keeps_old_limits() -> void:
	var s := CameraState.new()
	s.zoom_m = 6000.0
	s.focus = Vector2(90000, 0)
	s.clamp_to_limits()
	assert_eq(s.zoom_m, 6000.0)
	assert_eq(s.focus, Vector2(90000, 0))
