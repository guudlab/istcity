class_name BusinessPage
extends UiPage
## İşletme ekranı (final-game mockup, phone 2 "Sur Kahvesi"; architecture §17.7). The map stays
## visible above a white sheet: name and rate chip, the navy store card with "Topla", the event
## card ("Turist kafilesi geldi … Başla" → [EventPlay]) and "Geliştirmeler" with prices. Without
## a business it asks "Bu binada ne açacaksın?" with the types the building allows. Every number
## comes from the server (GET /v1/me/properties/{id}); spending needs two taps ("Onayla").

## Emitted with a camera box so the building is in view above the sheet.
signal focus_requested(box: AABB)

const GOLD := Color("ffc93c")
const GOLD_DARK := Color("f0b520")
const PINK := Color("fdecef")
const PINK_LINE := Color("f39aa8")
const MINT := Color("dff5f1")

var service: BusinessService
var wallet: WalletService
var map_manager: MapManager
## Overlay for events (added by main.gd); null in tests.
var event_play: EventPlay
## Clock for local ticking; tests replace it.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

## The building shown (set by [method show_property]).
var property_id: String = ""
## Last detail from the server, or null.
var detail: BusinessDetail
## Number of owned buildings for the "Mülklerim · n bina" pill (set by the caller).
var owned_count: int = 0
## Action waiting for its second tap ("level", an upgrade id, "open:<type>"), or "".
var confirming: String = ""
## True while a request is in flight.
var busy: bool = false

var _place_pill: Label
var _balance: Label
var _sheet: VBoxContainer
var _name: Label
var _rate: PanelContainer
var _sub: Label
var _store_caption: Label
var _store_amount: Label
var _store_bar: ProgressBar
var _store_footer: Label
var _collect: Button
var _event_card: PanelContainer
var _event_title: Label
var _event_text: Label
var _event_button: Button
var _section: Label
var _rows: VBoxContainer
var _message: Label
var _name_edit: LineEdit
var _picked_type: String = ""
## Name typed (or proposed) in the open flow.
var _name_value: String = ""
var _tick: float = 0.0
## Phase 6 (§18.5): "Pazara koy" / "İlanı kaldır"; null offline.
var social: SocialService
## Phone reminders (§20.5): the permission prompt follows the first opened business.
var phone: PhoneNotifications
## Active listing of this building ({listing_id, price}) or {}.
var listing: Dictionary = {}
var _market_box: VBoxContainer
var _market_edit: LineEdit
var _market_button: Button
var _market_note: Label
## Phase 8 (§21.9): the "Ortaklar" card; null service offline.
var partnership: PartnershipService
var _partners: PartnersCard


func _init() -> void:
	page_id = "business"
	title = ""
	has_back = true
	# The white sheet reaches down under the tab bar's rounded top: no map strip below it.
	fill_height = true
	tail_overlap = 40.0
	see_through = true


## Opens the screen for [param pid] (call before navigating to the page).
func show_property(pid: String, p_owned_count: int = 0) -> void:
	if pid != property_id:
		detail = null
		_picked_type = ""
		_name_value = ""
		if _partners != null:
			_partners.reset()
	property_id = pid
	owned_count = p_owned_count
	confirming = ""


func _ready() -> void:
	super._ready()
	# The map shows through above the sheet (mockup): no page background.
	(get_child(0) as ColorRect).color = Color(0, 0, 0, 0)


func _process(delta: float) -> void:
	if not visible or detail == null:
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = 1.0
		_refresh_store()


