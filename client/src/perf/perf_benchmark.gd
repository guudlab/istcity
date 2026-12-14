class_name PerfBenchmark
extends Node
## On-device benchmark (ROADMAP step 1.8): flies the camera along [CameraTour],
## records frame times, render counters, chunk timings and memory into
## [PerfStats], then emits [signal finished]. Player input is ignored meanwhile
## because the tour overwrites the camera target every frame.

signal finished(stats: PerfStats, report: String)

@export var camera: CameraController
@export var map_manager: MapManager
## Quality tier in force, named in the report (§13.7). Optional.
@export var quality: QualityManager
## Seconds skipped at the start so the first frames after the tap don't count.
@export var warmup_s: float = 1.0
## Tour speed multiplier (tests use a large value to finish quickly).
@export var speed: float = 1.0

var stats: PerfStats = null
var _tour: CameraTour = null
var _t: float = 0.0
var _saved: CameraState = null


func _ready() -> void:
	set_process(false)


## True while the tour runs.
func is_running() -> bool:
	return is_processing()


## Starts a run from the current view. No-op while running.
func start() -> void:
	if is_running() or camera == null or map_manager == null:
		return
	_saved = camera.target.copy()
	_tour = CameraTour.new(map_manager.bounds_xz())
	stats = PerfStats.new()
	map_manager.reset_timing_stats()
	_t = -warmup_s
	set_process(true)


func _process(delta: float) -> void:
	_t += delta * speed
	var s: CameraState = _tour.sample(maxf(_t, 0.0))
	camera.target.focus = s.focus
	camera.target.zoom_m = s.zoom_m
	camera.target.yaw_deg = s.yaw_deg
	camera.target.pitch_deg = AppConfig.CAMERA_DEFAULT_PITCH_DEG
	if _t < 0.0:
		return
	stats.add_frame(delta)
	stats.add_counters(
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		map_manager.resident_count())
	if _t >= _tour.duration():
		_finish()


func _finish() -> void:
	set_process(false)
	stats.max_build_ms = map_manager.max_build_ms
	stats.max_attach_ms = map_manager.max_attach_ms
	var peak: int = OS.get_static_memory_peak_usage()
	var video: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	if peak > 0:
		stats.peak_memory_mb = (peak + video) / 1048576.0
	camera.target = _saved
	var device: String = device_line()
	if quality != null:
		device += " | kalite " + quality.describe()
	finished.emit(stats, stats.report_text(device))


## "iPhone15,2 | mobile | Apple A16 GPU | 1179x2556 | iCityLive 0.1.0" style header.
static func device_line() -> String:
	return "%s | %s | %s | %dx%d | %s" % [
		OS.get_model_name(),
		RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(),
		DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y,
		BuildInfoLabel.format_info(
			str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
			BuildInfoLabel.read_commit(BuildInfoLabel.BUILD_INFO_PATH))]
