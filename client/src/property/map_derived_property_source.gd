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
	if rec == null:
		return null
	var info := PropertyInfo.from_building(rec)
	var where: Array = _map.chunk_of_building(building_id)
	info.has_chunk = where[0]
	info.chunk = where[1]
	info.region = _map.region_id
	return info


func source_name() -> String:
	return "map"
