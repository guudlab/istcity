class_name ReminderPlanner
extends RefCounted
## Plans the local phone reminders of architecture §20.5 from a snapshot of what the
## server last said. Pure: no plugin, no clock, no files; [PhoneNotifications] hands
## the result to the device. Times are unix seconds; Istanbul is UTC+3 all year.

## Notification kinds, also the keys of the Ayarlar → Bildirimler switches.
const KINDS: Array[String] = ["income_full", "event_ready", "streak"]
## Fixed ids, so a new plan replaces the old one instead of stacking.
const IDS: Dictionary = {"income_full": 701, "event_ready": 702, "streak": 703}
## Switch labels for Ayarlar → Bildirimler: [title, subtitle].
const LABELS: Dictionary = {
	"income_full": ["Kasan doldu", "Binaların gelir kasası dolunca"],
	"event_ready": ["Etkinlik hazır", "İşletmende yeni etkinlik başlayınca"],
	"streak": ["Serini kaybetme", "Akşam 20:00'de, seri ödülü alınmadıysa"],
}
const TEXTS: Dictionary = {
	"income_full": ["Kasan doldu", "Binaların artık gelir biriktirmiyor. Gel, topla."],
	"event_ready": ["Etkinlik hazır", "İşletmende yeni bir etkinlik seni bekliyor."],
	"streak": ["Serini kaybetme", "Bugünkü giriş ödülün seni bekliyor."],
}
const MAX_PLANNED: int = 3
const ISTANBUL_OFFSET_S: int = 3 * 3600
## Reminders closer than this are skipped (the player is in the game anyway).
const MIN_LEAD_S: int = 60


## The reminders to schedule, soonest first, at most [constant MAX_PLANNED]. Each is
## {"id", "kind", "at", "delay", "title", "body"}. [param snap] keys: "now" (server unix
## time), "full_at" (wallet, 0 = none), "next_event_at" (0 = none), "streak_current",
## "streak_claimed_today". [param enabled] maps a kind to false to switch it off.
## [param hours] may override "quiet_start" (23), "quiet_end" (9), "streak" (20).
static func plan(snap: Dictionary, enabled: Dictionary = {}, hours: Dictionary = {}) -> Array[Dictionary]:
	var now: int = int(snap.get("now", 0))
	var q_start: int = int(hours.get("quiet_start", 23))
	var q_end: int = int(hours.get("quiet_end", 9))
	var times := {
		"income_full": int(snap.get("full_at", 0)),
		"event_ready": int(snap.get("next_event_at", 0)),
		"streak": streak_time(now, int(snap.get("streak_current", 0)), bool(snap.get("streak_claimed_today", false)), int(hours.get("streak", 20))),
	}
	var out: Array[Dictionary] = []
	for kind: String in KINDS:
		if not bool(enabled.get(kind, true)):
			continue
		var at: int = int(times[kind])
		if at <= 0:
			continue
		at = out_of_quiet(at, q_start, q_end)
		if at - now < MIN_LEAD_S:
			continue
		out.append({"id": IDS[kind], "kind": kind, "at": at, "delay": at - now, "title": TEXTS[kind][0], "body": TEXTS[kind][1]})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) < int(b["at"]))
	if out.size() > MAX_PLANNED:
		out.resize(MAX_PLANNED)
	return out


## The planner's snapshot from the server's answers: [param now] (server unix time), the
## wallet's [param full_at] and the heartbeat answer [param me] (GET /v1/me).
static func snapshot(now: int, full_at: int, me: Dictionary) -> Dictionary:
	var streak: Variant = me.get("streak", {})
	var st: Dictionary = streak if streak is Dictionary else {}
	return {"now": now, "full_at": full_at, "next_event_at": WalletState.unix_from_iso(me.get("next_event_at")),
		"streak_current": int(st.get("current", 0)), "streak_claimed_today": bool(st.get("claimed_today", false))}


## When to send the streak reminder: [param hour]:00 Istanbul on the next day the streak
## is not claimed yet (today when unclaimed and before that hour, else tomorrow when
## today is claimed); 0 when the streak is shorter than two days or today is missed.
static func streak_time(now: int, current: int, claimed_today: bool, hour: int = 20) -> int:
	if current < 2 or now <= 0:
		return 0
	var day_start: int = istanbul_day_start(now)
	var today_at: int = day_start + hour * 3600
	if claimed_today:
		return today_at + 86400
	return today_at if now < today_at else 0


## Moves [param at] out of the quiet hours ([param q_start]:00–[param q_end]:00 Istanbul)
## to [param q_end]:00 of the right day.
static func out_of_quiet(at: int, q_start: int = 23, q_end: int = 9) -> int:
	var day_start: int = istanbul_day_start(at)
	var h: int = (at - day_start) / 3600
	if h >= q_start:
		return day_start + 86400 + q_end * 3600
	if h < q_end:
		return day_start + q_end * 3600
	return at


## Unix time of 00:00 Istanbul on the day of [param unix].
static func istanbul_day_start(unix: int) -> int:
	var local: int = unix + ISTANBUL_OFFSET_S
	return local - posmod(local, 86400) - ISTANBUL_OFFSET_S