func build() -> void:
	var head: HBoxContainer = find_child("Header", true, false)
	_place_pill = UiKit.chip("Mülklerim", Color.WHITE, UiTheme.NAVY, UiTheme.FONT_BODY).get_node("Label")
	head.add_child(_place_pill.get_parent())
	head.move_child(_place_pill.get_parent(), 1)
	_balance = UiKit.chip("—", Color.WHITE, UiTheme.TEXT, UiTheme.FONT_BODY).get_node("Label")
	var coin := TextureRect.new()
	coin.texture = preload("res://assets/icons/ui/akce_coin.svg")
	coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	coin.custom_minimum_size = Vector2(34, 34)
	coin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var bal_row := HBoxContainer.new()
	bal_row.add_theme_constant_override("separation", 6)
	var bal_chip: PanelContainer = _balance.get_parent()
	bal_chip.remove_child(_balance)
	bal_row.add_child(coin)
	bal_row.add_child(_balance)
	bal_chip.add_child(bal_row)
	header_right.add_child(bal_chip)

	# Room for the building on the map, then the white sheet.
	var spacer := Control.new()
	spacer.name = "MapWindow"
	spacer.custom_minimum_size = Vector2(0, 360)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(spacer)
	var sheet := PanelContainer.new()
	sheet.name = "Sheet"
	var sb := UiTheme.with_shadow(UiTheme.box(Color.WHITE, UiTheme.RADIUS_L), 16, 0.12)
	sb.set_content_margin_all(UiTheme.SPACE_L)
	sb.content_margin_bottom = UiTheme.SPACE_L + tail_overlap
	sheet.add_theme_stylebox_override("panel", sb)
	sheet.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(sheet)
	_sheet = VBoxContainer.new()
	_sheet.add_theme_constant_override("separation", UiTheme.SPACE_M)
	sheet.add_child(_sheet)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_sheet.add_child(top)
	_name = UiKit.text("", UiTheme.FONT_LARGE, UiTheme.NAVY, true)
	_name.name = "Name"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(_name)
	_rate = UiKit.chip("", MINT, Color("13806f"), UiTheme.FONT_BODY)
	_rate.name = "Rate"
	top.add_child(_rate)
	_sub = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_sub.name = "Subtitle"
	_sub.clip_text = true
	_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sheet.add_child(_sub)

	_sheet.add_child(_build_store())
	_event_card = _build_event_card()
	_sheet.add_child(_event_card)
	_partners = PartnersCard.new()
	_partners.service = partnership
	_partners.wallet = wallet
	_partners.visible = false
	_partners.written.connect(func(_r: Dictionary) -> void:
		_sync_market()
		reload())
	_sheet.add_child(_partners)
	_message = UiKit.text("", UiTheme.FONT_BODY, UiTheme.CORAL, true)
	_message.name = "Message"
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	_sheet.add_child(_message)
	_section = UiKit.text("Geliştirmeler", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	_section.name = "Section"
	_sheet.add_child(_section)
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.add_theme_constant_override("separation", 0)
	_sheet.add_child(_rows)
	_market_box = VBoxContainer.new()
	_market_box.name = "MarketBox"
	_market_box.visible = false
	_market_box.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_sheet.add_child(_market_box)
	_market_box.add_child(UiKit.text("Pazar", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true))
	var mh := HBoxContainer.new()
	mh.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_market_box.add_child(mh)
	_market_edit = LineEdit.new()
	_market_edit.name = "ListPrice"
	_market_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_market_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_market_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	mh.add_child(_market_edit)
	_market_button = Button.new()
	_market_button.name = "ListButton"
	UiTheme.style_button(_market_button, "primary", UiTheme.FONT_BODY)
	_market_button.pressed.connect(_on_list)
	mh.add_child(_market_button)
	_market_note = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_market_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_market_box.add_child(_market_note)
	if wallet != null:
		wallet.changed.connect(func(_w: WalletState) -> void: _refresh_balance())


func refresh() -> void:
	_refresh_balance()
	_place_pill.text = "Mülklerim · %d bina" % owned_count if owned_count > 0 else "Mülklerim"
	if service == null or property_id.is_empty():
		_show_error("Sunucuya bağlı değil.")
		return
	if detail == null:
		_name.text = ""
		_sub.text = ""
		_section.visible = false
		UiPage.clear(_rows)
		_rows.add_child(UiKit.skeleton(2, "line"))
	busy = true
	if service.catalog == null:
		await service.load_catalog()
	var d: BusinessDetail = await service.detail(property_id)
	busy = false
	if d == null:
		_show_error("Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.")
		return
	detail = d
	_render()
	_focus_building()
	_load_listing()
	_load_partners()


## Re-reads the detail after a write (keeps the current one on failure).
func reload() -> void:
	var d: BusinessDetail = await service.detail(property_id) if service != null else null
	if d != null:
		detail = d
	_render()


func _show_error(t: String) -> void:
	_name.text = "İşletme"
	_sub.text = ""
	_set_message(t)
	_event_card.visible = false
	_section.visible = false
	UiPage.clear(_rows)


func _render() -> void:
	var d := detail
	var cat: BusinessCatalog = service.catalog if service != null else null
	_name.text = BusinessView.title(d)
	(_rate.get_node("Label") as Label).text = BusinessView.rate_chip(d)
	_sub.text = BusinessView.subtitle(d, cat)
	_refresh_store()
	var ev: Dictionary = BusinessView.event_card(d, cat)
	_event_card.visible = bool(ev.get("visible", false))
	if _event_card.visible:
		_event_title.text = str(ev["title"])
		_event_text.text = str(ev["text"])
		_event_button.text = str(ev["button"])
		_event_button.visible = not str(ev["button"]).is_empty()
		_event_button.disabled = not bool(ev["enabled"]) or busy
	UiPage.clear(_rows)
	if d.has_business():
		_section.text = "Geliştirmeler"
		_section.visible = true
		var rows: Array[Dictionary] = BusinessView.upgrade_rows(d, cat, _balance_value())
		for k in rows.size():
			if k > 0:
				_rows.add_child(UiKit.hairline())
			_rows.add_child(_upgrade_row(rows[k]))
	else:
		_build_open_flow(d, cat)


func _refresh_store() -> void:
	if detail == null:
		return
	var now: float = clock.call()
	_store_caption.text = BusinessView.store_caption(detail, now)
	_store_amount.text = "%s Akçe" % PropertyInfo.group_thousands(detail.pending_at(now))
	_store_bar.value = detail.store_fill(now)
	_store_footer.text = BusinessView.store_footer(detail, now)
	_collect.disabled = busy or detail.pending_at(now) <= 0


func _refresh_balance() -> void:
	var w: WalletState = wallet.state if wallet != null else null
	_balance.text = PropertyInfo.group_thousands(w.balance) if w != null else "—"


func _balance_value() -> int:
	return wallet.state.balance if wallet != null and wallet.state != null else -1


func _set_message(t: String, good: bool = false) -> void:
	UiFx.show_text(_message, t)
	_message.visible = not t.is_empty()
	_message.add_theme_color_override("font_color", UiTheme.SUCCESS if good else UiTheme.CORAL)


# ---------------------------------------------------------------- store card

func _build_store() -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "Store"
	var sb := UiTheme.box(UiTheme.NAVY, UiTheme.RADIUS_M)
	sb.set_content_margin_all(UiTheme.SPACE_L)
	card.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	card.add_child(h)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 4)
	h.add_child(v)
	_store_caption = UiKit.text("", UiTheme.FONT_CAPTION + 2, Color(1, 1, 1, 0.8))
	v.add_child(_store_caption)
	_store_amount = UiKit.text("", UiTheme.FONT_LARGE + 4, Color.WHITE, true)
	_store_amount.name = "Amount"
	v.add_child(_store_amount)
	_store_bar = ProgressBar.new()
	_store_bar.show_percentage = false
	_store_bar.max_value = 1.0
	_store_bar.custom_minimum_size = Vector2(0, 10)
	_store_bar.add_theme_stylebox_override("background", UiTheme.box(Color(1, 1, 1, 0.18), 5))
	_store_bar.add_theme_stylebox_override("fill", UiTheme.box(GOLD, 5))
	v.add_child(_store_bar)
	_store_footer = UiKit.text("", UiTheme.FONT_CAPTION, Color(1, 1, 1, 0.75))
	_store_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_store_footer)
	_collect = Button.new()
	_collect.name = "Collect"
	_collect.text = "Topla"
	_collect.custom_minimum_size = Vector2(170, 96)
	_collect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UiTheme.style_button(_collect, "secondary", UiTheme.FONT_CALLOUT)
	_collect.add_theme_font_override("font", UiTheme.bold_font())
	for st in ["normal", "hover", "focus"]:
		_collect.add_theme_stylebox_override(st, UiTheme.box(GOLD, UiTheme.RADIUS_M))
	_collect.add_theme_stylebox_override("pressed", UiTheme.box(GOLD_DARK, UiTheme.RADIUS_M))
	_collect.add_theme_stylebox_override("disabled", UiTheme.box(Color(1, 1, 1, 0.18), UiTheme.RADIUS_M))
	_collect.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.6))
	_collect.pressed.connect(_on_collect)
	UiFx.attach_press(_collect)
	h.add_child(_collect)
	return card


