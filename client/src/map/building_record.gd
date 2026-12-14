class_name BuildingRecord
extends RefCounted
## One building from a map chunk: geometry and descriptive tags only, never game state.
## Fields mirror the chunk schema in TECHNICAL_ARCHITECTURE.md §4.3.

## Map id from OSM, e.g. "w123" or "r456_1". Not a property id.
var id: String = ""
## Normalised category (GDD.md §4).
var category: String = "other"
## Height in metres, resolved by the pipeline.
var height: float = 9.0
## building:levels if known, else -1.
var levels: int = -1
## Outer ring (x, z) metres, positive shoelace area.
var outer: PackedVector2Array = PackedVector2Array()
## Inner rings (holes), negative shoelace area.
var holes: Array[PackedVector2Array] = []
var display_name: String = ""
## Architectural form for special shapes (§13.5): "", "mosque", "church", "synagogue",
## "ruins" or "canopy". Descriptive map data.
var form: String = ""
## Landmark description from the pipeline's landmarks.json ([LandmarkSpec] format);
## empty for ordinary buildings. Landmarks are not for sale (GDD §3); descriptive only.
var landmark: String = ""
var address: String = ""
## Descriptive property facts from the pipeline (§13.8). Map facts, not game state:
## the server decides what is for sale and its price.
## Use class: "residential", "retail", "office", "landmark" or "other".
var use: String = "other"
## Longest footprint edge along a main road, metres (0: none).
var frontage_m: float = 0.0
## Metres to the nearest landmark (0 for a landmark, -1: none in the region).
var landmark_dist_m: float = -1.0
## True when GDD §3 lets this kind of building be sold.
var eligible: bool = false


## Builds a record from a parsed chunk JSON dictionary. Returns null if invalid.
static func from_dict(d: Dictionary) -> BuildingRecord:
	if not d.has("id") or not d.has("outer"):
		return null
	var r := BuildingRecord.new()
	r.id = str(d["id"])
	r.category = str(d.get("cat", "other"))
	r.height = float(d.get("h", 9.0))
	var lv: Variant = d.get("lv")
	r.levels = int(lv) if lv != null else -1
	r.outer = _ring(d["outer"])
	if r.outer.size() < 3:
		return null
	for h: Variant in d.get("holes", []):
		var ring: PackedVector2Array = _ring(h)
		if ring.size() >= 3:
			r.holes.append(ring)
	r.display_name = str(d.get("name", ""))
	r.address = str(d.get("addr", ""))
	r.form = str(d.get("form", ""))
	r.landmark = str(d.get("lm", ""))
	r.use = str(d.get("use", "other"))
	r.frontage_m = float(d.get("fr", 0.0))
	var ld: Variant = d.get("ld")
	r.landmark_dist_m = float(ld) if ld != null else -1.0
	r.eligible = bool(d.get("el", false))
	return r


## Footprint area in square metres (outer minus holes).
func footprint_area() -> float:
	var a: float = absf(PolygonUtils.signed_area(outer))
	for h in holes:
		a -= absf(PolygonUtils.signed_area(h))
	return a


static func _ring(v: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if v is Array:
		for p: Variant in v:
			if p is Array and (p as Array).size() >= 2:
				out.append(Vector2(float(p[0]), float(p[1])))
	return out


## True for buildings listed in landmarks.json.
func is_landmark() -> bool:
	return not landmark.is_empty()
