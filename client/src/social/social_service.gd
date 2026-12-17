class_name SocialService
extends RefCounted
## Talks to the Phase 6 social endpoints (architecture §18.9): profile and name, a building's
## public card, likes, offers, the market, chat, reports and the leaderboard. The server
## decides everything (escrow, fees, limits); money actions keep their idempotency key while
## their answer never arrived, so a retry cannot charge twice.

## Turkish messages per server answer.
const MESSAGES: Dictionary = {
	"ok": "Tamam!",
	"needs_name": "Önce Profil'den bir oyuncu adı seç.",
	"needs_link": "Ticaret için hesabına e-posta bağla (Profil → Hesap).",
	"own_building": "Bu bina zaten senin.",
	"offer_exists": "Bu binaya açık bir teklifin var.",
	"offer_closed": "Bu teklif artık açık değil.",
	"listing_closed": "Bu ilan artık yok.",
	"name_taken": "Bu ad alınmış, başka bir tane dene.",
	"name_cooldown": "Adını haftada bir değiştirebilirsin.",
	"bad_name": "Bu ad olmaz: 3–20 harf, rakam, boşluk, _ ya da . kullan.",
	"brand_name": "Gerçek marka adları kullanılamaz, başka bir ad dene.",
	"bad_amount": "Tutar %s ile %s Akçe arasında olmalı.",
	"chat_slow": "Biraz yavaş: birkaç saniye sonra tekrar yaz.",
	"too_many_offers": "En fazla %s açık teklifin olabilir.",
	"buyer_limit": "Alıcının bina sınırı dolmuş, teklif kabul edilemedi.",
	"limit_reached": "Bina sınırına ulaştın (%s).",
	"price_changed": "Fiyat değişti: yeni fiyat %s Akçe.",
	"insufficient_funds": "Yetersiz bakiye: %s Akçe gerekiyor, cüzdanında %s Akçe var.",
	"not_owner": "Bu bina artık senin değil.",
	"not_found": "Bulunamadı.",
	"rate_limited": "Çok hızlı denedin, bir dakika sonra tekrar dene.",
	"offline": "Sunucuya ulaşılamadı. Tekrar dene: aynı istek tekrar gönderilir, iki kez ödeme alınmaz.",
	"error": "Şu an yapılamadı. Biraz sonra tekrar dene.",
}

## Chat channels in display order: [id, label].
const CHANNELS: Array = [["genel", "Genel"], ["sultanahmet", "Sultanahmet"]]

var api: ApiClient
## action -> idempotency key, kept while no answer arrived.
var _keys: Dictionary = {}


func _init(p_api: ApiClient) -> void:
	api = p_api


## Pure: player level from XP (same formula as the server, §18.2).
static func level_of(xp: int) -> int:
	return int(floor(sqrt(maxf(0.0, float(xp)) / 50.0))) + 1


## Pure: XP needed for [param level].
static func xp_for_level(level: int) -> int:
	return 50 * (maxi(1, level) - 1) * (maxi(1, level) - 1)


## Pure: maps an HTTP answer to {"result": code, ...fields}.
static func parse_answer(res: HttpResult) -> Dictionary:
	if res.status == 0:
		return {"result": "offline"}
	var d: Variant = res.json()
	if res.ok() and d is Dictionary:
		var out: Dictionary = (d as Dictionary).duplicate(true)
		out["result"] = "ok"
		var w: Variant = (d as Dictionary).get("wallet")
		if w is Dictionary:
			out["balance"] = int((w as Dictionary).get("balance", 0))
		return out
	var code: String = res.error_code()
	var r: Dictionary = {"result": code if MESSAGES.has(code) else "error"}
	if d is Dictionary and (d as Dictionary).get("error") is Dictionary:
		var e: Dictionary = (d as Dictionary)["error"]
		for k: String in ["price", "balance", "limit", "min", "max"]:
			if e.has(k):
				r[k] = int(e[k])
	return r


## Turkish message for a result.
static func message_for(r: Dictionary) -> String:
	var code: String = str(r.get("result", "error"))
	var t: String = str(MESSAGES.get(code, MESSAGES["error"]))
	match code:
		"bad_amount":
			return t % [PropertyInfo.group_thousands(int(r.get("min", 0))), PropertyInfo.group_thousands(int(r.get("max", 0)))]
		"too_many_offers", "limit_reached":
			return t % str(int(r.get("limit", 0)))
		"price_changed":
			return t % PropertyInfo.group_thousands(int(r.get("price", 0)))
		"insufficient_funds":
			return t % [PropertyInfo.group_thousands(int(r.get("price", 0))), PropertyInfo.group_thousands(int(r.get("balance", 0)))]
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


## GET /v1/me/profile.
func profile() -> Dictionary:
	return await _get_json("/v1/me/profile")


## POST /v1/me/profile.
func set_name(name: String) -> Dictionary:
	return await _post("/v1/me/profile", {"display_name": name})


## GET /v1/properties/{id}/public.
func public_property(property_id: String) -> Dictionary:
	return await _get_json("/v1/properties/%s/public" % property_id)


## POST /v1/properties/{id}/like.
func like(property_id: String) -> Dictionary:
	return _sounded(await _post("/v1/properties/%s/like" % property_id, {}), &"like")


## POST /v1/properties/{id}/offers (escrow).
func make_offer(property_id: String, amount: int) -> Dictionary:
	return _sounded(await _keyed("offer:%s:%d" % [property_id, amount], "/v1/properties/%s/offers" % property_id, {"amount": amount}), &"notify")


## GET /v1/me/offers.
func my_offers() -> Dictionary:
	return await _get_json("/v1/me/offers")


## accept / reject / withdraw.
func offer_action(offer_id: String, action: String) -> Dictionary:
	if action == "accept":
		return _sounded(await _keyed("accept:%s" % offer_id, "/v1/offers/%s/accept" % offer_id, {}), &"coin")
	return _sounded(await _post("/v1/offers/%s/%s" % [offer_id, action], {}), &"notify")


## Lists (price > 0) or unlists (price 0) an owned building.
func set_listing(property_id: String, price: int) -> Dictionary:
	return _sounded(await _post("/v1/me/properties/%s/listing" % property_id, {"price": price if price > 0 else null}), &"notify")


## GET /v1/market.
func market(sort: String = "new", page: int = 0) -> Dictionary:
	return await _get_json("/v1/market?sort=%s&page=%d" % [sort, page])


## POST /v1/market/{id}/buy.
func buy_listing(listing_id: String, price: int) -> Dictionary:
	return _sounded(await _keyed("buy:%s" % listing_id, "/v1/market/%s/buy" % listing_id, {"expected_price": price}), &"buy")


## GET /v1/chat/{channel}?after=.
func chat(channel: String, after: int = 0) -> Dictionary:
	return await _get_json("/v1/chat/%s?after=%d" % [channel, after])


## POST /v1/chat/{channel}.
func post_chat(channel: String, text: String) -> Dictionary:
	return _sounded(await _post("/v1/chat/%s" % channel, {"body": text}), &"message")


## POST /v1/reports.
func report(kind: String, target: String, reason: String = "") -> Dictionary:
	return await _post("/v1/reports", {"kind": kind, "target": target, "reason": reason})


## GET /v1/leaderboard.
func leaderboard(kind: String = "worth") -> Dictionary:
	return await _get_json("/v1/leaderboard?kind=%s" % kind)


## Plays [param cue] for an answered write (an "error" cue on refusals) and passes [param r] on.
static func _sounded(r: Dictionary, cue: StringName) -> Dictionary:
	Sfx.play_result(r, cue)
	return r
