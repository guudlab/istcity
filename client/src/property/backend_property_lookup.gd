class_name BackendPropertyLookup
extends RefCounted
## Asks the game server about a building (TECHNICAL_ARCHITECTURE.md §14.8): the chunk
## overlay maps building ids to property ids and listings (cached per chunk, revalidated
## with its ETag), then /v1/properties/{id} gives the property's zone and mahalle.
## Read-only; it never writes anything and never guesses when the server is unreachable.

var api: ApiClient
## Chunk key "region:i_j" -> {"etag": String, "items": {building_id: {"property_id", "listing"}}}.
var _overlays: Dictionary = {}


func _init(p_api: ApiClient) -> void:
	api = p_api


## Looks up [param info]'s building. Returns {"state": "ok"|"offline"|"unknown", "data": Dictionary}.
func lookup(info: PropertyInfo) -> Dictionary:
	if not info.has_chunk or info.region.is_empty():
		return {"state": "unknown", "data": {}}
	var overlay: Variant = await _overlay(info.region, info.chunk)
	if overlay == null:
		return {"state": "offline", "data": {}}
	var item: Variant = (overlay as Dictionary).get(info.building_id)
	if not (item is Dictionary):
		return {"state": "unknown", "data": {}}
	var res: HttpResult = await api.get_json("/v1/properties/" + str((item as Dictionary)["property_id"]))
	if res.status == 404:
		return {"state": "unknown", "data": {}}
	var data: Variant = res.json()
	if not res.ok() or not (data is Dictionary):
		return {"state": "offline", "data": {}}
	return {"state": "ok", "data": data}


## Drops the cached overlay of [param info]'s chunk (after a purchase), so the next
## lookup fetches it fresh instead of revalidating.
func forget(info: PropertyInfo) -> void:
	_overlays.erase("%s:%d_%d" % [info.region, info.chunk.x, info.chunk.y])


## Building ids listed "for_sale" in a chunk's overlay, or null when the server cannot be reached.
func for_sale_ids(region: String, chunk: Vector2i) -> Variant:
	var overlay: Variant = await _overlay(region, chunk)
	if overlay == null:
		return null
	return for_sale_of(overlay as Dictionary)


## Marker sets of a chunk (Phase 4, §15.7): {"for_sale", "mine", "others"}, each a
## Dictionary of building ids; null when the server cannot be reached.
func marker_sets(region: String, chunk: Vector2i) -> Variant:
	var overlay: Variant = await _overlay(region, chunk)
	if overlay == null:
		return null
	return sets_of(overlay as Dictionary)


## Pure: splits overlay [param items] into for-sale, owned by me and owned by others.
static func sets_of(items: Dictionary) -> Dictionary:
	var out: Dictionary = {"for_sale": {}, "mine": {}, "others": {}}
	for id: Variant in items:
		var it: Variant = items[id]
		if not (it is Dictionary):
			continue
		match str((it as Dictionary).get("listing", "")):
			"for_sale":
				(out["for_sale"] as Dictionary)[str(id)] = true
			"owned":
				(out["mine" if bool((it as Dictionary).get("mine", false)) else "others"] as Dictionary)[str(id)] = true
	return out


## Pure: the "for_sale" building ids of overlay [param items] (building id -> item).
static func for_sale_of(items: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id: Variant in items:
		var it: Variant = items[id]
		if it is Dictionary and str((it as Dictionary).get("listing", "")) == "for_sale":
			out[str(id)] = true
	return out


## Building id -> item for a chunk, or null when the server cannot be reached.
func _overlay(region: String, chunk: Vector2i) -> Variant:
	var key: String = "%s:%d_%d" % [region, chunk.x, chunk.y]
	var cached: Variant = _overlays.get(key)
	var etag: String = str((cached as Dictionary)["etag"]) if cached is Dictionary else ""
	var res: HttpResult = await api.get_json("/v1/regions/%s/chunks/%d_%d" % [region, chunk.x, chunk.y], etag)
	if res.status == 304 and cached is Dictionary:
		return (cached as Dictionary)["items"]
	var data: Variant = res.json()
	if not res.ok() or not (data is Dictionary):
		return (cached as Dictionary)["items"] if cached is Dictionary and res.status == 0 else null
	var items: Dictionary = {}
	for it: Variant in (data as Dictionary).get("items", []):
		if it is Dictionary:
			items[str((it as Dictionary).get("building_id", ""))] = it
	_overlays[key] = {"etag": res.header("etag"), "items": items}
	return items
