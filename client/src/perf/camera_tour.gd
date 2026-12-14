class_name CameraTour
extends RefCounted
## Scripted camera path for the benchmark: pans across the map, zooms in and
## out and turns a full circle, so every run exercises streaming the same way.
## Pure: [method sample] returns a [CameraState] for a time in seconds.

## One keyframe: time (s), focus as a fraction of the bounds, zoom width (m), yaw (deg).
const KEYS: Array = [
	[0.0, Vector2(0.5, 0.5), 320.0, 45.0],
	[6.0, Vector2(0.2, 0.25), 320.0, 45.0],
	[12.0, Vector2(0.8, 0.25), 140.0, 90.0],
	[18.0, Vector2(0.8, 0.75), 900.0, 180.0],
	[24.0, Vector2(0.2, 0.75), 1400.0, 270.0],
	[30.0, Vector2(0.5, 0.5), 320.0, 405.0],
]

var bounds := Rect2()


func _init(world_bounds: Rect2) -> void:
	bounds = world_bounds


## Tour length in seconds.
func duration() -> float:
	return KEYS[KEYS.size() - 1][0]


## Camera state at [param t] seconds (clamped to the tour).
func sample(t: float) -> CameraState:
	var s := CameraState.new()
	t = clampf(t, 0.0, duration())
	var i: int = 0
	while i < KEYS.size() - 2 and t > KEYS[i + 1][0]:
		i += 1
	var a: Array = KEYS[i]
	var b: Array = KEYS[i + 1]
	var u: float = smoothstep(0.0, 1.0, (t - a[0]) / (b[0] - a[0]))
	var f: Vector2 = (a[1] as Vector2).lerp(b[1], u)
	s.focus = bounds.position + bounds.size * f
	s.zoom_m = lerpf(a[2], b[2], u)
	s.yaw_deg = fposmod(lerpf(a[3], b[3], u), 360.0)
	return s
