class_name BusinessDetail
extends RefCounted
## One owned building as GET /v1/me/properties/{id} reports it (architecture §17.6): its
## store, business, open event and the Akçe costs of what can be bought next. Pure; the
## pending amount ticks locally for display only, like [WalletState].

var property_id: String = ""
var building_id: String = ""
var region: String = ""
var chunk: Vector2i = Vector2i.ZERO
var has_chunk: bool = false
var category: String = ""
var place: String = ""
var price_paid: int = 0
var income_per_hour: int = 0
var cap_hours: int = 8
var pending: int = 0
## Unix seconds (server clock).
var last_collected_at: int = 0
var full_at: int = 0
var server_time: int = 0
## Local monotonic seconds when the answer arrived.
var received_at: float = 0.0
## {"type", "name", "level", "upgrades": [ids]} or empty without a business.
var business: Dictionary = {}
## {"event_id", "kind", "tasks", "status", "expires_at", "started_at"} or empty.
var event: Dictionary = {}
var cost_open: int = -1
var cost_level: int = -1
## upgrade id -> Akçe (only those not bought yet).
var cost_upgrades: Dictionary = {}
var allowed_types: PackedStringArray = []
var default_name: String = ""
var events_today: int = 0
var events_daily_limit: int = 8


## Parses the detail JSON; null when it is not one.
static func from_json(d: Variant, local_now: float) -> BusinessDetail:
	if not (d is Dictionary) or str((d as Dictionary).get("property_id", "")) == "":
		return null
	var j: Dictionary = d
	var b := BusinessDetail.new()
	b.property_id = str(j["property_id"])
	b.building_id = str(j.get("building_id", "")) if j.get("building_id") != null else ""
	b.region = str(j.get("region", ""))
	var c: Variant = j.get("chunk")
	if c is Array and (c as Array).size() == 2:
		b.chunk = Vector2i(int(c[0]), int(c[1]))
		b.has_chunk = true
	b.category = str(j.get("category", "")) if j.get("category") != null else ""
	b.place = str(j.get("place", "")) if j.get("place") != null else ""
	b.price_paid = int(j.get("price_paid", 0))
	b.income_per_hour = int(j.get("income_per_hour", 0))
	b.cap_hours = int(j.get("cap_hours", 8))
	b.pending = int(j.get("pending", 0))
	b.last_collected_at = WalletState.unix_from_iso(j.get("last_collected_at"))
	b.full_at = WalletState.unix_from_iso(j.get("full_at"))
	b.server_time = WalletState.unix_from_iso(j.get("server_time"))
	b.received_at = local_now
	b.business = j["business"] if j.get("business") is Dictionary else {}
	b.event = j["event"] if j.get("event") is Dictionary else {}
	var costs: Variant = j.get("costs")
	if costs is Dictionary:
		var cd: Dictionary = costs
		b.cost_open = int(cd["open"]) if cd.get("open") != null else -1
		b.cost_level = int(cd["level"]) if cd.get("level") != null else -1
		if cd.get("upgrades") is Dictionary:
			for k: String in cd["upgrades"]:
				b.cost_upgrades[k] = int(cd["upgrades"][k])
	for t: Variant in j.get("allowed_types", []):
		b.allowed_types.append(str(t))
	b.default_name = str(j.get("default_name", "")) if j.get("default_name") != null else ""
	b.events_today = int(j.get("events_today", 0))
	b.events_daily_limit = int(j.get("events_daily_limit", 8))
	return b


## True when the building has a business.
func has_business() -> bool:
	return not business.is_empty()


## Business level (0 without a business).
func level() -> int:
	return int(business.get("level", 0))


## True when an upgrade id was bought.
func has_upgrade(id: String) -> bool:
	return (business.get("upgrades", []) as Array).has(id)


## Server time now, estimated from the answer's time and the local time since.
func server_now(local_now: float) -> int:
	return server_time + int(maxf(0.0, local_now - received_at))


## Pending income to show at [param local_now], never above the cap.
func pending_at(local_now: float) -> int:
	var cap_total: int = income_per_hour * cap_hours
	var grown: int = int(floor(float(income_per_hour) * maxf(0.0, local_now - received_at) / 3600.0))
	return mini(pending + grown, maxi(pending, cap_total))


## Share of the store that is full, 0..1.
func store_fill(local_now: float) -> float:
	var cap_total: int = income_per_hour * cap_hours
	return clampf(float(pending_at(local_now)) / float(cap_total), 0.0, 1.0) if cap_total > 0 else 0.0


## Seconds since the last collect (server clock).
func away_s(local_now: float) -> int:
	return maxi(0, server_now(local_now) - last_collected_at) if last_collected_at > 0 else 0


## Seconds until the store is full (0 when full).
func until_full_s(local_now: float) -> int:
	return maxi(0, full_at - server_now(local_now)) if full_at > 0 else 0


## "6 sa 12 dk" / "45 dk" / "1 dk".
static func duration_text(seconds: int) -> String:
	var m: int = maxi(0, seconds) / 60
	var h: int = m / 60
	m = m % 60
	if h > 0:
		return "%d sa %d dk" % [h, m] if m > 0 else "%d sa" % h
	return "%d dk" % maxi(m, 1) if seconds > 0 else "0 dk"


## The open event's status: "", "offered" or "started".
func event_status() -> String:
	return str(event.get("status", ""))


## Applies a business write's answer (open/upgrade) so the screen updates at once.
func apply_write(d: Dictionary, local_now: float) -> void:
	if d.get("business") is Dictionary:
		business = d["business"]
	income_per_hour = int(d.get("income_per_hour", income_per_hour))
	cap_hours = int(d.get("cap_hours", cap_hours))
	pending = 0
	server_time = server_now(local_now)
	last_collected_at = server_time
	full_at = server_time + cap_hours * 3600
	received_at = local_now
