class_name TapClassifier
extends RefCounted
## Pure tap-vs-drag classifier shared by touch and mouse input.
##
## A press becomes a tap when it is released within [member max_duration_ms],
## never moved further than [member max_move_px] from where it started, and no
## second finger joined in the meantime (that is a camera gesture).

## Largest finger/cursor travel, in pixels, that still counts as a tap.
var max_move_px: float = 14.0
## Longest press, in milliseconds, that still counts as a tap.
var max_duration_ms: int = 450

var _active: bool = false
var _start := Vector2.ZERO
var _start_ms: int = 0
var _cancelled: bool = false


## Starts tracking a press at [param pos] (screen px) at time [param now_ms].
func press(pos: Vector2, now_ms: int) -> void:
	_active = true
	_cancelled = false
	_start = pos
	_start_ms = now_ms


## Feeds a move; cancels the tap once travel exceeds the threshold.
func move(pos: Vector2) -> void:
	if _active and pos.distance_to(_start) > max_move_px:
		_cancelled = true


## Cancels the current press (for example, a second finger touched down).
func cancel() -> void:
	if _active:
		_cancelled = true


## Ends the press; returns true when it was a tap.
func release(pos: Vector2, now_ms: int) -> bool:
	if not _active:
		return false
	_active = false
	if _cancelled:
		return false
	if pos.distance_to(_start) > max_move_px:
		return false
	return now_ms - _start_ms <= max_duration_ms


## True while a press is being tracked.
func is_active() -> bool:
	return _active
