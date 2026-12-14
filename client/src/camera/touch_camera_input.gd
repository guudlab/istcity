class_name TouchCameraInput
extends Node
## Multi-touch -> camera intents: one finger drags the map; two fingers pinch to
## zoom (at the midpoint), twist to rotate, and drag vertically together to tilt.

@export var controller: CameraController
@export var tilt_deg_per_px: float = 0.12

var _touches: Dictionary = {}  # index -> Vector2


func _unhandled_input(event: InputEvent) -> void:
	if controller == null:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_touches[t.index] = t.position
		else:
			_touches.erase(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if not _touches.has(d.index):
			_touches[d.index] = d.position - d.relative
		var prev: Dictionary = _touches.duplicate()
		_touches[d.index] = d.position
		if _touches.size() == 1:
			controller.pan_screen(d.relative)
		elif _touches.size() >= 2:
			var ids: Array = _touches.keys()
			ids.sort()
			var a: int = ids[0]
			var b: int = ids[1]
			var g: TouchGesture = TouchGesture.from_points(prev[a], prev[b], _touches[a], _touches[b])
			if g.zoom_factor != 1.0:
				controller.zoom_at(g.zoom_factor, g.midpoint)
			if g.twist_deg != 0.0:
				controller.rotate_by(g.twist_deg)
			if g.tilt_px != 0.0:
				controller.tilt_by(g.tilt_px * tilt_deg_per_px)
			if g.pan != Vector2.ZERO:
				controller.pan_screen(g.pan)
