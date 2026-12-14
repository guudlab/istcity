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
## The whole visible ground stays inside these bounds (x, z): the map has an edge you
## cannot pan or zoom past. Empty Rect2 = no limit. Wins over [member bounds].
var view_bounds := Rect2()
## Viewport height / width, for the visible ground footprint (set by the controller).
var aspect: float = 16.0 / 9.0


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
	s.view_bounds = view_bounds
	s.aspect = aspect
	return s


## Applies all limits. Yaw is wrapped to [0, 360).
func clamp_to_limits() -> void:
	zoom_m = clampf(zoom_m, min_zoom_m, max_zoom_m)
	pitch_deg = clampf(pitch_deg, min_pitch_deg, max_pitch_deg)
	yaw_deg = fposmod(yaw_deg, 360.0)
	if bounds.has_area():
		focus = Vector2(clampf(focus.x, bounds.position.x, bounds.end.x),
			clampf(focus.y, bounds.position.y, bounds.end.y))
	if view_bounds.has_area():
		_clamp_view()


## Half extents (x, z) of the axis-aligned box around the visible ground, at the
## current zoom, yaw, pitch and [member aspect].
func view_half_extents() -> Vector2:
	var vp := Vector2(1000.0, 1000.0 * aspect)
	var c: Vector2 = screen_to_ground(vp * 0.5, vp)
	var h := Vector2.ZERO
	for corner: Vector2 in [Vector2.ZERO, Vector2(vp.x, 0.0), vp, Vector2(0.0, vp.y)]:
		var d: Vector2 = (screen_to_ground(corner, vp) - c).abs()
		h = Vector2(maxf(h.x, d.x), maxf(h.y, d.y))
	return h


## Largest zoom width whose visible ground fits [member view_bounds] at this yaw and pitch.
func max_zoom_in_view() -> float:
	var h: Vector2 = view_half_extents()
	if h.x <= 0.0 or h.y <= 0.0:
		return max_zoom_m
	var fit: float = minf(view_bounds.size.x / (2.0 * h.x), view_bounds.size.y / (2.0 * h.y))
	return zoom_m * fit


func _clamp_view() -> void:
	# The footprint scales with the zoom, so shrink the zoom first, then slide the focus.
	zoom_m = maxf(min_zoom_m, minf(zoom_m, max_zoom_in_view()))
	var h: Vector2 = view_half_extents()
	var lo: Vector2 = view_bounds.position + h
	var hi: Vector2 = view_bounds.end - h
	focus = Vector2(clampf(focus.x, lo.x, maxf(lo.x, hi.x)), clampf(focus.y, lo.y, maxf(lo.y, hi.y)))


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
