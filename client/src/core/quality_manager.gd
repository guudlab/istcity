class_name QualityManager
extends Node
## Applies a [QualitySettings] tier to the scene and remembers the player's choice
## (TECHNICAL_ARCHITECTURE.md §13.7).
##
## Mode "auto" measures the first seconds after launch once per device (CPU and GPU
## frame cost, independent of vsync) and keeps the picked tier in
## [constant SETTINGS_PATH]; a manual choice from the settings sheet overrides it.

signal tier_changed(settings: QualitySettings, automatic: bool)

const SETTINGS_PATH: String = "user://settings.cfg"
const SECTION: String = "quality"
## Seconds to wait after launch before measuring (loading noise), and frames measured.
const WARMUP_S: float = 2.0
const MEASURE_FRAMES: int = 90

@export var sun: DirectionalLight3D
@export var map_manager: MapManager
## Settings file; tests point this elsewhere.
@export var settings_path: String = SETTINGS_PATH

var settings: QualitySettings = QualitySettings.for_tier(QualitySettings.Tier.HIGH)
## "auto" or a tier key.
var mode: String = "auto"

var _measuring: bool = false
var _wait_s: float = 0.0
var _samples := PackedFloat32Array()


func _ready() -> void:
	var cfg := ConfigFile.new()
	cfg.load(settings_path)
	mode = str(cfg.get_value(SECTION, "mode", "auto"))
	var t: int = QualitySettings.tier_from_key(mode)
	if t < 0:
		mode = "auto"
		t = QualitySettings.tier_from_key(str(cfg.get_value(SECTION, "auto_tier", "")))
	if t < 0:
		# First launch: start high and measure.
		t = QualitySettings.Tier.HIGH
		_start_measuring()
	apply(QualitySettings.for_tier(t))
	set_process(_measuring)


## True while the first-launch measurement runs.
func is_measuring() -> bool:
	return _measuring


## Player choice from the settings sheet: "auto" or a tier key. Saved at once.
func choose(new_mode: String) -> void:
	var t: int = QualitySettings.tier_from_key(new_mode)
	mode = new_mode if t >= 0 else "auto"
	_save("mode", mode)
	if t < 0:
		var cfg := ConfigFile.new()
		cfg.load(settings_path)
		t = QualitySettings.tier_from_key(str(cfg.get_value(SECTION, "auto_tier", "")))
		if t < 0:
			t = settings.tier
			_start_measuring()
	apply(QualitySettings.for_tier(t))


## "Yüksek (otomatik)" style text for the UI and the Perf testi report.
func describe() -> String:
	return "%s (%s)" % [QualitySettings.tier_label(settings.tier), "otomatik" if mode == "auto" else "elle"]


## Pushes [param q] to the sun, the viewport, the building material and the map.
func apply(q: QualitySettings) -> void:
	settings = q
	# The sun keeps shadow_enabled on every tier: switching it off changes how the
	# light is blended (the map turned ~30 % darker in the GL renderer). Low drops the
	# shadow casters instead (MapManager), so the shadow pass draws nothing.
	if sun != null and q.shadows:
		sun.directional_shadow_max_distance = q.shadow_max_distance
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.msaa_3d = q.msaa
		vp.scaling_3d_scale = render_scale_for(q)
	MapMaterials.buildings().set_shader_parameter("facade_detail", q.facade_detail)
	if map_manager != null:
		map_manager.apply_quality(q)
	tier_changed.emit(q, mode == "auto")


## Render scale actually used: the GL Compatibility renderer draws a scaled 3D
## buffer ~10 % darker, so it always renders at full size.
static func render_scale_for(q: QualitySettings) -> float:
	return 1.0 if RenderingServer.get_current_rendering_method() == "gl_compatibility" else q.render_scale


func _start_measuring() -> void:
	_measuring = true
	_wait_s = 0.0
	_samples.clear()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	set_process(true)


func _process(delta: float) -> void:
	if not _measuring:
		set_process(false)
		return
	_wait_s += delta
	if _wait_s < WARMUP_S:
		return
	var rid: RID = get_viewport().get_viewport_rid()
	var cpu: float = RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu()
	var gpu: float = RenderingServer.viewport_get_measured_render_time_gpu(rid)
	_samples.append(maxf(cpu, gpu))
	if _samples.size() < MEASURE_FRAMES:
		return
	_measuring = false
	set_process(false)
	RenderingServer.viewport_set_measure_render_time(rid, false)
	var t: QualitySettings.Tier = QualitySettings.auto_pick(_samples)
	_save("auto_tier", QualitySettings.tier_key(t))
	if mode == "auto":
		apply(QualitySettings.for_tier(t))


func _save(key: String, value: String) -> void:
	var cfg := ConfigFile.new()
	cfg.load(settings_path)
	cfg.set_value(SECTION, key, value)
	cfg.save(settings_path)
