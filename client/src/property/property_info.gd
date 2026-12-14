class_name PropertyInfo
extends RefCounted
## What the UI may show about one building. Phase 1 fills only map-derived facts;
## ownership and price stay empty and [member ownership_available] stays false
## until a real backend source exists (TECHNICAL_ARCHITECTURE.md §6.3, §9).

## Turkish display names for map categories (GDD.md §4).
const CATEGORY_LABELS: Dictionary = {
	"residential": "Konut",
	"commercial": "Ticari bina",
	"office": "Ofis binası",
	"retail": "Mağaza",
	"hotel": "Otel",
	"religious": "İbadet yeri",
	"historic": "Tarihi yapı",
	"public": "Kamu binası",
	"industrial": "Sanayi yapısı",
	"other": "Bina",
}

## Map id from OSM (e.g. "w123"); not a property id.
var building_id: String = ""
## Game-owned property id. Empty until the backend assigns one.
var property_id: String = ""
var category: String = "other"
var display_name: String = ""
var address: String = ""
var height_m: float = 0.0
## Levels from OSM, or -1 when unknown.
var levels: int = -1
var footprint_m2: float = 0.0
## World-space box of the building, for camera focus.
var bounds := AABB()
## False until a backend provides ownership data. Never invented on the client.
var ownership_available: bool = false
## Where these facts came from (shown in the panel footer).
var source_label: String = ""
## Landmark from landmarks.json: shown as "Simge yapı · satılık değil" (GDD §3).
## Descriptive map data; the server keeps the final say on purchasability (Phase 3).
var landmark: bool = false
## Descriptive facts (§13.8): use class, main-road frontage, nearest landmark, and
## whether GDD §3 allows this kind of building to be sold. Not a price, not an offer.
var use: String = "other"
var frontage_m: float = 0.0
var landmark_dist_m: float = -1.0
var eligible: bool = false

## Turkish labels for use classes.
const USE_LABELS: Dictionary = {
	"residential": "Konut", "retail": "Ticaret", "office": "Ofis", "landmark": "Simge yapı", "other": "Genel bina",
}


## Builds read-only facts from a map record. Ownership stays unavailable.
static func from_building(rec: BuildingRecord) -> PropertyInfo:
	var p := PropertyInfo.new()
	p.building_id = rec.id
	p.category = rec.category
	p.display_name = rec.display_name
	p.address = rec.address
	p.height_m = rec.height
	p.levels = rec.levels
	p.footprint_m2 = rec.footprint_area()
	var r: Rect2 = PolygonUtils.bounds(rec.outer)
	p.bounds = AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, rec.height, r.size.y))
	p.source_label = AppConfig.OSM_ATTRIBUTION
	p.landmark = rec.is_landmark() or rec.use == "landmark"
	p.use = rec.use
	p.frontage_m = rec.frontage_m
	p.landmark_dist_m = rec.landmark_dist_m
	p.eligible = rec.eligible
	return p


## Panel title: name, else address, else the category with the map id.
func title() -> String:
	if not display_name.is_empty():
		return display_name
	if not address.is_empty():
		return address
	return "%s %s" % [category_label(), building_id]


## "Tarihi yapı • 5 kat • 286 m²" (levels omitted when unknown).
func subtitle() -> String:
	var parts: PackedStringArray = [category_label()]
	if levels > 0:
		parts.append("%d kat" % levels)
	parts.append("%d m²" % roundi(footprint_m2))
	if not display_name.is_empty() and not address.is_empty():
		parts.append(address)
	return " • ".join(parts)


## "Kullanım: Konut · Cadde cephesi 14 m · Simge yapıya 180 m" (parts left out when unknown).
func facts_line() -> String:
	var parts: PackedStringArray = ["Kullanım: " + str(USE_LABELS.get(use, USE_LABELS["other"]))]
	if frontage_m > 0.0:
		parts.append("Cadde cephesi %d m" % roundi(frontage_m))
	if landmark_dist_m > 0.0:
		parts.append("Simge yapıya %d m" % roundi(landmark_dist_m))
	return " · ".join(parts)


## Descriptive sale line: landmark, a kind GDD §3 allows, or a kind that is never sold.
func sale_line() -> String:
	if landmark:
		return "Simge yapı · satılık değil"
	return "Satışa uygun tür (karar sunucuda)" if eligible else "Bu tür satışa kapalı"


## Turkish label for [member category].
func category_label() -> String:
	return CATEGORY_LABELS.get(category, CATEGORY_LABELS["other"])
