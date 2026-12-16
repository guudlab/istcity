class_name EngagementService
extends RefCounted
## Talks to the Phase 7 endpoints (architecture §20.7): the daily streak, tasks and bonus,
## achievements and the in-game inbox. The server counts progress and books every reward;
## the client only shows answers and asks to claim. Daily claims are keyed by the Istanbul day
## on the server, so a repeated tap replays the first answer and never pays twice.

## Emitted after any successful claim, so the top bar can refresh its dot.
signal claimed

## Turkish messages per server answer.
const MESSAGES: Dictionary = {
	"ok": "Tamam!",
	"not_ready": "Henüz tamamlanmadı.",
	"not_found": "Bulunamadı.",
	"economy_unavailable": "Günlük ödüller sunucuda henüz açılmadı.",
	"rate_limited": "Çok hızlı denedin, bir dakika sonra tekrar dene.",
	"offline": "Sunucuya ulaşılamadı. Tekrar dene: aynı ödül iki kez verilmez.",
	"error": "Şu an yapılamadı. Biraz sonra tekrar dene.",
}

var api: ApiClient


func _init(p_api: ApiClient) -> void:
	api = p_api


## Pure: maps an HTTP answer to {"result": code, ...fields} (progress/target on not_ready).
static func parse_answer(res: HttpResult) -> Dictionary:
	var r: Dictionary = SocialService.parse_answer(res)
	if str(r["result"]) == "error" and MESSAGES.has(res.error_code()):
		r["result"] = res.error_code()
	var d: Variant = res.json()
	if not res.ok() and d is Dictionary and (d as Dictionary).get("error") is Dictionary:
		var e: Dictionary = (d as Dictionary)["error"]
		for k: String in ["progress", "target"]:
			if e.has(k):
				r[k] = int(e[k])
	return r


## Turkish message for a result.
static func message_for(r: Dictionary) -> String:
	var code: String = str(r.get("result", "error"))
	if code == "not_ready" and r.has("target"):
		return "Henüz tamamlanmadı (%d / %d)." % [int(r.get("progress", 0)), int(r["target"])]
	return str(MESSAGES.get(code, MESSAGES["error"]))


func _get_json(path: String) -> Dictionary:
	if api == null:
		return {"result": "offline"}
	return parse_answer(await api.get_json(path))


func _claim(path: String) -> Dictionary:
	if api == null:
		return {"result": "offline"}
	var r: Dictionary = parse_answer(await api.post_json(path, {}))
	Sfx.play_result(r, &"coin")
	if str(r["result"]) == "ok":
		claimed.emit()
	return r


## GET /v1/me/daily: streak, today's tasks with progress, bonus.
func daily() -> Dictionary:
	return await _get_json("/v1/me/daily")


## POST /v1/me/daily/streak.
func claim_streak() -> Dictionary:
	return await _claim("/v1/me/daily/streak")


## POST /v1/me/daily/tasks/{slot}/claim.
func claim_task(slot: int) -> Dictionary:
	return await _claim("/v1/me/daily/tasks/%d/claim" % slot)


## POST /v1/me/daily/bonus.
func claim_bonus() -> Dictionary:
	return await _claim("/v1/me/daily/bonus")


## GET /v1/me/achievements.
func achievements() -> Dictionary:
	return await _get_json("/v1/me/achievements")


## POST /v1/me/achievements/{id}/{tier}/claim (tier 1 = bronze).
func claim_achievement(id: String, tier: int) -> Dictionary:
	return await _claim("/v1/me/achievements/%s/%d/claim" % [id, tier])


## GET /v1/me/notifications (newest 30, older than [param before] when > 0).
func notifications(before: int = 0) -> Dictionary:
	return await _get_json("/v1/me/notifications" + ("?before=%d" % before if before > 0 else ""))


## POST /v1/me/notifications/read.
func mark_read(up_to: int) -> Dictionary:
	if api == null or up_to <= 0:
		return {"result": "offline"}
	return parse_answer(await api.post_json("/v1/me/notifications/read", {"up_to": up_to}))
