class_name DesktopCameraInput
extends Node
## Mouse + keyboard -> camera intents. Left/middle drag pans, right drag rotates
## (horizontal) and tilts (vertical), wheel zooms at the cursor, WASD/arrows pan,
## Q/E rotate, R/F tilt, +/- zoom, Home recentres. Runs in _unhandled_input so UI wins.

@export var controller: CameraController
@export var wheel_zoom_step: float = 0.88
@export var key_pan_px_per_s: float = 700.0
@export var key_rotate_deg_per_s: float = 90.0
@export var key_tilt_deg_per_s: float = 30.0
@export var rotate_deg_per_px: float = 0.3
@export var tilt_deg_per_px: float = 0.15

var _pan_button: int = 0
var _rotating: bool = false


func _unhandled_input(event: InputEvent) -> void:
	if controller == null:
		return
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return  # mouse events synthesised from touch; TouchCameraInput handles those
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					controller.zoom_at(wheel_zoom_step, mb.position)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					controller.zoom_at(1.0 / wheel_zoom_step, mb.position)
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE:
				_pan_button = mb.button_index if mb.pressed else 0
			MOUSE_BUTTON_RIGHT:
				_rotating = mb.pressed
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _rotating:
			controller.rotate_by(-mm.relative.x * rotate_deg_per_px)
			controller.tilt_by(mm.relative.y * tilt_deg_per_px)
		elif _pan_button != 0:
			controller.pan_screen(mm.relative)
	elif event is InputEventMagnifyGesture:  # macOS trackpad pinch
		var mg := event as InputEventMagnifyGesture
		controller.zoom_at(1.0 / maxf(mg.factor, 0.01), mg.position)
	elif event is InputEventPanGesture:  # trackpad two-finger scroll
		controller.pan_screen(-(event as InputEventPanGesture).delta * 8.0)
	elif event.is_action_pressed("camera_recenter"):
		controller.recenter()


func _process(delta: float) -> void:
	if controller == null:
		return
	var pan := Input.get_vector("camera_pan_right", "camera_pan_left", "camera_pan_back", "camera_pan_forward")
	if pan != Vector2.ZERO:
		controller.pan_screen(pan * key_pan_px_per_s * delta)
	var rot: float = Input.get_axis("camera_rotate_right", "camera_rotate_left")
	if rot != 0.0:
		controller.rotate_by(rot * key_rotate_deg_per_s * delta)
	var tilt: float = Input.get_axis("camera_tilt_down", "camera_tilt_up")
	if tilt != 0.0:
		controller.tilt_by(tilt * key_tilt_deg_per_s * delta)
	var zoom: float = Input.get_axis("camera_zoom_in", "camera_zoom_out")
	if zoom != 0.0:
		controller.zoom_at(pow(1.8, zoom * delta), get_viewport().get_visible_rect().size * 0.5)
