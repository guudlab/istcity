class_name EngagementView
extends RefCounted
## Texts and states for the Phase 7 screens (architecture §20.8): the 7-day streak row, task
## titles, achievement lines and tiers, inbox lines. Pure, so every state is unit-tested.

## Task kind -> [title with %d for the target (or none), Hugeicons file].
const TASKS: Dictionary = {
	"collect": ["%d kez gelir topla", "money_safe"],
	"event": ["%d etkinlik bitir", "sparkles"],
	"upgrade": ["İşletmeni geliştir", "arrow_up_01"],
	"open": ["Yeni bir işletme aç", "store_01"],
	"buy": ["Bir bina satın al", "building_03"],
	"like": ["%d binayı beğen", "user_group"],
	"chat": ["Sohbete bir mesaj yaz", "message_01"],
	"offer": ["Bir binaya teklif ver", "money_safe"],
}

## Achievement id -> [unit, Hugeicons file].
const ACHIEVEMENTS: Dictionary = {
	"owner": ["bina", "building_03"],
	"merchant": ["işletme", "store_01"],
	"master": ["seviye", "arrow_up_01"],
	"events": ["etkinlik", "sparkles"],
	"loved": ["beğeni", "user_group"],
	"explorer": ["beğeni", "maps"],
	"trader": ["ticaret", "arrow_data_transfer_horizontal"],
	"loyal": ["gün seri", "fire"],
	"rich": ["Akçe", "money_safe"],
	"partner": ["ortaklık", "user_group"],
}

## Tier names and colours (1 = bronze).
const TIER_NAMES: Array[String] = ["Bronz", "Gümüş", "Altın"]
const TIER_COLORS: Array[Color] = [Color("c07a3c"), Color("8e9aad"), Color("e0a317")]
## Colour of an achievement with no tier yet.
const NO_TIER := Color("c9d0db")

## Notification kind -> Hugeicons file.
const NOTE_ICONS: Dictionary = {
	"offer_received": "money_safe", "offer_accepted": "checkmark_circle_02", "offer_rejected": "money_safe",
	"offer_expired": "clock_01", "offer_superseded": "building_03", "listing_sold": "store_01", "likes": "user_group",
	"share_invite": "mail_01", "share_sold": "user_group", "share_invite_declined": "user_group", "share_bought_back": "money_safe",
}


## Task title: "3 kez gelir topla".
static func task_title(kind: String, target: int) -> String:
	var t: String = str((TASKS.get(kind, ["Görev", "sparkles"]) as Array)[0])
	return t % target if t.contains("%d") else t


## Task icon file.
static func task_icon(kind: String) -> String:
	return str((TASKS.get(kind, ["", "sparkles"]) as Array)[1])


## "2 / 3".
static func progress_text(progress: int, target: int) -> String:
	return "%d / %d" % [mini(progress, target), target]


## "+1.200 Akçe".
static func reward_text(amount: int) -> String:
	return "+%s Akçe" % PropertyInfo.group_thousands(amount)


## The 7-day row for a GET /v1/me/daily `streak` block: one entry per calendar day with
## {"day", "amount", "state"}; state is "done", "today" (claimable now), "claimed" (today,
## already taken) or "next".
static func streak_days(streak: Dictionary) -> Array:
	var rewards: Array = streak.get("rewards", [])
	var cal: int = int(streak.get("calendar_day", 1))
	var claimed: bool = bool(streak.get("claimed_today", false))
	var out: Array = []
	for i in rewards.size():
		var day: int = i + 1
		var state: String = "next"
		if day < cal:
			state = "done"
		elif day == cal:
			state = "claimed" if claimed else "today"
		out.append({"day": day, "amount": int(rewards[i]), "state": state})
	return out


## Headline of the streak card: "3 günlük seri" / "Seriye başla".
static func streak_title(streak: Dictionary) -> String:
	var cur: int = int(streak.get("current", 0))
	return "%d günlük seri" % cur if cur > 0 else "Seriye başla"


## Button text of the streak card.
static func streak_button(streak: Dictionary) -> String:
	var days: Array = streak_days(streak)
	var cal: int = int(streak.get("calendar_day", 1))
	if days.is_empty():
		return ""
	var today: Dictionary = days[clampi(cal - 1, 0, days.size() - 1)]
	if bool(streak.get("claimed_today", false)):
		var next: Dictionary = days[cal % days.size()]
		return "Yarın gel: %s Akçe" % PropertyInfo.group_thousands(int(next["amount"]))
	return "Al: %s Akçe" % PropertyInfo.group_thousands(int(today["amount"]))


## Tier name for [param tier] (1-based), "" for 0.
static func tier_name(tier: int) -> String:
	return TIER_NAMES[tier - 1] if tier >= 1 and tier <= TIER_NAMES.size() else ""


