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

## Map region and chunk holding the building (key of the server's chunk overlay, §14.7).
var region: String = ""
var chunk := Vector2i.ZERO
var has_chunk: bool = false
## Server data (Phase 3, §14.8): "none" (no server configured), "loading", "ok",
## "offline" (server unreachable) or "unknown" (the server does not know this building).
var server_state: String = "none"
## Server listing: "for_sale", "not_for_sale", "landmark", "zone_closed" or "owned" ("" until known).
var listing: String = ""
## Phase 4 (§15.6): list price and hourly income in Akçe (-1 = none), and the owner.
var price: int = -1
var income_per_hour: int = -1
## True when the server says someone owns it; [member owned_by_me] when that is this player.
var owned: bool = false
var owned_by_me: bool = false
var zone_name: String = ""
var mahalle_name: String = ""

## Panel lines per server listing (GDD §3).
const LISTING_LINES: Dictionary = {
	"for_sale": "Satılık",
	"not_for_sale": "Satışa kapalı",
	"landmark": "Simge yapı · satılık değil",
	"zone_closed": "Bu bölge yakında satışa açılacak",
}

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
## Empty while the server answer is on its way: the panel shows a skeleton line then.
func sale_line() -> String:
	match server_state:
		"ok":
			if owned:
				return "Sahibi: Sen" if owned_by_me else "Sahibi: bir oyuncu · satılık değil"
			return str(LISTING_LINES.get(listing, "Satış durumu bilinmiyor"))
		"loading":
			return ""
		"offline":
			return "Sunucuya ulaşılamadı · satış durumu bilinmiyor"
		"unknown":
			return "Sunucu bu binayı henüz tanımıyor"
	if landmark:
		return "Simge yapı · satılık değil"
	return "Satışa uygun tür (karar sunucuda)" if eligible else "Bu tür satışa kapalı"


## Applies the server's PropertyInfo JSON (§14.7, §15.6). Facts stay map-derived; the
## server adds the property id, listing, zone, mahalle, price, income and owner.
func apply_server(d: Dictionary) -> void:
	property_id = str(d.get("property_id", ""))
	listing = str(d.get("listing", "")) if d.get("listing") != null else ""
	price = int(d["price"]) if d.get("price") != null else -1
	income_per_hour = int(d["income_per_hour"]) if d.get("income_per_hour") != null else -1
	var o: Variant = d.get("owner")
	owned = o is Dictionary or listing == "owned"
	owned_by_me = o is Dictionary and bool((o as Dictionary).get("is_me", false))
	var z: Variant = d.get("zone")
	zone_name = str((z as Dictionary).get("name", "")) if z is Dictionary else ""
	var m: Variant = d.get("mahalle")
	mahalle_name = str((m as Dictionary).get("name", "")) if m is Dictionary else ""
	if listing == "landmark":
		landmark = true
	server_state = "ok"


## True when the server offers this building for sale at a known price.
func can_buy() -> bool:
	return server_state == "ok" and listing == "for_sale" and not owned and price > 0


## Marks the building as bought by this player (after the server said so).
func mark_bought(income: int) -> void:
	owned = true
	owned_by_me = true
	listing = "owned"
	price = -1
	income_per_hour = income


## "Fiyat 21.600 Akçe · saatte 102 Akçe" for sale, "Saatte 102 Akçe kazandırıyor" when
## it is mine, "" otherwise.
func price_line() -> String:
	if server_state != "ok":
		return ""
	if owned_by_me and income_per_hour > 0:
		return "Saatte %s Akçe kazandırıyor" % group_thousands(income_per_hour)
	if can_buy():
		var line: String = "Fiyat %s Akçe" % group_thousands(price)
		if income_per_hour > 0:
			line += " · saatte %s Akçe" % group_thousands(income_per_hour)
		return line
	return ""


## "21.600" style grouping (Turkish thousands separator).
static func group_thousands(n: int) -> String:
	var s: String = str(absi(n))
	var out: String = ""
	while s.length() > 3:
		out = "." + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## "Sultanahmet bölgesi · Alemdar Mahallesi" from the server, or "".
func place_line() -> String:
	var parts: PackedStringArray = []
	if not zone_name.is_empty():
		parts.append("%s bölgesi" % zone_name)
	if not mahalle_name.is_empty():
		parts.append(mahalle_name)
	return " · ".join(parts)


## Turkish label for [member category].
func category_label() -> String:
	return CATEGORY_LABELS.get(category, CATEGORY_LABELS["other"])


## Within this distance of a landmark the building counts as touristic (matches the
## price model's landmark_zero_m in server/economy/config.json; display only).
const TOURIST_RADIUS_M: float = 300.0


## Short status for the sheet's chip: "Satılık", "Senin", "Sahipli", "Simge yapı",
## "Satılık değil", "Yükleniyor…", or "" when the server is not connected.
func status_chip() -> String:
	match server_state:
		"ok":
			if owned:
				return "Senin" if owned_by_me else "Sahipli"
			if listing == "for_sale":
				return "Satılık"
			return "Simge yapı" if listing == "landmark" else "Satılık değil"
		"loading":
			return ""
	return "Simge yapı" if landmark else ""


## "Ticari bina • 5 kat • 286 m² • Divanyolu": kind, floors, area, then the place
## (address, else mahalle).
func meta_line() -> String:
	var parts: PackedStringArray = [category_label()]
	if levels > 0:
		parts.append("%d kat" % levels)
	parts.append("%d m²" % roundi(footprint_m2))
	var place: String = address if not address.is_empty() and address != title() else mahalle_name
	if not place.is_empty():
		parts.append(place)
	return " • ".join(parts)


## Price card value: "1.850.000" when for sale, "—" otherwise.
func price_value() -> String:
	return group_thousands(price) if can_buy() else "—"


## Income card value: "+2.400/sa" when the server knows it, "—" otherwise.
func income_value() -> String:
	return "+%s/sa" % group_thousands(income_per_hour) if server_state == "ok" and income_per_hour > 0 else "—"


## Tourist card value: "Evet · 120 m" near a landmark (the price includes that
## bonus), "Hayır" farther away, "—" when unknown.
func tourist_value() -> String:
	if landmark_dist_m < 0.0:
		return "—"
	if landmark_dist_m <= TOURIST_RADIUS_M:
		return "Evet · %d m" % roundi(landmark_dist_m)
	return "Hayır"
