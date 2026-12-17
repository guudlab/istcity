class_name PartnershipView
extends RefCounted
## Texts, colours and states for the Phase 8 screens (architecture §21.9): the share bar, holder
## rows, the "Hisse sat" form bounds, market and Mülklerim lines. Pure, so every state is
## unit-tested. Numbers come from the server (GET /v1/properties/{id}/partners and friends); the
## client only formats them.

## Shares per building when the server did not say (§21.1).
const UNITS: int = 10
## Shares the manager always keeps (§21.1).
const MANAGER_KEEPS: int = 5
## Manager cell colour, then one token colour per partner (up to 4).
const MANAGER_COLOR := UiTheme.NAVY
const PARTNER_COLORS: Array[Color] = [Color("21b0a4"), Color("f39a2b"), Color("8a63d2"), Color("e8557a")]
## Empty cell (only seen while loading).
const EMPTY_COLOR := Color("e3e8f0")


## "%20" for [param units] of [param total].
static func percent(units: int, total: int = UNITS) -> String:
	return "%" + str(int(round(100.0 * float(units) / float(maxi(1, total)))))


## Holders in display order (manager first, then partners as the server sorted them):
## {user_id, name, level, units, income_per_hour, is_me, is_manager, color}.
static func holders(data: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var m: Variant = data.get("manager")
	if m is Dictionary:
		out.append(_holder(m, true, MANAGER_COLOR))
	var parts: Array = data.get("partners", []) if data.get("partners") is Array else []
	for k in parts.size():
		out.append(_holder(parts[k], false, PARTNER_COLORS[k % PARTNER_COLORS.size()]))
	return out


static func _holder(h: Dictionary, manager: bool, color: Color) -> Dictionary:
	return {"user_id": str(h.get("user_id", "")), "name": str(h.get("name", "Oyuncu")), "level": int(h.get("level", 1)),
		"units": int(h.get("units", 0)), "income_per_hour": int(h.get("income_per_hour", 0)), "is_me": bool(h.get("is_me", false)),
		"is_manager": manager, "color": color}


## One colour per share cell (manager's first), [code]units[/code] cells long.
static func bar_cells(data: Dictionary) -> Array[Color]:
	var total: int = int(data.get("units", UNITS))
	var cells: Array[Color] = []
	for h: Dictionary in holders(data):
		for _i in int(h["units"]):
			if cells.size() < total:
				cells.append(h["color"])
	while cells.size() < total:
		cells.append(EMPTY_COLOR)
	return cells


## True when the building has at least one partner.
static func has_partners(data: Dictionary) -> bool:
	return data.get("partners") is Array and not (data["partners"] as Array).is_empty()


## Holder row title: "Kaan (sen)" / "Ayşe".
static func holder_title(h: Dictionary) -> String:
	return str(h["name"]) + (" (sen)" if bool(h["is_me"]) else "")


## Holder row line: "Yönetici · Sv 3 · %50 · +120/sa".
static func holder_line(h: Dictionary, total: int = UNITS) -> String:
	var role: String = "Yönetici" if bool(h["is_manager"]) else "Ortak"
	return "%s · Sv %d · %s · +%s/sa" % [role, int(h["level"]), percent(int(h["units"]), total),
		PropertyInfo.group_thousands(int(h["income_per_hour"]))]


## The caller's holder entry, or {}.
static func me(data: Dictionary) -> Dictionary:
	for h: Dictionary in holders(data):
		if bool(h["is_me"]):
			return h
	return {}


## Units the caller has in their own active listings.
static func listed_units(data: Dictionary) -> int:
	var n: int = 0
	for l: Variant in data.get("listings", []) if data.get("listings") is Array else []:
		if bool((l as Dictionary).get("is_mine", false)):
			n += int((l as Dictionary).get("units", 0))
	return n


## Units the caller may still put up for sale: the manager keeps [constant MANAGER_KEEPS],
## a partner can sell all; minus units already listed.
static func sellable(data: Dictionary) -> int:
	var h: Dictionary = me(data)
	if h.is_empty():
		return 0
	var keep: int = MANAGER_KEEPS if bool(h["is_manager"]) else 0
	return maxi(0, int(h["units"]) - keep - listed_units(data))


## Price bounds per share: {min, max, value}.
static func bounds(data: Dictionary) -> Dictionary:
	var b: Dictionary = data.get("unit_price") if data.get("unit_price") is Dictionary else {}
	var v: int = int(data.get("unit_value", 0))
	return {"min": int(b.get("min", 1)), "max": int(b.get("max", maxi(1, v))), "value": v}


## Suggested price per share: the book value per share, inside the bounds.
static func default_price(data: Dictionary) -> int:
	var b: Dictionary = bounds(data)
	return clampi(int(b["value"]), int(b["min"]), int(b["max"]))


## Form hint: "Hisse başı 1.000–6.000 Akçe · defter değeri 2.000".
static func price_hint(data: Dictionary) -> String:
	var b: Dictionary = bounds(data)
	return "Hisse başı %s–%s Akçe · defter değeri %s" % [PropertyInfo.group_thousands(int(b["min"])),
		PropertyInfo.group_thousands(int(b["max"])), PropertyInfo.group_thousands(int(b["value"]))]


## Pure: the price typed into the form ("1.500" → 1500), 0 when not a number.
static func parse_price(t: String) -> int:
	var s: String = t.replace(".", "").replace(" ", "").strip_edges()
	return int(s) if s.is_valid_int() else 0


## Buyout price of a partner: units × book value per share (as the server computes it).
static func buyout_price(data: Dictionary, h: Dictionary) -> int:
	return int(h.get("units", 0)) * int(data.get("unit_value", 0))


## Listing line in the cap table: "Pazarda · 2 hisse · 4.000 Akçe" / "Ayşe'ye davet · …".
static func listing_line(l: Dictionary) -> String:
	var inv: Variant = l.get("invitee")
	var head: String = "Davet: %s" % str((inv as Dictionary).get("name", "")) if inv is Dictionary else "Pazarda"
	if inv is Dictionary and not bool(l.get("is_mine", false)):
		head = "%s seni davet etti" % str((l.get("seller", {}) as Dictionary).get("name", "Bir oyuncu"))
	return "%s · %d hisse · %s Akçe" % [head, int(l.get("units", 0)), PropertyInfo.group_thousands(int(l.get("price", 0)))]


## The invitation for the caller in a cap table answer, or {}.
static func my_invitation(data: Dictionary) -> Dictionary:
	for l: Variant in data.get("listings", []) if data.get("listings") is Array else []:
		var d: Dictionary = l
		if d.get("invitee") is Dictionary and not bool(d.get("is_mine", false)):
			return d
	return {}


## Pazar "Ortaklık" row: {title, line, price, mine}.
static func market_row(l: Dictionary) -> Dictionary:
	var parts: Array[String] = ["%d hisse (%s)" % [int(l.get("units", 0)), percent(int(l.get("units", 0)))]]
	parts.append("+%s/sa" % _num(float(l.get("income_per_hour", 0))))
	if l.get("payback_days") != null:
		parts.append("geri dönüş %s gün" % _num(float(l["payback_days"])))
	var seller: Dictionary = l.get("seller") if l.get("seller") is Dictionary else {}
	parts.append(str(seller.get("name", "Oyuncu")))
	var title: String = str(l.get("title", "Bina"))
	if l.get("mahalle") != null:
		title += " · " + str(l["mahalle"])
	return {"title": title, "line": " · ".join(parts), "price": PropertyInfo.group_thousands(int(l.get("price", 0))),
		"mine": bool(l.get("is_mine", false))}


## Mülklerim "Ortaklıklarım" row line: "Yönetici Kaan · +23/sa · kasa 120".
static func partnership_line(p: Dictionary) -> String:
	var m: Dictionary = p.get("manager") if p.get("manager") is Dictionary else {}
	return "Yönetici %s · +%s/sa · kasa %s" % [str(m.get("name", "Oyuncu")), PropertyInfo.group_thousands(int(p.get("income_per_hour", 0))),
		PropertyInfo.group_thousands(int(p.get("pending", 0)))]


## Mülklerim invitation line: "Kaan · 2 hisse (%20) · 4.000 Akçe".
static func invitation_line(i: Dictionary) -> String:
	var f: Dictionary = i.get("from") if i.get("from") is Dictionary else {}
	return "%s davet etti · %d hisse (%s) · %s Akçe" % [str(f.get("name", "Bir oyuncu")), int(i.get("units", 0)),
		percent(int(i.get("units", 0))), PropertyInfo.group_thousands(int(i.get("price", 0)))]


## Partner screen headline: "Payın %20 · +23/sa".
static func share_headline(units: int, income_per_hour: int, total: int = UNITS) -> String:
	return "Payın %s · +%s/sa" % [percent(units, total), PropertyInfo.group_thousands(income_per_hour)]


## Building sheet line: "Ortaklar: Ali %20, Ayşe %10" ("" without partners).
static func sheet_line(data: Dictionary) -> String:
	if not has_partners(data):
		return ""
	var total: int = int(data.get("units", UNITS))
	var names: Array[String] = []
	for h: Dictionary in holders(data):
		if not bool(h["is_manager"]):
			names.append("%s %s" % [str(h["name"]), percent(int(h["units"]), total)])
	return "Ortaklar: " + ", ".join(names)


## "12" / "12,5": one decimal only when needed (Turkish comma).
static func _num(x: float) -> String:
	var r: float = round(x * 10.0) / 10.0
	if is_equal_approx(r, round(r)):
		return PropertyInfo.group_thousands(int(round(r)))
	return PropertyInfo.group_thousands(int(floor(r))) + "," + str(int(round((r - floor(r)) * 10.0)))
