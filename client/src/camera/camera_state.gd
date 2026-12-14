class_name CameraState
extends RefCounted
## Pure camera state + math for the orthographic isometric rig (§6.5). No nodes,
## no input: fully unit-testable. Distances in metres, angles in degrees.

## Ground point the camera orbits, world (x, z).
var focus := Vector2.ZERO
## Rotation around the vertical axis.
var yaw_deg: float = AppConfig.CAMERA_DEFAULT_YAW_DEG
## Tilt below the horizon.
var pitch_deg: float = AppConfig.CAMERA_DEFAULT_PITCH_DEG
## Visible ground width (orthographic size, keep-width).
var zoom_m: float = AppConfig.CAMERA_DEFAULT_WIDTH_M

## Limits.
var min_zoom_m: float = AppConfig.CAMERA_MIN_WIDTH_M
var max_zoom_m: float = AppConfig.CAMERA_MAX_WIDTH_M
var min_pitch_deg: float = AppConfig.CAMERA_MIN_PITCH_DEG
var max_pitch_deg: float = AppConfig.CAMERA_MAX_PITCH_DEG
## Focus is kept inside these bounds (x, z); empty Rect2 = unbounded.
var bounds := Rect2()


func copy() -> CameraState:
	var s := CameraState.new()
	s.focus = focus
	s.yaw_deg = yaw_deg
	s.pitch_deg = pitch_deg
	s.zoom_m = zoom_m
	s.min_zoom_m = min_zoom_m
	s.max_zoom_m = max_zoom_m
	s.min_pitch_deg = min_pitch_deg
	s.max_pitch_deg = max_pitch_deg
	s.bounds = bounds
	return s


## Applies all limits. Yaw is wrapped to [0, 360).
func clamp_to_limits() -> void:
	zoom_m = clampf(zoom_m, min_zoom_m, max_zoom_m)
	pitch_deg = clampf(pitch_deg, min_pitch_deg, max_pitch_deg)
	yaw_deg = fposmod(yaw_deg, 360.0)
	if bounds.has_area():
		focus = Vector2(clampf(focus.x, bounds.position.x, bounds.end.x),
			clampf(focus.y, bounds.position.y, bounds.end.y))


## Rig orientation: yaw about +Y, then tilt about local +X.
func basis() -> Basis:
	return Basis(Vector3.UP, deg_to_rad(yaw_deg)) * Basis(Vector3.RIGHT, -deg_to_rad(pitch_deg))


## Camera world position for a given distance along the view axis.
func camera_position(distance: float) -> Vector3:
	return Vector3(focus.x, 0.0, focus.y) + basis().z * distance


## Metres per screen pixel for a viewport size (keep-width orthographic).
func metres_per_pixel(viewport: Vector2) -> float:
	return zoom_m / maxf(1.0, viewport.x)


## Ground point (x, z) seen at a screen pixel. Viewport origin is top-left.
func screen_to_ground(screen: Vector2, viewport: Vector2) -> Vector2:
	var b: Basis = basis()
	var mpp: float = metres_per_pixel(viewport)
	var off: Vector2 = (screen - viewport * 0.5) * mpp
	var origin: Vector3 = camera_position(1000.0) + b.x * off.x - b.y * off.y
	var fwd: Vector3 = -b.z
	var t: float = -origin.y / fwd.y
	var g: Vector3 = origin + fwd * t
	return Vector2(g.x, g.z)


## Moves the focus so the ground under the finger follows a screen drag.
func pan_by_screen(delta_px: Vector2, viewport: Vector2) -> void:
	var c: Vector2 = viewport * 0.5
	focus -= screen_to_ground(c + delta_px, viewport) - screen_to_ground(c, viewport)
	clamp_to_limits()


## Zooms by a factor (< 1 zooms in) keeping the ground under `anchor_px` fixed.
func zoom_at(factor: float, anchor_px: Vector2, viewport: Vector2) -> void:
	var before: Vector2 = screen_to_ground(anchor_px, viewport)
	zoom_m = clampf(zoom_m * factor, min_zoom_m, max_zoom_m)
	var after: Vector2 = screen_to_ground(anchor_px, viewport)
	focus += before - after
	clamp_to_limits()


## Rotates around the focus.
func rotate_by(delta_deg: float) -> void:
	yaw_deg += delta_deg
	clamp_to_limits()


## Changes the tilt within limits.
func tilt_by(delta_deg: float) -> void:
	pitch_deg += delta_deg
	clamp_to_limits()


## Frame-rate independent smoothing toward `target` (k = responsiveness, 1/s).
func approach(target: CameraState, k: float, delta: float) -> void:
	var a: float = 1.0 - exp(-k * delta)
	focus = focus.lerp(target.focus, a)
	zoom_m = lerpf(zoom_m, target.zoom_m, a)
	pitch_deg = lerpf(pitch_deg, target.pitch_deg, a)
	yaw_deg = rad_to_deg(lerp_angle(deg_to_rad(yaw_deg), deg_to_rad(target.yaw_deg), a))


## Camera distance along the view axis for a visible width of [param zoom_m]: far enough
## that the near edge of a wide orthographic view is not clipped (§13.4).
static func camera_distance_for(zoom_m: float) -> float:
	return maxf(AppConfig.CAMERA_DISTANCE_M, zoom_m * 2.0)
