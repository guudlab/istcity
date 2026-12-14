class_name BuildingSpatialIndex
extends RefCounted
## Uniform grid over building bounds for fast "which building is at (x, z)" lookups.

const CELL_SIZE_M: float = 25.0

var _cells: Dictionary = {}  # Vector2i -> PackedInt32Array of record indices
var _records: Array[BuildingRecord] = []
var _by_id: Dictionary = {}  # String -> BuildingRecord


## Indexes the given buildings (replaces any previous content).
func build(records: Array[BuildingRecord]) -> void:
	_records = records
	_cells.clear()
	_by_id.clear()
	for i in records.size():
		_by_id[records[i].id] = records[i]
		var r: Rect2 = PolygonUtils.bounds(records[i].outer)
		var c0 := Vector2i(floori(r.position.x / CELL_SIZE_M), floori(r.position.y / CELL_SIZE_M))
		var c1 := Vector2i(floori(r.end.x / CELL_SIZE_M), floori(r.end.y / CELL_SIZE_M))
		for cx in range(c0.x, c1.x + 1):
			for cz in range(c0.y, c1.y + 1):
				var key := Vector2i(cx, cz)
				if not _cells.has(key):
					_cells[key] = PackedInt32Array()
				var arr: PackedInt32Array = _cells[key]
				arr.append(i)
				_cells[key] = arr


## Returns the building whose footprint contains (x, z), or null.
func building_at(xz: Vector2) -> BuildingRecord:
	var key := Vector2i(floori(xz.x / CELL_SIZE_M), floori(xz.y / CELL_SIZE_M))
	if not _cells.has(key):
		return null
	for i: int in _cells[key]:
		var rec: BuildingRecord = _records[i]
		if PolygonUtils.point_in_polygon(xz, rec.outer, rec.holes):
			return rec
	return null


## Returns the record with map id [param id], or null.
func find(id: String) -> BuildingRecord:
	return _by_id.get(id)


## Number of indexed buildings.
func size() -> int:
	return _records.size()
