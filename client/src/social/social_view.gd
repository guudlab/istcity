class_name SocialView
extends RefCounted
## Texts for the Phase 6 screens (architecture §18.10): offers, market rows, chat lines,
## leaderboard rows and the level badge. Pure, so every state is unit-tested.

const STATUS: Dictionary = {
	"open": "Açık", "accepted": "Kabul edildi", "rejected": "Reddedildi", "withdrawn": "Geri çekildi",
	"expired": "Süresi doldu", "superseded": "Bina el değiştirdi",
}


## Seconds since the epoch of an ISO time from the server, or 0.
static func unix_of(iso: Variant) -> int:
	if not (iso is String) or (iso as String).is_empty():
		return 0
	return int(Time.get_unix_time_from_datetime_string(str(iso).substr(0, 19)))


## "47 sa" / "12 dk" / "bitti" until [param iso] from [param now_unix].
static func time_left(iso: Variant, now_unix: int) -> String:
	var left: int = unix_of(iso) - now_unix
	if left <= 0:
		return "bitti"
	if left >= 3600:
		return "%d sa" % (left / 3600)
	return "%d dk" % maxi(1, left / 60)


## Level badge text: "Sv 5".
static func level_badge(level: int) -> String:
	return "Sv %d" % maxi(1, level)


## XP bar: {"fill": 0–1, "text": "320 / 450 XP"}.
static func xp_progress(xp: int) -> Dictionary:
	var lvl: int = SocialService.level_of(xp)
	var lo: int = SocialService.xp_for_level(lvl)
	var hi: int = SocialService.xp_for_level(lvl + 1)
	return {"level": lvl, "fill": clampf(float(xp - lo) / float(maxi(1, hi - lo)), 0.0, 1.0),
		"text": "%s / %s XP" % [PropertyInfo.group_thousands(xp), PropertyInfo.group_thousands(hi)]}


## Offer row: {"title", "line", "status", "actions": [...]}; actions for open offers only.
static func offer_row(o: Dictionary, incoming: bool, now_unix: int) -> Dictionary:
	var who: Dictionary = o.get("buyer" if incoming else "seller", {})
	var status: String = str(o.get("status", ""))
	var amount: String = PropertyInfo.group_thousands(int(o.get("amount", 0)))
	var line: String = "%s %s · %s Akçe" % ["Teklif veren:" if incoming else "Sahibi:", str(who.get("name", "?")), amount]
	var actions: Array = []
	if status == "open":
		line += " · %s kaldı" % time_left(o.get("expires_at"), now_unix)
		actions = ["accept", "reject"] if incoming else ["withdraw"]
	return {"title": str(o.get("title", "Bina")), "line": line, "status": str(STATUS.get(status, status)), "actions": actions}


## Market listing row: {"title", "line", "price", "mine"}.
static func listing_row(l: Dictionary) -> Dictionary:
	var parts: PackedStringArray = []
	var biz: Variant = l.get("business")
	if biz is Dictionary:
		var bn: String = str((biz as Dictionary).get("name", ""))
		var lv: String = "Sv %d" % int((biz as Dictionary).get("level", 1))
		parts.append(lv if bn == str(l.get("title", "")) else "%s %s" % [bn, lv])
	if l.get("mahalle") != null:
		parts.append(str(l["mahalle"]))
	parts.append("+%s/sa" % PropertyInfo.group_thousands(int(l.get("income_per_hour", 0))))
	var seller: Dictionary = l.get("seller", {})
	if not seller.is_empty():
		parts.append(str(seller.get("name", "")))
	return {"title": str(l.get("title", "Bina")), "line": " · ".join(parts),
		"price": PropertyInfo.group_thousands(int(l.get("price", 0))), "mine": bool(l.get("is_mine", false))}


## Chat line: "Kaan · Sv 3".
static func chat_author(m: Dictionary) -> String:
	var u: Dictionary = m.get("user", {})
	return "%s · %s" % [str(u.get("name", "?")), level_badge(int(u.get("level", 1)))]


## Leaderboard row value: "1.240.000" for worth, "Sv 12" for level.
static func board_value(r: Dictionary, kind: String) -> String:
	if kind == "level":
		return level_badge(int(r.get("level", 1)))
	return PropertyInfo.group_thousands(int(r.get("worth", 0)))
