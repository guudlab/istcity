class_name CameraController
extends Node3D
## Reusable orthographic isometric camera rig (§6.5). Attach to the rig root with
## children Yaw/Pitch/Camera3D. Input nodes call the public API with intents;
## this node never reads raw input. Smooths `current` toward `target` every frame.

@export var smoothing: float = AppConfig.CAMERA_SMOOTHING

var target := CameraState.new()
var current := CameraState.new()
## Initial state used by [method recenter].
var home := CameraState.new()

@onready var _yaw: Node3D = $Yaw
@onready var _pitch: Node3D = $Yaw/Pitch
@onready var _camera: Camera3D = $Yaw/Pitch/Camera3D


func _ready() -> void:
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.keep_aspect = Camera3D.KEEP_WIDTH
	_camera.position = Vector3(0, 0, AppConfig.CAMERA_DISTANCE_M)
	target.focus = Vector2(global_position.x, global_position.z)
	current = target.copy()
	home = target.copy()
	_apply()
	EventBus.camera_focus_requested.connect(focus_on_aabb)


func _process(delta: float) -> void:
	current.approach(target, smoothing, delta)
	_apply()


## The Camera3D driven by this rig.
func camera() -> Camera3D:
	return _camera


## Keeps the focus inside world bounds (x, z).
func set_bounds(rect: Rect2) -> void:
	target.bounds = rect
	current.bounds = rect
	home.bounds = rect
	target.clamp_to_limits()


## Keeps the whole visible ground inside [param rect] (x, z): the edge of the drawn map
## (§13.11). Zoom-out and pan stop there.
func set_view_bounds(rect: Rect2) -> void:
	for s: CameraState in [target, current, home]:
		s.view_bounds = rect
		s.aspect = _aspect()
		s.clamp_to_limits()


func _aspect() -> float:
	var vp: Vector2 = _viewport_size()
	return vp.y / maxf(1.0, vp.x)


## Drag the map by a screen delta (pixels).
func pan_screen(delta_px: Vector2) -> void:
	target.aspect = _aspect()
	target.pan_by_screen(delta_px, _viewport_size())


## Zoom by factor (< 1 zooms in) around a screen point.
func zoom_at(factor: float, anchor_px: Vector2) -> void:
	target.aspect = _aspect()
	target.zoom_at(factor, anchor_px, _viewport_size())


func rotate_by(delta_deg: float) -> void:
	target.rotate_by(delta_deg)


func tilt_by(delta_deg: float) -> void:
	target.tilt_by(delta_deg)


## Smoothly frames a world box (e.g. a selected building).
func focus_on_aabb(box: AABB) -> void:
	var c: Vector3 = box.get_center()
	target.focus = Vector2(c.x, c.z)
	target.zoom_m = clampf(maxf(box.size.x, box.size.z) * 3.0 + 60.0, target.min_zoom_m, target.max_zoom_m)
	target.clamp_to_limits()


## Back to the initial view.
func recenter() -> void:
	target = home.copy()


## Jumps without smoothing (tests, teleports).
func snap() -> void:
	current = target.copy()
	_apply()


func _apply() -> void:
	global_position = Vector3(current.focus.x, 0.0, current.focus.y)
	_yaw.rotation = Vector3(0.0, deg_to_rad(current.yaw_deg), 0.0)
	_pitch.rotation = Vector3(-deg_to_rad(current.pitch_deg), 0.0, 0.0)
	_camera.size = current.zoom_m
	var d: float = CameraState.camera_distance_for(current.zoom_m)
	if not is_equal_approx(_camera.position.z, d):
		_camera.position = Vector3(0.0, 0.0, d)
		_camera.far = d * 2.0 + 1000.0


func _viewport_size() -> Vector2:
	return get_viewport().get_visible_rect().size
