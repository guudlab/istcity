class_name PropertyService
extends Node
## Facade the UI uses to read property facts. Listens to selection on the
## EventBus, asks its [PropertySource] and announces the answer one frame later
## (async-shaped, so swapping in a network source changes nothing for callers).

## A property is ready to show for the current selection.
signal property_ready(info: PropertyInfo)
## The selection was cleared or the property could not be found.
signal property_cleared()

var source: PropertySource

var _current_id: String = ""


func _ready() -> void:
	EventBus.building_selected.connect(request)
	EventBus.selection_cleared.connect(_on_cleared)


## Asks for [param building_id]; answers via [signal property_ready].
func request(building_id: String) -> void:
	_current_id = building_id
	_resolve.call_deferred(building_id)


## Id of the property being shown, or "".
func current_id() -> String:
	return _current_id


func _resolve(building_id: String) -> void:
	if building_id != _current_id:
		return  # superseded by a newer selection
	var info: PropertyInfo = source.get_property(building_id) if source != null else null
	if info == null:
		_current_id = ""
		property_cleared.emit()
	else:
		property_ready.emit(info)


func _on_cleared() -> void:
	_current_id = ""
	property_cleared.emit()
