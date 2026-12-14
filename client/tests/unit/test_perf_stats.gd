extends GutTest
## PerfStats maths and budget table; CameraTour sampling.

func test_average_and_low() -> void:
	var s := PerfStats.new()
	for i in 99:
		s.add_frame(1.0 / 60.0)
	s.add_frame(0.1)  # one 100 ms hitch
	assert_almost_eq(s.average_fps(), 100.0 / (99.0 / 60.0 + 0.1), 0.01)
	assert_almost_eq(s.low_1pct_fps(), 10.0, 0.01)
	assert_almost_eq(s.worst_frame_ms(), 100.0, 0.01)
	assert_eq(s.hitch_count(), 1)


func test_empty_is_zero() -> void:
	var s := PerfStats.new()
	assert_eq(s.average_fps(), 0.0)
	assert_eq(s.low_1pct_fps(), 0.0)


func test_counters_keep_maxima() -> void:
	var s := PerfStats.new()
	s.add_counters(40, 100000, 9)
	s.add_counters(30, 200000, 12)
	assert_eq(s.max_draw_calls, 40)
	assert_eq(s.max_triangles, 200000)
	assert_eq(s.max_chunks, 12)


func test_budget_rows_flag_failures() -> void:
	var s := PerfStats.new()
	for i in 10:
		s.add_frame(1.0 / 60.0)
	s.add_counters(150, 1000, 5)
	var rows: Array = s.budget_rows()
	var by_name: Dictionary = {}
	for r in rows:
		by_name[r[0]] = r[3]
	assert_true(by_name["Ortalama FPS"])
	assert_false(by_name["Draw call"])
	assert_true(by_name["Yüklü chunk"])
	assert_false(by_name.has("Bellek (tepe)"), "unknown memory is omitted")
	s.peak_memory_mb = 200.0
	assert_eq(s.budget_rows().size(), rows.size() + 1)


func test_report_text_lists_every_row() -> void:
	var s := PerfStats.new()
	s.add_frame(0.016)
	var t: String = s.report_text("device")
	assert_true(t.begins_with("device\n"))
	assert_eq(t.split("\n").size(), 2 + s.budget_rows().size())


func test_tour_starts_and_ends_at_centre() -> void:
	var tour := CameraTour.new(Rect2(-100, -200, 400, 600))
	assert_eq(tour.sample(0.0).focus, Vector2(100, 100))
	assert_eq(tour.sample(tour.duration()).focus, Vector2(100, 100))
	assert_eq(tour.sample(-5.0).focus, Vector2(100, 100))


func test_tour_stays_in_bounds_and_zoom_range() -> void:
	var b := Rect2(-100, -200, 400, 600)
	var tour := CameraTour.new(b)
	var t: float = 0.0
	while t <= tour.duration():
		var s: CameraState = tour.sample(t)
		assert_true(b.grow(0.01).has_point(s.focus), "t=%s" % t)
		assert_between(s.zoom_m, AppConfig.CAMERA_MIN_WIDTH_M, AppConfig.CAMERA_MAX_WIDTH_M)
		assert_between(s.yaw_deg, 0.0, 360.0)
		t += 0.5
