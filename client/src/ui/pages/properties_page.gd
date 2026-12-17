class_name PropertiesPage
extends UiPage
## "Mülklerim" (all-screens mockup): balance in the header, a navy summary card
## (Portföy değeri, Saatlik gelir, Kasada) with "Hepsini topla", filter chips and
## one card per owned building (name, kind, income, store bar). Data: GET
## /v1/me/properties (§15.6) and the wallet; nothing is computed that the server
## does not send. Tapping a building flies the camera to it. Phase 5 adds the
## business line ("İşletme kur" / name + level) from the row's `business` field;
## tapping a building opens its business screen ([BusinessPage]).

## Emitted with a camera box when the player taps a building without a server id.
signal focus_requested(box: AABB)
## Emitted with the property id when the player taps a building: opens its business screen (Phase 5).
signal business_requested(property_id: String)
## Emitted with the property id when the player taps a partnership or an invitation (Phase 8).
signal partnership_requested(property_id: String)

var api: ApiClient
var wallet: WalletService
var map_manager: MapManager

## Rows from the server (Dictionaries), newest first.
var items: Array = []
## Active filter: "all", "business" or "empty".
var filter: String = "all"

var _balance: Label
var _value: Label
var _income: Label
var _pending: Label
var _collect: Button
var _chips: HBoxContainer
var _list: VBoxContainer
var _status: Label
## Phase 8 (§21.9): "Ortaklıklarım" (buildings with the player's shares, invitations).
var partnership: PartnershipService
## Last GET /v1/me/partnerships answer.
var partnerships: Dictionary = {}
var _psection: Label
var _plist: VBoxContainer


## Smallest height of a property card, in canvas pixels.
const CARD_MIN_H: int = 136


func _init() -> void:
	page_id = "properties"
	title = "Mülklerim"


## Totals for the summary card: price paid, hourly income, pending, count.
## Name for a building whose map chunk is not loaded yet: "Bina #8204" rather
## than the raw OSM id (pure, for tests).
static func fallback_name(building_id: String) -> String:
	var digits: String = ""
	for ch in building_id:
		if ch >= "0" and ch <= "9":
			digits += ch
	return "Bina #" + digits.right(4) if not digits.is_empty() else "Bina"


static func summary(list: Array) -> Dictionary:
	var value: int = 0
	var iph: int = 0
	var pending: int = 0
	for it: Variant in list:
		var d: Dictionary = it
		value += int(d.get("price_paid", 0))
		iph += int(d.get("income_per_hour", 0))
		pending += int(d.get("pending", 0))
	return {"value": value, "income": iph, "pending": pending, "count": list.size()}


## True when [param it] has a business (Phase 5 field; absent until then).
static func has_business(it: Dictionary) -> bool:
	return it.get("business") is Dictionary


## Rows matching [param f] ("all", "business", "empty").
static func filtered(list: Array, f: String) -> Array:
	if f == "all":
		return list
	return list.filter(func(it: Variant) -> bool: return has_business(it as Dictionary) == (f == "business"))


## Store fill (0..1) of a row: pending / (income × its cap, 8 h when not sent), 0 when unknown.
static func store_fill(it: Dictionary, cap_hours: float = -1.0) -> float:
	if cap_hours < 0.0:
		cap_hours = float(it.get("cap_hours", 8.0))
	var cap: float = float(it.get("income_per_hour", 0)) * cap_hours
	return clampf(float(it.get("pending", 0)) / cap, 0.0, 1.0) if cap > 0.0 else 0.0


