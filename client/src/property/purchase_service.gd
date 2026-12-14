class_name PurchaseService
extends RefCounted
## Buys a building through POST /v1/properties/{id}/purchase (architecture §15.5, §15.6).
## The server decides everything; this only sends the price the player saw and an
## idempotency key, and keeps that key when the request never reached the server so a
## retry cannot buy (or charge) twice.

## Turkish messages per server answer.
const MESSAGES: Dictionary = {
	"ok": "Satın alındı! Bina artık senin.",
	"price_changed": "Fiyat değişti: yeni fiyat %s Akçe. Tekrar dokunarak onayla.",
	"insufficient_funds": "Yetersiz bakiye: %s Akçe gerekiyor, cüzdanında %s Akçe var.",
	"already_owned": "Bu binayı az önce başka bir oyuncu aldı.",
	"not_for_sale": "Bu bina artık satışta değil.",
	"limit_reached": "En fazla %s mülk alabilirsin.",
	"rate_limited": "Çok hızlı denedin, bir dakika sonra tekrar dene.",
	"offline": "Sunucuya ulaşılamadı. Tekrar dene: aynı istek tekrar gönderilir, iki kez ödeme alınmaz.",
	"error": "Satın alma şu an yapılamadı. Biraz sonra tekrar dene.",
}

var api: ApiClient
## property_id -> idempotency key of a purchase whose answer never arrived.
var _keys: Dictionary = {}


func _init(p_api: ApiClient) -> void:
	api = p_api


## Buys [param property_id] at [param expected_price]. Returns
## {"result": code, "price": int, "balance": int, "income_per_hour": int, "limit": int}.
func purchase(property_id: String, expected_price: int) -> Dictionary:
	if api == null or property_id.is_empty() or expected_price <= 0:
		return {"result": "error"}
	var key: String = str(_keys.get(property_id, ""))
	if key.is_empty():
		key = ApiClient.new_idempotency_key()
		_keys[property_id] = key
	var res: HttpResult = await api.post_json("/v1/properties/%s/purchase" % property_id, {"expected_price": expected_price, "idempotency_key": key})
	if res.status == 0:
		return {"result": "offline"}
	_keys.erase(property_id)
	var r: Dictionary = parse_answer(res)
	Sfx.play_result(r, &"buy")
	return r


## Pure: maps an HTTP answer to the result dictionary.
static func parse_answer(res: HttpResult) -> Dictionary:
	var d: Variant = res.json()
	if res.ok() and d is Dictionary:
		var prop: Dictionary = (d as Dictionary).get("property", {}) if (d as Dictionary).get("property") is Dictionary else {}
		var w: Dictionary = (d as Dictionary).get("wallet", {}) if (d as Dictionary).get("wallet") is Dictionary else {}
		return {"result": "ok", "price": int(prop.get("price", 0)), "income_per_hour": int(prop.get("income_per_hour", 0)), "balance": int(w.get("balance", 0))}
	var code: String = res.error_code()
	var out: Dictionary = {"result": code if MESSAGES.has(code) else "error"}
	if d is Dictionary and (d as Dictionary).get("error") is Dictionary:
		var e: Dictionary = (d as Dictionary)["error"]
		for k: String in ["price", "balance", "limit"]:
			if e.has(k):
				out[k] = int(e[k])
	return out


## Turkish message for a result dictionary.
static func message_for(r: Dictionary) -> String:
	var code: String = str(r.get("result", "error"))
	var t: String = str(MESSAGES.get(code, MESSAGES["error"]))
	match code:
		"price_changed":
			return t % PropertyInfo.group_thousands(int(r.get("price", 0)))
		"insufficient_funds":
			return t % [PropertyInfo.group_thousands(int(r.get("price", 0))), PropertyInfo.group_thousands(int(r.get("balance", 0)))]
		"limit_reached":
			return t % str(int(r.get("limit", 20)))
	return t
