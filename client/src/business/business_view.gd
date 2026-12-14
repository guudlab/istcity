class_name BusinessView
extends RefCounted
## Texts and row states of the business screen (architecture §17.7, final-mockup phone 2),
## computed from a [BusinessDetail], the [BusinessCatalog] and the wallet balance. Pure, so
## every screen state is unit-tested without a scene tree.


## "Kafe • Seviye 3 • Küçük Ayasofya Cd." (or "Boş bina • Divanyolu" without a business).
static func subtitle(d: BusinessDetail, cat: BusinessCatalog) -> String:
	var parts: PackedStringArray = []
	if d.has_business():
		parts.append(cat.type_name(str(d.business.get("type", ""))) if cat != null else str(d.business.get("type", "")))
		parts.append("Seviye %d" % d.level())
	else:
		parts.append("Boş bina")
	if not d.place.is_empty():
		parts.append(d.place)
	return " • ".join(parts)


## Screen title: the business name, or "İşletme kur".
static func title(d: BusinessDetail) -> String:
	return str(d.business.get("name", "")) if d.has_business() else "İşletme kur"


## Rate chip: "+3.100/sa".
static func rate_chip(d: BusinessDetail) -> String:
	return "+%s/sa" % PropertyInfo.group_thousands(d.income_per_hour)


## Store card caption: "Sen yokken kazandın • 6 sa 12 dk" (or "Kira" without a business).
static func store_caption(d: BusinessDetail, now: float) -> String:
	var who: String = "Sen yokken kazandın" if d.has_business() else "Kira birikti"
	return "%s • %s" % [who, BusinessDetail.duration_text(d.away_s(now))]


## Store card footer: "Kasa dolmasına 1 sa 48 dk (üst sınır 8 sa)" or "Kasa doldu! (üst sınır 8 sa)".
static func store_footer(d: BusinessDetail, now: float) -> String:
	var left: int = d.until_full_s(now)
	if left <= 0:
		return "Kasa doldu! Topla ki gelir boşa gitmesin (üst sınır %d sa)" % d.cap_hours
	return "Kasa dolmasına %s (üst sınır %d sa)" % [BusinessDetail.duration_text(left), d.cap_hours]


## Event card state: {"visible", "title", "text", "button", "enabled"}.
static func event_card(d: BusinessDetail, cat: BusinessCatalog) -> Dictionary:
	if not d.has_business() or cat == null:
		return {"visible": false}
	var ev: Dictionary = cat.event_of(str(d.business.get("type", "")))
	var title_text: String = str(ev.get("title", "Etkinlik"))
	var task: String = str(ev.get("task", "sipariş"))
	var reward: int = event_reward(d, cat)
	if d.events_today >= d.events_daily_limit:
		return {"visible": true, "title": "Bugünlük etkinlikler bitti", "text": "Günde %d etkinlik ödül verir. Yarın yeni kafileler gelecek." % d.events_daily_limit, "button": "", "enabled": false}
	match d.event_status():
		"offered":
			var tasks: int = int(d.event.get("tasks", 3))
			return {"visible": true, "title": title_text,
				"text": "%d dk içinde %d %s hazırla • ödül +%s Akçe" % [maxi(1, cat.event_window_s / 60), tasks, task, PropertyInfo.group_thousands(reward)],
				"button": "Başla", "enabled": true}
		"started":
			return {"visible": true, "title": title_text, "text": "Etkinlik sürüyor, siparişleri hazırla!", "button": "Devam et", "enabled": true}
	return {"visible": true, "title": "Sıradaki etkinlik yakında", "text": "Kafileler 1–3 saatte bir gelir. Bugün %d/%d" % [d.events_today, d.events_daily_limit], "button": "", "enabled": false}


## Reward shown on the event card: income × reward hours × (1 + event upgrades). The server pays its own number.
static func event_reward(d: BusinessDetail, cat: BusinessCatalog) -> int:
	var bonus: float = 0.0
	for u: Dictionary in cat.upgrades_of(str(d.business.get("type", ""))):
		if str(u.get("effect", "")) == "event_reward_pct" and d.has_upgrade(str(u.get("id", ""))):
			bonus += float(u.get("value", 0))
	return maxi(1, roundi(float(d.income_per_hour) * cat.event_reward_hours * (1.0 + bonus)))


## Upgrade rows: the level row first, then each upgrade of the type.
## Each: {"id", "name", "icon", "line", "cost", "state": "buy" | "poor" | "bought" | "max"}.
static func upgrade_rows(d: BusinessDetail, cat: BusinessCatalog, balance: int) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if not d.has_business() or cat == null:
		return rows
	var lvl: int = d.level()
	if lvl >= cat.max_level:
		rows.append({"id": "level", "name": "Seviye %d (en yüksek)" % lvl, "icon": "arrow_up_01", "line": "İşletme tam seviyede", "cost": 0, "state": "max"})
	else:
		rows.append({"id": "level", "name": "Seviye atla: %d → %d" % [lvl, lvl + 1], "icon": "arrow_up_01", "line": cat.level_line(lvl),
			"cost": d.cost_level, "state": _state(d.cost_level, balance)})
	for u: Dictionary in cat.upgrades_of(str(d.business.get("type", ""))):
		var id: String = str(u.get("id", ""))
		var bought: bool = d.has_upgrade(id)
		var cost: int = int(d.cost_upgrades.get(id, -1))
		rows.append({"id": id, "name": str(u.get("name", id)), "icon": str(u.get("icon", "sparkles")), "line": BusinessCatalog.effect_line(u),
			"cost": cost, "state": "bought" if bought else _state(cost, balance)})
	return rows


## Type cards for "Bu binada ne açacaksın?": {"id", "name", "icon", "line"}.
static func type_cards(d: BusinessDetail, cat: BusinessCatalog) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if cat == null:
		return out
	for id: String in d.allowed_types:
		var ev: Dictionary = cat.event_of(id)
		out.append({"id": id, "name": cat.type_name(id), "icon": cat.type_icon(id),
			"line": "Gelir ×%s • %s" % [BusinessCatalog._num(cat.income_factor(id)), str(ev.get("title", ""))]})
	return out


static func _state(cost: int, balance: int) -> String:
	if cost < 0:
		return "max"
	return "buy" if balance < 0 or cost <= balance else "poor"