func build() -> void:
	_balance = UiKit.chip("—", Color.WHITE, UiTheme.TEXT, UiTheme.FONT_BODY).get_node("Label")
	header_right.add_child(_balance.get_parent())

	var card := PanelContainer.new()
	card.name = "Summary"
	var sb := UiTheme.box(UiTheme.NAVY, UiTheme.RADIUS_L)
	sb.set_content_margin_all(UiTheme.SPACE_L)
	card.add_theme_stylebox_override("panel", sb)
	body.add_child(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UiTheme.SPACE_M)
	card.add_child(v)
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", UiTheme.SPACE_M)
	v.add_child(stats)
	_value = _summary_stat(stats, "Portföy değeri", Color.WHITE)
	_income = _summary_stat(stats, "Saatlik gelir", Color.WHITE)
	_pending = _summary_stat(stats, "Kasada", Color("ffc93c"))
	_collect = Button.new()
	_collect.name = "CollectAll"
	_collect.text = "Hepsini topla"
	_collect.icon = preload("res://assets/icons/ui/akce_coin.svg")
	_collect.add_theme_constant_override("icon_max_width", 36)
	UiTheme.style_button(_collect, "secondary", UiTheme.FONT_CALLOUT)
	_collect.add_theme_font_override("font", UiTheme.bold_font())
	var gold := UiTheme.box(Color("ffc93c"), UiTheme.RADIUS_M)
	var gold_p := UiTheme.box(Color("f0b520"), UiTheme.RADIUS_M)
	var gold_d := UiTheme.box(Color(1, 1, 1, 0.18), UiTheme.RADIUS_M)
	for st in ["normal", "hover", "focus"]:
		_collect.add_theme_stylebox_override(st, gold)
	_collect.add_theme_stylebox_override("pressed", gold_p)
	_collect.add_theme_stylebox_override("disabled", gold_d)
	_collect.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.6))
	_collect.pressed.connect(_on_collect)
	_collect.add_theme_constant_override("h_separation", UiTheme.SPACE_S)
	UiKit.center_icon_text(_collect, 36.0)
	UiFx.attach_press(_collect)
	v.add_child(_collect)

	_chips = HBoxContainer.new()
	_chips.name = "Filters"
	_chips.add_theme_constant_override("separation", UiTheme.SPACE_XS)
	body.add_child(_chips)
	_status = UiTheme.caption_label("", UiTheme.FONT_BODY)
	body.add_child(_status)
	_list = VBoxContainer.new()
	_list.name = "List"
	_list.add_theme_constant_override("separation", UiTheme.SPACE_S)
	body.add_child(_list)
	_psection = UiKit.section("Ortaklıklarım")
	_psection.name = "PartnershipsTitle"
	_psection.visible = false
	body.add_child(_psection)
	_plist = VBoxContainer.new()
	_plist.name = "Partnerships"
	_plist.add_theme_constant_override("separation", UiTheme.SPACE_S)
	body.add_child(_plist)

	var find := Button.new()
	find.name = "FindNew"
	find.text = "+  Haritadan yeni mülk bul"
	UiTheme.style_button(find, "ghost", UiTheme.FONT_BODY)
	var dashed := UiTheme.box(Color(1, 1, 1, 0.5), UiTheme.RADIUS_M)
	dashed.border_color = Color(0.12, 0.16, 0.27, 0.22)
	dashed.set_border_width_all(2)
	for st in ["normal", "hover", "focus"]:
		find.add_theme_stylebox_override(st, dashed)
	find.add_theme_color_override("font_color", UiTheme.SUBTLE)
	find.pressed.connect(func() -> void: navigate.emit("map"))
	body.add_child(find)
	if wallet != null:
		wallet.changed.connect(func(_w: WalletState) -> void: _refresh_wallet())


func refresh() -> void:
	_refresh_wallet()
	if api == null:
		_show(null)
		return
	_status.visible = false
	UiKit.show_skeleton(_list, 3)
	var res: HttpResult = await api.get_json("/v1/me/properties")
	var d: Variant = res.json()
	if res.ok() and d is Dictionary and (d as Dictionary).get("properties") is Array:
		_show((d as Dictionary)["properties"])
	else:
		_show(null)
	if partnership != null:
		show_partnerships(await partnership.mine())


