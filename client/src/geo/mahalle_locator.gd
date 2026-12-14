class_name MahalleLocator
extends RefCounted
## Which mahalle (neighbourhood) a map point is in, for the location label in the
## top bar (architecture §14.8). Reads the region's `mahalleler.json` written by the
## pipeline: outlines in local metres, simplified to ~5 m. Pure apart from loading.

var district: String = ""
var _names: PackedStringArray = PackedStringArray()
var _rings: Array[PackedVector2Array] = []
var _ring_owner: PackedInt32Array = PackedInt32Array()
var _boxes: Array[Rect2] = []


## Loads res://data/map/<region>/mahalleler.json; empty locator when missing.
static func load_region(region_id: String) -> MahalleLocator:
	var path := "res://data/map/%s/mahalleler.json" % region_id
	if not FileAccess.file_exists(path):
		return MahalleLocator.new()
	return MahalleLocator.from_json_text(FileAccess.get_file_as_string(path))


## Parses the pipeline's mahalle index (format 1).
static func from_json_text(text: String) -> MahalleLocator:
	var loc := MahalleLocator.new()
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return loc
	var d: Dictionary = json.data
	loc.district = str(d.get("district", ""))
	for m: Variant in d.get("mahalleler", []):
		if not (m is Dictionary):
			continue
		var idx: int = loc._names.size()
		loc._names.append(str((m as Dictionary).get("name", "")))
		for flat: Variant in (m as Dictionary).get("outers", []):
			var ring := PackedVector2Array()
			var arr: Array = flat
			for k in range(0, arr.size() - 1, 2):
				ring.append(Vector2(float(arr[k]), float(arr[k + 1])))
			if ring.size() < 3:
				continue
			loc._rings.append(ring)
			loc._ring_owner.append(idx)
			loc._boxes.append(PolygonUtils.bounds(ring))
	return loc


## Number of mahalleler loaded.
func size() -> int:
	return _names.size()


## Name of the mahalle containing [param p] (x, z metres), or "".
func name_at(p: Vector2) -> String:
	for k in _rings.size():
		if _boxes[k].has_point(p) and Geometry2D.is_point_in_polygon(p, _rings[k]):
			return _names[_ring_owner[k]]
	return ""


## "Mahalle, District", or just the district (or [param fallback]) outside every mahalle.
func label_at(p: Vector2, fallback: String = "") -> String:
	var n := name_at(p)
	if n.is_empty():
		return district if not district.is_empty() else fallback
	return n if district.is_empty() else "%s, %s" % [n, district]