func _on_collect() -> void:
	if detail == null or service == null or busy:
		return
	busy = true
	_collect.disabled = true
	UiFx.tick()
	var r: Dictionary = await service.collect_one(property_id)
	busy = false
	if str(r["result"]) == "ok":
		var amount: int = int(r.get("collected", 0))
		_set_message("+%s Akçe toplandı" % PropertyInfo.group_thousands(amount) if amount > 0 else "", true)
		if wallet != null:
			wallet.apply_balance(int(r.get("balance", 0)))
	else:
		_set_message(BusinessService.message_for(r))
	await reload()


# ---------------------------------------------------------------- event card

func _build_event_card() -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "Event"
	var sb := UiTheme.box(PINK, UiTheme.RADIUS_M)
	sb.border_color = PINK_LINE
	sb.set_border_width_all(2)
	sb.set_content_margin_all(UiTheme.SPACE_M)
	card.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	card.add_child(h)
	h.add_child(UiKit.icon_tile("clock_01", Color.WHITE, UiTheme.CORAL, 80))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 2)
	h.add_child(v)
	_event_title = UiKit.text("", UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)
	v.add_child(_event_title)
	_event_text = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_event_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_event_text)
	_event_button = Button.new()
	_event_button.name = "EventButton"
	_event_button.custom_minimum_size = Vector2(150, UiTheme.TOUCH_MIN)
	_event_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UiTheme.style_button(_event_button, "primary", UiTheme.FONT_BODY + 2)
	for st in ["normal", "hover", "focus"]:
		_event_button.add_theme_stylebox_override(st, UiTheme.box(Color("e8557a"), UiTheme.RADIUS_M))
	_event_button.add_theme_stylebox_override("pressed", UiTheme.box(Color("cf3f63"), UiTheme.RADIUS_M))
	_event_button.add_theme_font_override("font", UiTheme.bold_font())
	_event_button.pressed.connect(_on_event)
	UiFx.attach_press(_event_button)
	h.add_child(_event_button)
	return card


