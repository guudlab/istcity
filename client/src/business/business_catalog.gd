class_name BusinessCatalog
extends RefCounted
## The business catalog from GET /v1/catalog/businesses (architecture §17.1, §17.6).
## Display data only: names, icons, effects and event texts. Costs come from the server
## (GET /v1/me/properties/{id} → costs), so the client never prices anything itself.

## Server economy version this catalog belongs to.
var economy_version: int = 0
## type id -> Dictionary (id, name, icon, income_factor, categories, min_area_m2, event, upgrades).
var types: Dictionary = {}
## Type ids in catalog order.
var type_order: PackedStringArray = []
var max_level: int = 5
## Income multiplier per level (index 0 = level 1).
var level_mult: PackedFloat32Array = []
var cap_hours_per_level: int = 1
var name_min: int = 2
var name_max: int = 24
var event_window_s: int = 120
var event_min_s_per_task: int = 4
var event_reward_hours: float = 2.0
var event_daily_limit: int = 8


## Parses the catalog JSON; null when it is not one.
static func from_json(d: Variant) -> BusinessCatalog:
	if not (d is Dictionary) or not ((d as Dictionary).get("types") is Array):
		return null
	var j: Dictionary = d
	var c := BusinessCatalog.new()
	c.economy_version = int(j.get("economy_version", 0))
	for t: Variant in j["types"]:
		if t is Dictionary and str((t as Dictionary).get("id", "")) != "":
			var id: String = str((t as Dictionary)["id"])
			c.types[id] = t
			c.type_order.append(id)
	var lv: Variant = j.get("levels")
	if lv is Dictionary:
		c.max_level = int((lv as Dictionary).get("max", 5))
		c.cap_hours_per_level = int((lv as Dictionary).get("cap_hours_per_level", 1))
		for m: Variant in (lv as Dictionary).get("income_mult", []):
			c.level_mult.append(float(m))
	var n: Variant = j.get("name")
	if n is Dictionary:
		c.name_min = int((n as Dictionary).get("min", 2))
		c.name_max = int((n as Dictionary).get("max", 24))
	var e: Variant = j.get("events")
	if e is Dictionary:
		c.event_window_s = int((e as Dictionary).get("window_s", 120))
		c.event_min_s_per_task = int((e as Dictionary).get("min_s_per_task", 4))
		c.event_reward_hours = float((e as Dictionary).get("reward_hours", 2.0))
		c.event_daily_limit = int((e as Dictionary).get("daily_limit", 8))
	return c if c.type_order.size() > 0 else null


## Turkish name of a type ("Kafe"), or the id when unknown.
func type_name(type_id: String) -> String:
	return str((types.get(type_id, {}) as Dictionary).get("name", type_id))


## Icon id of a type (Hugeicons name), or "building_03".
func type_icon(type_id: String) -> String:
	return str((types.get(type_id, {}) as Dictionary).get("icon", "building_03"))


## Income factor of a type (×1.3), 1.0 when unknown.
func income_factor(type_id: String) -> float:
	return float((types.get(type_id, {}) as Dictionary).get("income_factor", 1.0))


## Upgrade definitions of a type, in catalog order.
func upgrades_of(type_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for u: Variant in (types.get(type_id, {}) as Dictionary).get("upgrades", []):
		if u is Dictionary:
			out.append(u)
	return out


## Event of a type: {"id", "title", "task"}; empty when unknown.
func event_of(type_id: String) -> Dictionary:
	var e: Variant = (types.get(type_id, {}) as Dictionary).get("event")
	return e if e is Dictionary else {}


## Effect line of an upgrade: "Gelir +%18 · boğaz manzarası", "Etkinlik ödülü +%25", "Kasa +2 sa".
static func effect_line(u: Dictionary) -> String:
	var v: float = float(u.get("value", 0))
	var line: String
	match str(u.get("effect", "")):
		"income_pct":
			line = "Gelir +%%%d" % roundi(v * 100.0)
		"event_reward_pct":
			line = "Etkinlik ödülü +%%%d" % roundi(v * 100.0)
		"cap_hours":
			line = "Kasa +%d sa" % int(v)
		_:
			line = ""
	var flavour: String = str(u.get("flavour", ""))
	return line if flavour.is_empty() else "%s · %s" % [line, flavour]


## Income multiplier line of a level step: "Gelir ×1,25 → ×1,55".
func level_line(level: int) -> String:
	if level < 1 or level >= max_level or level_mult.size() < level + 1:
		return ""
	return "Gelir ×%s → ×%s · kasa +%d sa" % [_num(level_mult[level - 1]), _num(level_mult[level]), cap_hours_per_level]


static func _num(v: float) -> String:
	var s: String = ("%.2f" % v).rstrip("0").rstrip(".")
	return s.replace(".", ",")
