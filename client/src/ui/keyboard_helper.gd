class_name KeyboardHelper
extends Node
## On-screen keyboard helper (iPhone feedback, 14 Dec 2026): a tap outside the
## focused text field closes the keyboard, and the keyboard height is announced on
## [signal EventBus.keyboard_height_changed] (canvas pixels) so pages and sheets
## can keep the field above it. Polls one engine value per frame, no allocations.

## Current keyboard height in canvas pixels (0 when closed).
static var height: float = 0.0

var _pending: Control = null
var _has_keyboard: bool = false


func _ready() -> void:
	_has_keyboard = DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD)
	set_process(_has_keyboard)


func _process(_delta: float) -> void:
	var h: float = to_canvas(float(DisplayServer.virtual_keyboard_get_height()),
		get_viewport().get_visible_rect().size.y, float(DisplayServer.window_get_size().y))
	if absf(h - height) > 0.5:
		height = h
		EventBus.keyboard_height_changed.emit(h)


func _input(event: InputEvent) -> void:
	var pos: Vector2
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		pos = (event as InputEventScreenTouch).position
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		pos = (event as InputEventMouseButton).position
	else:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if not is_text_field(owner) or owner.get_global_rect().has_point(pos):
		return
	# Decide after the GUI handled the tap: a tap on another field moves the focus there.
	_pending = owner
	_dismiss_if_unchanged.call_deferred()


## True for controls that open the keyboard.
static func is_text_field(c: Control) -> bool:
	return c is LineEdit or c is TextEdit


## Keyboard height in screen pixels → canvas pixels (pure, for tests).
static func to_canvas(screen_px: float, canvas_h: float, window_h: float) -> float:
	if screen_px <= 0.0 or window_h <= 0.0:
		return 0.0
	return screen_px * canvas_h / window_h


func _dismiss_if_unchanged() -> void:
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and owner == _pending:
		owner.release_focus()
		if _has_keyboard:
			DisplayServer.virtual_keyboard_hide()
	_pending = null
