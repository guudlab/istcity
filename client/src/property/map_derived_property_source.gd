class_name MapDerivedPropertySource
extends PropertySource
## Read-only Phase 1 source: facts from the loaded map chunks only.
## It never fabricates owners or prices (TECHNICAL_ARCHITECTURE.md §6.3).

var _map: MapManager


func _init(map_manager: MapManager) -> void:
	_map = map_manager


func get_property(building_id: String) -> PropertyInfo:
	if _map == null:
		return null
	var rec: BuildingRecord = _map.building_by_id(building_id)
	return PropertyInfo.from_building(rec) if rec != null else null


func source_name() -> String:
	return "map"