func _on_event() -> void:
	if detail == null or service == null or busy or detail.event.is_empty():
		return
	var eid: String = str(detail.event.get("event_id", ""))
	busy = true
	_event_button.disabled = true
	var r: Dictionary = await service.start_event(eid)
	busy = false
	if str(r["result"]) != "ok":
		_set_message(BusinessService.message_for(r))
		await reload()
		return
	_set_message("")
	if event_play == null:
		return
	var cat: BusinessCatalog = service.catalog
	var ev: Dictionary = cat.event_of(str(detail.business.get("type", ""))) if cat != null else {}
	event_play.play(eid, int(r.get("tasks", 3)), float(r.get("window_s", 120)), float(r.get("min_s", 12)),
		str(ev.get("title", "Etkinlik")), str(ev.get("task", "sipariş")), BusinessView.event_reward(detail, cat) if cat != null else 0)
	var res: Dictionary = await event_play.finished
	if str(res.get("result", "")) == "ok":
		_set_message("Etkinlik tamam! +%s Akçe" % PropertyInfo.group_thousands(int(res.get("reward", 0))), true)
		if wallet != null:
			wallet.apply_balance(int(res.get("balance", 0)))
	elif str(res.get("result", "")) != "cancelled":
		_set_message(BusinessService.message_for(res))
	await reload()


