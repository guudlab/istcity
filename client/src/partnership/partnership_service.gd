class_name PartnershipService
extends RefCounted
## Talks to the Phase 8 partnership endpoints (architecture §21.8): a building's cap table,
## share listings (public or an invitation by name), buying, cancelling and declining them, the
## manager's buyout, the player's partnerships and the "Ortaklık" market. The server decides
## everything (bounds, limits, fees, the split); money actions keep their idempotency key while
## their answer never arrived, so a retry cannot charge twice.

## Turkish messages for the Phase 8 answers; everything else falls back to [SocialService].
const MESSAGES: Dictionary = {
	"has_partners": "Ortaklı bir bina bütün olarak satılamaz. Önce ortaklarının hissesini geri al.",
	"too_many_partners": "Bu binada en fazla %s ortak olabilir.",
	"partnership_limit": "En fazla %s binada ortak olabilirsin.",
	"not_enough_units": "Satabileceğin hisse: %s.",
	"manager_must_keep": "Yönetici en az 5 hisse tutar. Satabileceğin: %s.",
	"own_listing": "Kendi ilanını alamazsın.",
	"not_invited": "Bu davet sana değil.",
	"not_partner": "Bu binada hissen yok.",
	"bad_units": "Hisse sayısı 1 ile 9 arasında olmalı.",
	"too_many_listings": "Bu binada en fazla 3 açık hisse ilanı olabilir.",
	"bad_amount": "Hisse başı fiyat %s ile %s Akçe arasında olmalı.",
}

var api: ApiClient
## action -> idempotency key, kept while no answer arrived.
var _keys: Dictionary = {}


func _init(p_api: ApiClient) -> void:
	api = p_api


## Pure: maps an HTTP answer to {"result": code, ...fields} (adds "sellable" to [SocialService]'s).
static func parse_answer(res: HttpResult) -> Dictionary:
	var r: Dictionary = SocialService.parse_answer(res)
	var code: String = res.error_code()
	if str(r["result"]) == "error" and MESSAGES.has(code):
		r["result"] = code
	var d: Variant = res.json()
	if not res.ok() and d is Dictionary and (d as Dictionary).get("error") is Dictionary:
		var e: Dictionary = (d as Dictionary)["error"]
		for k: String in ["sellable", "limit", "min", "max", "price", "balance"]:
			if e.has(k):
				r[k] = int(e[k])
	return r


## Turkish message for a result.
static func message_for(r: Dictionary) -> String:
	var code: String = str(r.get("result", "error"))
	if not MESSAGES.has(code):
		return SocialService.message_for(r)
	var t: String = str(MESSAGES[code])
	match code:
		"too_many_partners", "partnership_limit":
			return t % str(int(r.get("limit", 0)))
		"not_enough_units", "manager_must_keep":
			return t % str(int(r.get("sellable", 0)))
		"bad_amount":
			return t % [PropertyInfo.group_thousands(int(r.get("min", 0))), PropertyInfo.group_thousands(int(r.get("max", 0)))]
	return t


func _get_json(path: String) -> Dictionary:
	if api == null:
		return {"result": "offline"}
	return parse_answer(await api.get_json(path))


func _post(path: String, body: Dictionary) -> Dictionary:
	if api == null:
		return {"result": "offline"}
	return parse_answer(await api.post_json(path, body))


## Money action with a kept idempotency key.
func _keyed(action: String, path: String, body: Dictionary) -> Dictionary:
	if api == null:
		return {"result": "offline"}
	var key: String = str(_keys.get(action, ""))
	if key.is_empty():
		key = ApiClient.new_idempotency_key()
		_keys[action] = key
	var b: Dictionary = body.duplicate()
	b["idempotency_key"] = key
	var r: Dictionary = parse_answer(await api.post_json(path, b))
	if str(r["result"]) != "offline":
		_keys.erase(action)
	return r


## GET /v1/properties/{id}/partners: cap table, unit value, price bounds, visible listings.
func partners(property_id: String) -> Dictionary:
	return await _get_json("/v1/properties/%s/partners" % property_id)


## POST /v1/me/properties/{id}/shares: a public listing, or an invitation when
## [param invitee_name] is set.
func sell(property_id: String, units: int, unit_price: int, invitee_name: String = "") -> Dictionary:
	var body: Dictionary = {"units": units, "unit_price": unit_price}
	if not invitee_name.strip_edges().is_empty():
		body["invitee_name"] = invitee_name.strip_edges()
	return SocialService._sounded(await _post("/v1/me/properties/%s/shares" % property_id, body), &"notify")


## POST /v1/share-listings/{id}/cancel (seller) or /decline (invitee).
func close(listing_id: String, action: String) -> Dictionary:
	return SocialService._sounded(await _post("/v1/share-listings/%s/%s" % [listing_id, action], {}), &"notify")


## POST /v1/share-listings/{id}/buy at the shown price (the server checks it again).
func buy(listing_id: String, price: int) -> Dictionary:
	return SocialService._sounded(await _keyed("buy:%s" % listing_id, "/v1/share-listings/%s/buy" % listing_id, {"expected_price": price}), &"buy")


## POST /v1/me/properties/{id}/buyout: the manager buys a partner's shares at book value.
func buyout(property_id: String, partner_id: String, price: int) -> Dictionary:
	return SocialService._sounded(await _keyed("buyout:%s:%s" % [property_id, partner_id], "/v1/me/properties/%s/buyout" % property_id,
		{"partner_id": partner_id, "expected_price": price}), &"coin")


## POST /v1/me/properties/{id}/collect: the whole building's store, split by shares.
func collect(property_id: String) -> Dictionary:
	return SocialService._sounded(await _keyed("collect:%s" % property_id, "/v1/me/properties/%s/collect" % property_id, {}), &"coin")


## GET /v1/me/partnerships: buildings with shares (not managed) and open invitations.
func mine() -> Dictionary:
	return await _get_json("/v1/me/partnerships")


## GET /v1/market?kind=shares.
func market(page: int = 0) -> Dictionary:
	return await _get_json("/v1/market?kind=shares&page=%d" % page)
