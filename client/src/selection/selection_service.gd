class_name SelectionService
extends Node
## Turns a confirmed tap/click into a building selection (TECHNICAL_ARCHITECTURE.md §6.6).
##
## Ray from the camera -> physics hit on the map_buildings layer -> nudge the hit
## point into the building -> [method MapManager.building_at]. Emits
## [signal EventBus.building_selected] or [signal EventBus.selection_cleared].
## It reads map data only; it never reads or writes ownership.
## Runs in _unhandled_input, so taps on UI controls never reach the map.

## Emitted locally with the full record (EventBus carries only the id).
signal selection_changed(record: BuildingRecord)

@export var camera: Camera3D
@export var map_manager: MapManager
## Ray length in metres (the orthographic camera sits ~1.5 km away).
@export var ray_length_m: float = 6000.0

## Currently selected record, or null.
var selected: BuildingRecord = null

var _tap := TapClassifier.new()
var _touch_count: int = 0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_touch_count += 1
			if _touch_count == 1 and not MapInputBlockers.blocks(get_tree(), t.position):
				_tap.press(t.position, Time.get_ticks_msec())
			else:
				_tap.cancel()
		else:
			_touch_count = maxi(_touch_count - 1, 0)
			if _tap.release(t.position, Time.get_ticks_msec()):
				select_at_screen(t.position)
	elif event is InputEventScreenDrag:
		_tap.move((event as InputEventScreenDrag).position)
	elif event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return  # synthesised from touch, already handled above
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_tap.press(mb.position, Time.get_ticks_msec())
		elif _tap.release(mb.position, Time.get_ticks_msec()):
			select_at_screen(mb.position)
	elif event is InputEventMouseMotion and _tap.is_active():
		_tap.move((event as InputEventMouseMotion).position)


## Selects the building under [param screen_pos], or clears the selection when
## nothing is there. Returns the selected record or null.
func select_at_screen(screen_pos: Vector2) -> BuildingRecord:
	var rec: BuildingRecord = pick(screen_pos)
	if rec == null:
		clear()
	else:
		select(rec)
	return rec


## Returns the building under [param screen_pos] without changing the selection.
func pick(screen_pos: Vector2) -> BuildingRecord:
	if camera == null or map_manager == null or not camera.is_inside_tree():
		return null
	var from: Vector3 = camera.project_ray_origin(screen_pos)
	var dir: Vector3 = camera.project_ray_normal(screen_pos)
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * ray_length_m, AppConfig.PHYSICS_LAYER_MAP_BUILDINGS)
	var hit: Dictionary = camera.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return null
	var p: Vector3 = hit["position"]
	var n: Vector3 = hit["normal"]
	# Walls sit exactly on the footprint edge: step 10 cm inside before the 2D lookup.
	var inside: Vector3 = p - n * 0.1
	var rec: BuildingRecord = map_manager.building_at(inside)
	if rec == null:
		rec = map_manager.building_at(p)
	return rec


## Selects [param rec] and notifies listeners. Re-selecting the same id is a no-op.
func select(rec: BuildingRecord) -> void:
	if selected != null and selected.id == rec.id:
		return
	selected = rec
	selection_changed.emit(rec)
	EventBus.building_selected.emit(rec.id)


## Clears the selection (no-op when nothing is selected).
func clear() -> void:
	if selected == null:
		return
	selected = null
	selection_changed.emit(null)
	EventBus.selection_cleared.emit()