# ---------------------------------------------------------------- upgrades

func _upgrade_row(r: Dictionary) -> Control:
	var h := HBoxContainer.new()
	h.name = "Upgrade_" + str(r["id"])
	h.custom_minimum_size = Vector2(0, 108)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	h.add_child(UiKit.icon_tile(str(r["icon"]), Color("13806f"), MINT, 76))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	h.add_child(v)
	var n := UiKit.text(str(r["name"]), UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)
	n.clip_text = true
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(n)
	var l := UiKit.text(str(r["line"]), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(l)
	var state: String = str(r["state"])
	var id: String = str(r["id"])
	if state in ["bought", "max"]:
		h.add_child(UiKit.chip("Alındı" if state == "bought" else "Tamam", Color("dcf3e4"), Color("17733f"), UiTheme.FONT_CAPTION + 2))
		return h
	var b := Button.new()
	b.name = "Buy"
	b.custom_minimum_size = Vector2(200, 72)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var asking: bool = confirming == id
	b.text = "Onayla" if asking else PropertyInfo.group_thousands(int(r["cost"]))
	if not asking:
		b.icon = preload("res://assets/icons/ui/akce_coin.svg")
		b.add_theme_constant_override("icon_max_width", 30)
	UiTheme.style_button(b, "success" if asking else "primary", UiTheme.FONT_BODY)
	b.add_theme_font_override("font", UiTheme.bold_font())
	b.disabled = busy or state == "poor"
	b.tooltip_text = "Yetersiz bakiye" if state == "poor" else ""
	b.pressed.connect(func() -> void: _on_buy(id, int(r["cost"])))
	UiFx.attach_press(b)
	h.add_child(b)
	return h


## First tap asks ("Onayla"), second tap buys; the server checks the price again.
func _on_buy(id: String, cost: int) -> void:
	if busy or service == null:
		return
	if confirming != id:
		confirming = id
		_set_message("%s Akçe harcansın mı? Onaylamak için tekrar dokun." % PropertyInfo.group_thousands(cost))
		_render()
		return
	confirming = ""
	busy = true
	UiFx.tick()
	_render()
	var r: Dictionary = await service.buy_upgrade(property_id, id, cost)
	busy = false
	_after_write(r, "Seviye atlandı!" if id == "level" else "Geliştirme alındı!")


func _after_write(r: Dictionary, ok_text: String) -> void:
	if str(r["result"]) == "ok":
		var settled: int = int(r.get("settled", 0))
		_set_message(ok_text + (" Kasadaki %s Akçe cüzdanına geçti." % PropertyInfo.group_thousands(settled) if settled > 0 else ""), true)
		if wallet != null:
			wallet.apply_balance(int(r.get("balance", 0)))
		if detail != null:
			detail.apply_write(r, clock.call())
	else:
		_set_message(BusinessService.message_for(r))
	await reload()


# ---------------------------------------------------------------- open flow

func _build_open_flow(d: BusinessDetail, cat: BusinessCatalog) -> void:
	var cards: Array[Dictionary] = BusinessView.type_cards(d, cat)
	_section.text = "Bu binada ne açacaksın?"
	_section.visible = true
	if cards.is_empty():
		_rows.add_child(UiKit.text("Bu bina türüne işletme açılamaz. Kira kazandırmaya devam eder.", UiTheme.FONT_BODY, UiTheme.SUBTLE))
		return
	if _picked_type.is_empty() or not d.allowed_types.has(_picked_type):
		_picked_type = str(cards[0]["id"])
	var grid := GridContainer.new()
	grid.name = "Types"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTheme.SPACE_S)
	grid.add_theme_constant_override("v_separation", UiTheme.SPACE_S)
	_rows.add_child(grid)
	for c: Dictionary in cards:
		grid.add_child(_type_card(c))
	_rows.add_child(_spacer(UiTheme.SPACE_M))
	_rows.add_child(UiKit.text("İşletmenin adı", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE, true))
	_name_edit = LineEdit.new()
	_name_edit.name = "NameEdit"
	_name_edit.max_length = cat.name_max if cat != null else 24
	if _name_value.is_empty():
		_name_value = default_name_for(d, cat, _picked_type)
	_name_edit.text = _name_value
	_name_edit.text_changed.connect(func(t: String) -> void: _name_value = t)
	_name_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	_name_edit.add_theme_font_size_override("font_size", UiTheme.FONT_CALLOUT)
	_rows.add_child(_name_edit)
	_rows.add_child(_spacer(UiTheme.SPACE_M))
	var b := Button.new()
	b.name = "OpenBusiness"
	var asking: bool = confirming == "open:" + _picked_type
	b.text = ("Onayla: %s Akçe" if asking else "İşletmeyi aç · %s Akçe") % PropertyInfo.group_thousands(d.cost_open)
	UiTheme.style_button(b, "success" if asking else "primary", UiTheme.FONT_CALLOUT)
	b.add_theme_font_override("font", UiTheme.bold_font())
	var bal: int = _balance_value()
	b.disabled = busy or d.cost_open < 0 or (bal >= 0 and bal < d.cost_open)
	b.pressed.connect(_on_open)
	UiFx.attach_press(b)
	_rows.add_child(b)
	if bal >= 0 and bal < d.cost_open:
		_rows.add_child(UiKit.text("Yetersiz bakiye: %s Akçe gerekiyor." % PropertyInfo.group_thousands(d.cost_open), UiTheme.FONT_CAPTION + 2, UiTheme.CORAL))


