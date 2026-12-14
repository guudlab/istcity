extends GutTest
## Runs the benchmark fast inside the real main scene and checks it reports.

func test_benchmark_runs_and_restores_camera() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child_autofree(main)
	await wait_process_frames(5)
	var bench: PerfBenchmark = main.get_node("PerfBenchmark")
	var cam: CameraController = main.get_node("CameraRig")
	var ui: PerfTestUI = main.get_node("UI/PerfTest")
	var before: Vector2 = cam.target.focus
	bench.speed = 60.0
	bench.warmup_s = 0.0
	watch_signals(bench)
	ui.start()
	assert_true(bench.is_running())
	await wait_for_signal(bench.finished, 10.0)
	assert_signal_emitted(bench, "finished")
	assert_false(bench.is_running())
	assert_gt(bench.stats.frame_ms.size(), 0)
	assert_gt(bench.stats.max_chunks, 0)
	assert_eq(cam.target.focus, before)
	assert_string_contains(ui.report, "Draw call")
	assert_true(ui.get_node("ResultCard").visible)