## Renders GET /v1/me/partnerships: invitations first, then the buildings with shares (also used by tests).
func show_partnerships(r: Dictionary) -> void:
	partnerships = r if str(r.get("result", "ok")) == "ok" else {}
	UiPage.clear(_plist)
	var inv: Array = partnerships.get("invitations", [])
	var parts: Array = partnerships.get("partnerships", [])
	_psection.visible = not inv.is_empty() or not parts.is_empty()
	for i: Variant in inv:
		var d: Dictionary = i
		_plist.add_child(_partner_card("Invite_", d, PartnershipView.invitation_line(d), "Davet", Color("fcefd2"), Color("8a5a00"), "mail_01"))
	for p: Variant in parts:
		var d: Dictionary = p
		_plist.add_child(_partner_card("Partner_", d, PartnershipView.partnership_line(d), "Ortak " + PartnershipView.percent(int(d.get("units", 0))),
			Color("dff5f1"), Color("13806f"), "user_group"))


func _partner_card(prefix: String, d: Dictionary, line: String, chip_text: String, bg: Color, fg: Color, icon_name: String) -> Control:
	var pid: String = str(d.get("property_id", ""))
	var b := UiKit.row(str(d.get("title", "Bina")), line, "", icon_name, false)
	b.name = prefix + pid.substr(0, 8)
	var box := PanelContainer.new()
	var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
	sb.set_content_margin_all(UiTheme.SPACE_S)
	box.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_S)
	box.add_child(h)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(b)
	var chip := UiKit.chip(chip_text, bg, fg, UiTheme.FONT_CAPTION)
	chip.name = "Status"
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(chip)
	b.pressed.connect(func() -> void: partnership_requested.emit(pid))
	return box


func _refresh_wallet() -> void:
	var w: WalletState = wallet.state if wallet != null else null
	_balance.text = PropertyInfo.group_thousands(w.balance) if w != null else "—"
	var pending: int = wallet.pending_now() if wallet != null and w != null else 0
	_collect.disabled = pending <= 0 or (wallet != null and wallet.collecting)
	_collect.text = "Hepsini topla" if pending <= 0 else "Hepsini topla  +" + PropertyInfo.group_thousands(pending)


func _on_collect() -> void:
	if wallet == null:
		return
	await wallet.collect()
	refresh()


func _show(list: Variant) -> void:
	UiPage.clear(_list)
	UiPage.clear(_chips)
	if list == null:
		items = []
		UiFx.show_text(_status, "Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.")
		_status.visible = true
		_set_totals(summary([]))
		return
	items = list
	var s: Dictionary = summary(items)
	_set_totals(s)
	var with_business: int = filtered(items, "business").size()
	for spec: Array in [["all", "Tümü %d" % items.size()], ["business", "İşletmeler %d" % with_business], ["empty", "Boş %d" % (items.size() - with_business)]]:
		var b := Button.new()
		b.text = str(spec[1])
		var on: bool = spec[0] == filter
		UiTheme.style_button(b, "primary" if on else "ghost", UiTheme.FONT_BODY - 2)
		b.custom_minimum_size.y = 64
		var id: String = str(spec[0])
		b.pressed.connect(func() -> void:
			filter = id
			_show(items))
		_chips.add_child(b)
	var rows: Array = filtered(items, filter)
	_status.visible = rows.is_empty()
	if items.is_empty():
		UiFx.show_text(_status, "Henüz binan yok. Haritada sarı çerçeveli bir binaya dokun ve satın al.")
	elif rows.is_empty():
		UiFx.show_text(_status, "Bu filtrede bina yok.")
	for it: Variant in rows:
		_list.add_child(_card(it as Dictionary))


func _set_totals(s: Dictionary) -> void:
	_value.text = PropertyInfo.group_thousands(int(s["value"]))
	_income.text = "+" + PropertyInfo.group_thousands(int(s["income"]))
	_pending.text = PropertyInfo.group_thousands(int(s["pending"]))


func _summary_stat(parent: Container, caption: String, color: Color) -> Label:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 0)
	parent.add_child(v)
	v.add_child(UiKit.text(caption, UiTheme.FONT_CAPTION, Color(1, 1, 1, 0.75)))
	var l := UiKit.text("—", UiTheme.FONT_TITLE - 2, color, true)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(l)
	return l