func _type_card(c: Dictionary) -> Button:
	var id: String = str(c["id"])
	var on: bool = id == _picked_type
	var b := Button.new()
	b.name = "Type_" + id
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 168)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := UiTheme.box(MINT if on else Color.WHITE, UiTheme.RADIUS_M)
	sb.border_color = Color("21b0a4") if on else UiTheme.HAIRLINE
	sb.set_border_width_all(3 if on else 2)
	for st in ["normal", "hover", "focus", "pressed"]:
		b.add_theme_stylebox_override(st, sb)
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 4)
	b.add_child(v)
	var tile := UiKit.icon_tile(str(c["icon"]), Color.WHITE, Color("21b0a4") if on else UiTheme.NAVY, 64)
	tile.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(tile)
	var n := UiKit.text(str(c["name"]), UiTheme.FONT_BODY, UiTheme.NAVY, true)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(n)
	var l := UiKit.text(str(c["line"]), UiTheme.FONT_CAPTION, UiTheme.SUBTLE)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(l)
	b.pressed.connect(func() -> void:
		UiFx.tick()
		var cat: BusinessCatalog = service.catalog if service != null else null
		if detail != null and _name_value == default_name_for(detail, cat, _picked_type):
			_name_value = default_name_for(detail, cat, id)
		_picked_type = id
		confirming = ""
		_render())
	return b


func _on_open() -> void:
	if detail == null or service == null or busy or _picked_type.is_empty():
		return
	var key: String = "open:" + _picked_type
	if confirming != key:
		confirming = key
		_render()
		return
	confirming = ""
	busy = true
	UiFx.tick()
	var name_text: String = _name_edit.text if _name_edit != null else ""
	_render()
	var r: Dictionary = await service.open_business(property_id, _picked_type, name_text, detail.cost_open)
	busy = false
	var ok_text: String = "İşletme açıldı! İlk etkinlik seni bekliyor."
	if str(r["result"]) == "ok" and phone != null and phone.ask_permission_once():
		ok_text += " Hatırlatma göndermek için bildirim izni istiyoruz."
	_after_write(r, ok_text)


