class_name RoadRecord
extends RefCounted
## A road polyline piece within one chunk (descriptive data only).

var id: String = ""
## OSM highway class, e.g. "primary".
var road_class: String = ""
## Rendered width in metres.
var width: float = 4.0
var points: PackedVector2Array = PackedVector2Array()


## Builds a record from a parsed chunk JSON dictionary. Returns null if invalid.
static func from_dict(d: Dictionary) -> RoadRecord:
	var r := RoadRecord.new()
	r.id = str(d.get("id", ""))
	r.road_class = str(d.get("cls", ""))
	r.width = float(d.get("w", 4.0))
	for p: Variant in d.get("pts", []):
		if p is Array and (p as Array).size() >= 2:
			r.points.append(Vector2(float(p[0]), float(p[1])))
	return r if r.points.size() >= 2 else null
