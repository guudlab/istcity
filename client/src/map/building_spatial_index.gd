class_name BuildingSpatialIndex
extends RefCounted
## Uniform grid over building bounds for fast "which building is at (x, z)" lookups
## and for analytic ray picking against building prisms (§13.3).

const CELL_SIZE_M: float = 25.0

var _cells: Dictionary = {}  # Vector2i -> PackedInt32Array of record indices
var _records: Array[BuildingRecord] = []
var _by_id: Dictionary = {}  # String -> BuildingRecord
## Bounds of all indexed prisms (x, 0..max height, z); empty when nothing is indexed.
var aabb := AABB()


## Indexes the given buildings (replaces any previous content).
func build(records: Array[BuildingRecord]) -> void:
	_records = records
	_cells.clear()
	_by_id.clear()
	aabb = AABB()
	for i in records.size():
		_by_id[records[i].id] = records[i]
		var r: Rect2 = PolygonUtils.bounds(records[i].outer)
		var box := AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, records[i].height, r.size.y))
		aabb = box if i == 0 else aabb.merge(box)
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


## First building hit by the ray [param origin] + t·[param dir] (t ≥ 0).
## Returns [code]{"record": BuildingRecord, "t": float}[/code], or an empty dictionary.
## Walks the grid cells under the part of the ray between the tallest roof and the ground.
func raycast(origin: Vector3, dir: Vector3) -> Dictionary:
	if _records.is_empty() or aabb.grow(0.01).intersects_ray(origin, dir) == null:
		return {}
	var top: float = aabb.end.y
	var t0: float = 0.0
	var t1: float = INF
	if absf(dir.y) > RayPrismPicker.EPS:
		var ta: float = (top - origin.y) / dir.y
		var tb: float = (0.0 - origin.y) / dir.y
		t0 = maxf(0.0, minf(ta, tb))
		t1 = maxf(ta, tb)
		if t1 < 0.0:
			return {}
	else:
		if origin.y < 0.0 or origin.y > top:
			return {}
		# Horizontal ray: clip to the index bounds instead.
		var span: float = aabb.size.length() + origin.distance_to(aabb.get_center())
		t1 = span / maxf(dir.length(), RayPrismPicker.EPS)
	var a := Vector2(origin.x + dir.x * t0, origin.z + dir.z * t0)
	var b := Vector2(origin.x + dir.x * t1, origin.z + dir.z * t1)
	var best: float = INF
	var best_rec: BuildingRecord = null
	var tested := {}
	for key: Vector2i in GridWalk.cells(a, b, CELL_SIZE_M):
		if not _cells.has(key):
			continue
		for i: int in _cells[key]:
			if tested.has(i):
				continue
			tested[i] = true
			var t: float = RayPrismPicker.intersect(origin, dir, _records[i])
			if t < best:
				best = t
				best_rec = _records[i]
	if best_rec == null:
		return {}
	return {"record": best_rec, "t": best}


## Returns the record with map id [param id], or null.
func find(id: String) -> BuildingRecord:
	return _by_id.get(id)


## The indexed buildings (shared array; do not modify).
func records() -> Array[BuildingRecord]:
	return _records


## Number of indexed buildings.
func size() -> int:
	return _records.size()
