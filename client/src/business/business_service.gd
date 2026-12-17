class_name BusinessService
extends RefCounted
## Talks to the Phase 5 business endpoints (architecture §17.6): catalog, property detail,
## opening, upgrades and levels, collecting one building and events. The server decides
## everything; each player action keeps its idempotency key while its answer never
## arrived, so a retry cannot charge or pay twice.

## Turkish messages per server answer.
const MESSAGES: Dictionary = {
	"ok": "Tamam!",
	"price_changed": "Fiyat değişti: yeni fiyat %s Akçe. Tekrar dokunarak onayla.",
	"insufficient_funds": "Yetersiz bakiye: %s Akçe gerekiyor, cüzdanında %s Akçe var.",
	"not_owner": "Bu bina artık senin değil.",
	"business_exists": "Bu binada zaten bir işletme var.",
	"type_not_allowed": "Bu binaya bu işletme açılamaz.",
	"no_business": "Önce bir işletme aç.",
	"unknown_upgrade": "Bu geliştirme artık yok.",
	"already_bought": "Bunu zaten aldın.",
	"max_level": "İşletme en yüksek seviyede.",
	"bad_name": "Bu isim olmaz: 2–24 harf, rakam ya da boşluk kullan.",
	"brand_name": "Gerçek marka adları kullanılamaz, kendi adını bul.",
	"event_not_ready": "Etkinlik henüz başlamadı.",
	"event_expired": "Etkinliğin süresi doldu. Bir sonrakini kaçırma!",
	"event_done": "Bu etkinliğin ödülünü zaten aldın.",
	"too_fast": "Siparişler daha hazır değil, biraz bekle.",
	"event_limit": "Bugünlük etkinlik hakkın doldu (%s). Yarın yine gel!",
	"rate_limited": "Çok hızlı denedin, bir dakika sonra tekrar dene.",
	"offline": "Sunucuya ulaşılamadı. Tekrar dene: aynı istek tekrar gönderilir, iki kez ödeme alınmaz.",
	"error": "Şu an yapılamadı. Biraz sonra tekrar dene.",
}

var api: ApiClient
## Clock for [BusinessDetail]; tests replace it.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Last catalog (null until loaded).
var catalog: BusinessCatalog
var _catalog_etag: String = ""
## action key ("open:<pid>", "upgrade:<pid>:<id>", "collect:<pid>", "complete:<event>") -> idempotency key.
var _keys: Dictionary = {}


func _init(p_api: ApiClient) -> void:
	api = p_api


## Loads (or revalidates) the catalog. Returns it, or the cached one / null offline.
func load_catalog() -> BusinessCatalog:
	if api == null:
		return catalog
	var res: HttpResult = await api.get_json("/v1/catalog/businesses", _catalog_etag if catalog != null else "")
	if res.status == 304:
		return catalog
	if res.ok():
		var c := BusinessCatalog.from_json(res.json())
		if c != null:
			catalog = c
			_catalog_etag = res.header("etag")
	return catalog


## The detail of an owned building, or null (offline / not found).
func detail(property_id: String) -> BusinessDetail:
	if api == null or property_id.is_empty():
		return null
	var res: HttpResult = await api.get_json("/v1/me/properties/%s" % property_id)
	return BusinessDetail.from_json(res.json(), clock.call()) if res.ok() else null


## Opens a business. Returns a result dictionary (see [method parse_answer]).
func open_business(property_id: String, type_id: String, name: String, expected_cost: int) -> Dictionary:
	return await _write("open:%s" % property_id, "/v1/me/properties/%s/business" % property_id,
		{"type": type_id, "name": name, "expected_cost": expected_cost})


## Buys an upgrade, or the next level with [param upgrade_id] "level".
func buy_upgrade(property_id: String, upgrade_id: String, expected_cost: int) -> Dictionary:
	return await _write("upgrade:%s:%s" % [property_id, upgrade_id], "/v1/me/properties/%s/upgrade" % property_id,
		{"upgrade": upgrade_id, "expected_cost": expected_cost})


## Collects one building ("Topla" on the business screen or a map bubble).
func collect_one(property_id: String) -> Dictionary:
	return await _write("collect:%s" % property_id, "/v1/me/properties/%s/collect" % property_id, {})


## Starts an offered event ("Başla"). Returns {"result", "tasks", "window_s", "min_s"}.
func start_event(event_id: String) -> Dictionary:
	if api == null:
		return {"result": "error"}
	var res: HttpResult = await api.post_json("/v1/me/events/%s/start" % event_id, {"idempotency_key": ApiClient.new_idempotency_key()})
	if res.status == 0:
		return {"result": "offline"}
	var out := parse_answer(res)
	Sfx.play_result(out, &"event_start")
	var d: Variant = res.json()
	if res.ok() and d is Dictionary:
		for k: String in ["tasks", "window_s", "min_s"]:
			out[k] = int((d as Dictionary).get(k, 0))
	return out


## Completes a started event ("Bitir"); the answer carries the reward.
func complete_event(event_id: String) -> Dictionary:
	return await _write("complete:%s" % event_id, "/v1/me/events/%s/complete" % event_id, {})


func _write(action: String, path: String, body: Dictionary) -> Dictionary:
	if api == null:
		return {"result": "error"}
	var key: String = str(_keys.get(action, ""))
	if key.is_empty():
		key = ApiClient.new_idempotency_key()
		_keys[action] = key
	var b: Dictionary = body.duplicate()
	b["idempotency_key"] = key
	var res: HttpResult = await api.post_json(path, b)
	if res.status == 0:
		return {"result": "offline"}
	_keys.erase(action)
	var r: Dictionary = parse_answer(res)
	Sfx.play_result(r, cue_for(action))
	return r


## Sound cue for a business write ("open:…" → business_open, "collect:…" → coin, …).
static func cue_for(action: String) -> StringName:
	match action.get_slice(":", 0):
		"open":
			return &"business_open"
		"upgrade":
			return &"upgrade"
		"collect":
			return &"coin"
		"complete":
			return &"event_win"
	return &"notify"


## Pure: maps an HTTP answer to {"result": code, ...answer fields or error details}.
static func parse_answer(res: HttpResult) -> Dictionary:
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
		for k: String in ["price", "balance", "limit", "min_s"]:
			if e.has(k):
				r[k] = int(e[k])
	return r


## Turkish message for a result dictionary.
static func message_for(r: Dictionary) -> String:
	var code: String = str(r.get("result", "error"))
	var t: String = str(MESSAGES.get(code, MESSAGES["error"]))
	match code:
		"price_changed":
			return t % PropertyInfo.group_thousands(int(r.get("price", 0)))
		"insufficient_funds":
			return t % [PropertyInfo.group_thousands(int(r.get("price", 0))), PropertyInfo.group_thousands(int(r.get("balance", 0)))]
		"event_limit":
			return t % str(int(r.get("limit", 8)))
	return t
