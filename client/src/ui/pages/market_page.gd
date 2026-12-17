class_name MarketPage
extends UiPage
## "Pazar" (all-screens mockup, architecture §18.5): player listings (sorted by newest,
## price or income) with two-tap "Satın al", the best-yield game buildings still for sale
## ("Şehirden", tap to see one on the map) and a link to the player's offers. Selling and
## buying settle on the server (5 % fee, the business moves with the building).

## Emitted when the player wants to see a building on the map: region, chunk, building id.
signal show_on_map(region: String, chunk: Vector2i, building_id: String)

const SORTS: Array = ["new", "price", "income"]

var social: SocialService
## Phase 8 (§21.9): the "Ortaklık" tab (share listings); null offline.
var partnership: PartnershipService
var wallet: WalletService
var sort: String = "new"
var tab: int = 0

var _list: VBoxContainer
var _note: Label
var _sorts: Control
var _data: Dictionary = {}
var _shares: Dictionary = {}
var _confirming: String = ""


func _init() -> void:
	page_id = "market"
	title = "Pazar"


func build() -> void:
	header_right.add_child(header_button("money_safe", "Teklifler", func() -> void: navigate.emit("offers")))
	body.add_child(UiKit.segmented(["Oyuncular", "Şehirden", "Ortaklık"], func(i: int) -> void:
		tab = i
		_confirming = ""
		_sorts.visible = i == 0
		if i == 2:
			show_shares(_shares) if not _shares.is_empty() else _load_shares()
		else:
			UiFx.show_text(_note, "")
		_render()))
	_sorts = UiKit.segmented(["Yeni", "Ucuz", "Gelirli"], func(i: int) -> void:
		sort = str(SORTS[i])
		refresh())
	_sorts.name = "Sorts"
	body.add_child(_sorts)
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var card := UiKit.group_card()
	card.name = "Listings"
	body.add_child(card)
	_list = UiKit.rows_of(card)


func refresh() -> void:
	_confirming = ""
	if social == null:
		_data = {}
		UiFx.show_text(_note, "Pazar için sunucu bağlantısı gerekli.")
		_render()
		return
	UiFx.show_text(_note, "")
	UiKit.show_skeleton(_list, 4)
	if tab == 2:
		await _load_shares()
		return
	show_market(await social.market(sort))


func _load_shares() -> void:
	if partnership == null:
		return
	UiKit.show_skeleton(_list, 4)
	show_shares(await partnership.market())


## Renders a GET /v1/market?kind=shares answer (also used by tests).
func show_shares(r: Dictionary) -> void:
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, PartnershipService.message_for(r))
		_shares = {}
	else:
		_shares = r
		if tab == 2:
			UiFx.show_text(_note, "Hisse alan, binanın gelirinden payı kadar alır. Yönetici işletmeyi yönetir ve gelirin %10'unu önce alır.")
	_render()


## Renders a GET /v1/market answer (also used by tests).
func show_market(r: Dictionary) -> void:
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, SocialService.message_for(r))
		_data = {}
	else:
		UiFx.show_text(_note, "")
		_data = r
	_render()


func _render() -> void:
	UiPage.clear(_list)
	if tab == 2:
		_render_shares()
		return
	var items: Array = _data.get("listings" if tab == 0 else "city", [])
	if items.is_empty():
		if tab == 0:
			_list.add_child(UiKit.empty_state("store_01", "Henüz ilan yok",
				"Binanı satmak için işletme ekranında \"Pazara koy\". Satılık şehir binaları \"Şehirden\" sekmesinde.", "Şehirden",
				func() -> void:
					tab = 1
					_render()))
		else:
			_list.add_child(UiKit.empty_state("store_01", "Şehirden satılık yok", "Açık semtlerde satılık bina kalmadı."))
		return
	for k in items.size():
		if k > 0:
			_list.add_child(UiKit.hairline())
		_list.add_child(_listing_row(items[k]) if tab == 0 else _city_row(items[k]))


func _render_shares() -> void:
	var items: Array = _shares.get("listings", [])
	if items.is_empty():
		_list.add_child(UiKit.empty_state("user_group", "Henüz hisse ilanı yok",
			"Kendi binanın hisselerini işletme ekranındaki \"Ortaklar\" kartından satabilirsin."))
		return
	for k in items.size():
		if k > 0:
			_list.add_child(UiKit.hairline())
		_list.add_child(_share_row(items[k]))