## Proposed name for [param type_id]: the server's default with the type swapped in
## ("Divanyolu Kafe" → "Divanyolu Lokanta"), or the type's name.
static func default_name_for(d: BusinessDetail, cat: BusinessCatalog, type_id: String) -> String:
	if cat == null:
		return d.default_name
	var name: String = cat.type_name(type_id)
	if d.default_name.is_empty() or d.allowed_types.is_empty():
		return name
	var first: String = cat.type_name(d.allowed_types[0])
	if d.default_name.ends_with(first):
		var out: String = d.default_name.left(d.default_name.length() - first.length()) + name
		return out if out.length() <= cat.name_max else name
	return name


static func _spacer(h: int) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## Flies the camera to the building so it shows above the sheet.
func _focus_building() -> void:
	if detail == null or map_manager == null:
		return
	var rec: BuildingRecord = map_manager.building_by_id(detail.building_id) if not detail.building_id.is_empty() else null
	if rec != null:
		var r: Rect2 = PolygonUtils.bounds(rec.outer)
		focus_requested.emit(AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, rec.height, r.size.y)))
	elif detail.has_chunk:
		var size: float = map_manager.streamer.chunk_size
		var c: Vector2 = ChunkCoord.center(detail.chunk, size)
		focus_requested.emit(AABB(Vector3(c.x - size * 0.25, 0.0, c.y - size * 0.25), Vector3(size * 0.5, 20.0, size * 0.5)))


func _load_listing() -> void:
	if social == null or property_id.is_empty():
		_market_box.visible = false
		return
	var pid: String = property_id
	var r: Dictionary = await social.public_property(pid)
	if pid != property_id or str(r.get("result", "")) != "ok":
		return
	show_listing(r.get("listing") if r.get("listing") is Dictionary else {})


## Shows the market row for [param l] (the active listing or {}); also used by tests.
func show_listing(l: Dictionary) -> void:
	listing = l
	_sync_market()
	if listing.is_empty():
		var suggest: int = int(round(float(detail.price_paid if detail != null else 0) * 1.2))
		if _market_edit.text.is_empty() or not _market_edit.editable:
			_market_edit.text = str(suggest)
		_market_edit.editable = true
		_market_button.text = "Pazara koy"
		UiFx.show_text(_market_note, "Fiyat ödediğinin %50'si ile 10 katı arası. Satışta %5 kesinti; işletme binayla birlikte gider.")
	else:
		_market_edit.text = PropertyInfo.group_thousands(int(listing.get("price", 0)))
		_market_edit.editable = false
		_market_button.text = "İlanı kaldır"
		UiFx.show_text(_market_note, "Pazarda: %s Akçe. Teklifler Profil → Teklifler'de." % PropertyInfo.group_thousands(int(listing.get("price", 0))))


## Loads the cap table into the "Ortaklar" card (§21.9).
func _load_partners() -> void:
	if partnership == null or property_id.is_empty():
		_partners.visible = false
		return
	await _partners.load_property(property_id)
	_sync_market()


## A building with partners cannot be sold whole (§21.5): the Pazar box hides.
func _sync_market() -> void:
	_market_box.visible = social != null and detail != null and not PartnershipView.has_partners(_partners.data)


## The "Ortaklar" card (for tests and main.gd).
func partners_card() -> PartnersCard:
	return _partners


func _on_list() -> void:
	if social == null or property_id.is_empty():
		return
	var price: int = 0 if not listing.is_empty() else int(_market_edit.text.replace(".", "").strip_edges())
	_market_button.disabled = true
	var r: Dictionary = await social.set_listing(property_id, price)
	_market_button.disabled = false
	if str(r["result"]) == "ok":
		show_listing(r.get("listing") if r.get("listing") is Dictionary else {})
	else:
		UiFx.show_text(_market_note, SocialService.message_for(r))