## Badge colour for the highest claimed tier.
static func tier_color(tier: int) -> Color:
	return TIER_COLORS[tier - 1] if tier >= 1 and tier <= TIER_COLORS.size() else NO_TIER


## One achievement line: "Gümüş · 7 / 20 bina" or "Altın · tamamlandı".
static func achievement_line(a: Dictionary) -> String:
	var claimed: int = int(a.get("claimed", 0))
	var unit: String = str((ACHIEVEMENTS.get(str(a.get("id", "")), ["", ""]) as Array)[0])
	var head: String = tier_name(claimed) if claimed > 0 else "Rozet yok"
	var nt: Variant = a.get("next_target")
	if nt == null:
		return "%s · tamamlandı" % head
	return "%s · %s / %s %s" % [head, PropertyInfo.group_thousands(mini(int(a.get("progress", 0)), int(nt))), PropertyInfo.group_thousands(int(nt)), unit]


## 0–1 fill towards the next tier.
static func achievement_fill(a: Dictionary) -> float:
	var nt: Variant = a.get("next_target")
	if nt == null:
		return 1.0
	return clampf(float(a.get("progress", 0)) / float(maxi(1, int(nt))), 0.0, 1.0)


## Achievement icon file.
static func achievement_icon(id: String) -> String:
	return str((ACHIEVEMENTS.get(id, ["", "medal_01"]) as Array)[1])


## Inbox row title for a notification from GET /v1/me/notifications (one short line).
static func notification_title(n: Dictionary) -> String:
	var who: String = str(n.get("from_name")) if n.get("from_name") != null else "Bir oyuncu"
	match str(n.get("kind", "")):
		"offer_received":
			return "%s teklif verdi" % who
		"offer_accepted":
			return "%s teklifini kabul etti" % who
		"offer_rejected":
			return "%s teklifini reddetti" % who
		"offer_expired":
			return "Teklifinin süresi doldu"
		"offer_superseded":
			return "Teklif verdiğin bina el değiştirdi"
		"listing_sold":
			return "%s binanı satın aldı" % who
		"likes":
			return "Binan bugün %d beğeni aldı" % int(n.get("count", 1))
		"share_invite":
			return "%s seni ortaklığa davet etti" % who
		"share_sold":
			return "%s hisseni satın aldı" % who
		"share_invite_declined":
			return "%s ortaklık davetini reddetti" % who
		"share_bought_back":
			return "%s hisseni geri aldı" % who
	return "Yeni bildirim"


## Inbox row detail: what it means for the player's Akçe or building.
static func notification_detail(n: Dictionary) -> String:
	var amount: String = PropertyInfo.group_thousands(int(n.get("amount", 0))) if n.get("amount") != null else ""
	match str(n.get("kind", "")):
		"offer_received":
			return "Binana %s Akçe" % amount
		"offer_accepted":
			return "Bina artık senin"
		"offer_rejected", "offer_expired", "offer_superseded":
			return "%s Akçe cüzdanına döndü" % amount
		"listing_sold":
			return "%s Akçe cüzdanında" % amount
		"likes":
			return "Son beğenen %s" % (str(n.get("from_name")) if n.get("from_name") != null else "bir oyuncu")
		"share_invite":
			return "%s Akçe · Mülklerim'de kabul et ya da reddet" % amount
		"share_sold", "share_bought_back":
			return "%s Akçe'lik satış, %%5 kesinti sonrası cüzdanında" % amount
		"share_invite_declined":
			return "Hisselerin sende kaldı"
	return ""


## Notification icon file.
static func notification_icon(kind: String) -> String:
	return str(NOTE_ICONS.get(kind, "notification_01"))


## Where tapping a notification goes: "offers" for offers, "" otherwise.
static func notification_target(kind: String) -> String:
	if kind.begins_with("offer_"):
		return "offers"
	return "properties" if kind == "share_invite" else ""


## "şimdi" / "12 dk" / "3 sa" / "2 gün" since [param iso].
static func time_ago(iso: Variant, now_unix: int) -> String:
	var t: int = SocialView.unix_of(iso)
	if t <= 0:
		return ""
	var s: int = maxi(0, now_unix - t)
	if s < 60:
		return "şimdi"
	if s < 3600:
		return "%d dk" % (s / 60)
	if s < 86400:
		return "%d sa" % (s / 3600)
	return "%d gün" % (s / 86400)


## Istanbul calendar day ("2026-12-16") of a Unix time; Turkey is UTC+3 all year.
static func istanbul_day(unix: int) -> String:
	return Time.get_date_string_from_unix_time(unix + 3 * 3600)