func _share_row(l: Dictionary) -> Control:
	var row: Dictionary = PartnershipView.market_row(l)
	var id: String = str(l.get("listing_id", ""))
	var h := HBoxContainer.new()
	h.name = "Share_" + id.substr(0, 8)
	h.custom_minimum_size = Vector2(0, 100)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	var t := UiKit.text(str(row["title"]), UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(t)
	var line := UiKit.text(str(row["line"]), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(line)
	var b := Button.new()
	b.name = "Buy"
	b.custom_minimum_size = Vector2(200, 72)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var asking: bool = _confirming == "share:" + id
	if bool(row["mine"]):
		b.text = "Senin ilanın"
		b.disabled = true
		UiTheme.style_button(b, "ghost", UiTheme.FONT_BODY)
	else:
		b.text = "Onayla" if asking else str(row["price"])
		if not asking:
			b.icon = preload("res://assets/icons/ui/akce_coin.svg")
			b.add_theme_constant_override("icon_max_width", 30)
		UiTheme.style_button(b, "success" if asking else "primary", UiTheme.FONT_BODY)
		b.pressed.connect(func() -> void: _on_buy_share(id, int(l.get("price", 0))))
	h.add_child(b)
	return h


## First tap asks, second tap buys the shares at the listed price (the server checks it again).
func _on_buy_share(listing_id: String, price: int) -> void:
	if _confirming != "share:" + listing_id:
		_confirming = "share:" + listing_id
		_render()
		return
	_confirming = ""
	if partnership == null:
		return
	var r: Dictionary = await partnership.buy(listing_id, price)
	if str(r["result"]) == "ok":
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		show_shares(await partnership.market())
		UiFx.show_text(_note, "Hisse alındı! Bina Mülklerim → Ortaklıklarım'da.")
	else:
		UiFx.show_text(_note, PartnershipService.message_for(r))
		_render()


func _listing_row(l: Dictionary) -> Control:
	var row: Dictionary = SocialView.listing_row(l)
	var id: String = str(l.get("listing_id", ""))
	var h := HBoxContainer.new()
	h.name = "Listing_" + id.substr(0, 8)
	h.custom_minimum_size = Vector2(0, 100)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	var t := UiKit.text(str(row["title"]), UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(t)
	var line := UiKit.text(str(row["line"]), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	line.clip_text = true
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(line)
	var b := Button.new()
	b.name = "Buy"
	b.custom_minimum_size = Vector2(200, 72)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var asking: bool = _confirming == id
	if bool(row["mine"]):
		b.text = "Senin ilanın"
		b.disabled = true
		UiTheme.style_button(b, "ghost", UiTheme.FONT_BODY)
	else:
		b.text = "Onayla" if asking else str(row["price"])
		if not asking:
			b.icon = preload("res://assets/icons/ui/akce_coin.svg")
			b.add_theme_constant_override("icon_max_width", 30)
		UiTheme.style_button(b, "success" if asking else "primary", UiTheme.FONT_BODY)
		b.pressed.connect(func() -> void: _on_buy(id, int(l.get("price", 0))))
	h.add_child(b)
	return h


func _city_row(c: Dictionary) -> Control:
	var line: String = "%s · +%s/sa" % [str(c.get("mahalle", "İstanbul")) if c.get("mahalle") != null else "İstanbul",
		PropertyInfo.group_thousands(int(c.get("income_per_hour", 0)))]
	var b := UiKit.row(str(c.get("title", "Bina")), line, PropertyInfo.group_thousands(int(c.get("price", 0))), "building_03")
	b.name = "City_" + str(c.get("property_id", "")).substr(0, 8)
	var ch: Variant = c.get("chunk")
	if ch is Array and c.get("building_id") != null:
		b.pressed.connect(func() -> void:
			show_on_map.emit(str(c.get("region", "")), Vector2i(int(ch[0]), int(ch[1])), str(c["building_id"])))
	return b


## First tap asks, second tap buys at the listed price (the server checks it again).
func _on_buy(listing_id: String, price: int) -> void:
	if _confirming != listing_id:
		_confirming = listing_id
		_render()
		return
	_confirming = ""
	if social == null:
		return
	var r: Dictionary = await social.buy_listing(listing_id, price)
	if str(r["result"]) == "ok":
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		show_market(await social.market(sort))
		UiFx.show_text(_note, "Satın alındı! Bina ve işletmesi artık senin.")
	else:
		UiFx.show_text(_note, SocialService.message_for(r))
		_render()