## One owned building: icon tile, name, kind • price, income, store bar.
func _card(it: Dictionary) -> Control:
	var rec: BuildingRecord = null
	var id: String = str(it.get("building_id", "")) if it.get("building_id") != null else ""
	if map_manager != null and not id.is_empty():
		rec = map_manager.building_by_id(id)
	var b := Button.new()
	b.name = "Property_" + str(it.get("property_id", ""))
	b.focus_mode = Control.FOCUS_NONE
	var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
	var sp := UiTheme.box(UiTheme.FILL, UiTheme.RADIUS_M)
	for st in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_stylebox_override("pressed", sp)
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		m.add_theme_constant_override(side, UiTheme.SPACE_M)
	b.add_child(m)
	# A Button does not grow with its children: keep it as tall as its content.
	var fit := func() -> void:
		b.custom_minimum_size.y = maxf(float(CARD_MIN_H), m.get_combined_minimum_size().y)
	m.minimum_size_changed.connect(fit)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(h)
	var tile := UiKit.icon_tile("building_03", UiTheme.NAVY, Color("e9eef7"), 104)
	tile.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(tile)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", UiTheme.SPACE_XS)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var info: PropertyInfo = PropertyInfo.from_building(rec) if rec != null else null
	var name_text: String = info.title() if info != null else fallback_name(id)
	# Title row: name left, business status chip right (never under the card).
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiTheme.SPACE_S)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	var title_l := UiKit.text(name_text, UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	title_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_l.clip_text = true
	title_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(title_l)
	var chip: PanelContainer
	if not has_business(it):
		chip = UiKit.chip("İşletme kur", Color("fcefd2"), Color("8a5a00"), UiTheme.FONT_CAPTION)
	else:
		var bz: Dictionary = it["business"]
		chip = UiKit.chip("Seviye %d" % int(bz.get("level", 1)), Color("dcf3e4"), Color("17733f"), UiTheme.FONT_CAPTION)
	chip.name = "Status"
	top.add_child(chip)
	var kind: String = info.category_label() if info != null else "Bina"
	if has_business(it):
		kind = str((it["business"] as Dictionary).get("name", kind))
	var sub := UiKit.text("%s • %s Akçe'ye alındı" % [kind, PropertyInfo.group_thousands(int(it.get("price_paid", 0)))], UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(sub)
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(line)
	var inc := UiKit.text("+%s/sa" % PropertyInfo.group_thousands(int(it.get("income_per_hour", 0))), UiTheme.FONT_BODY, UiTheme.SUCCESS, true)
	inc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(inc)
	line.add_child(UiKit.text("kasa %s" % PropertyInfo.group_thousands(int(it.get("pending", 0))), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE))
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	bar.max_value = 1.0
	bar.value = store_fill(it)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 4))
	bar.add_theme_stylebox_override("fill", UiTheme.box(UiTheme.CORAL if bar.value >= 1.0 else Color("ffc93c"), 4))
	v.add_child(bar)
	fit.call()
	var pid: String = str(it.get("property_id", ""))
	b.pressed.connect(func() -> void:
		UiFx.tick()
		if not pid.is_empty():
			business_requested.emit(pid)
			return
		var box: AABB = _focus_box(it, rec)
		if box.size != Vector3.ZERO:
			focus_requested.emit(box))
	return b


func _focus_box(it: Dictionary, rec: BuildingRecord) -> AABB:
	if rec != null:
		var r: Rect2 = PolygonUtils.bounds(rec.outer)
		return AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, rec.height, r.size.y))
	var ch: Variant = it.get("chunk")
	if ch is Array and (ch as Array).size() == 2 and map_manager != null:
		var size: float = map_manager.streamer.chunk_size
		var c: Vector2 = ChunkCoord.center(Vector2i(int(ch[0]), int(ch[1])), size)
		return AABB(Vector3(c.x - size * 0.25, 0.0, c.y - size * 0.25), Vector3(size * 0.5, 20.0, size * 0.5))
	return AABB()
