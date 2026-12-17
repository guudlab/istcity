class_name PartnershipPage
extends UiPage
## "Ortaklık" screen (architecture §21.9) for a building the player has shares in or is invited
## to, but does not manage: the player's part ("Payın %20 · +23/sa"), their pending share with
## "Topla" (collects the whole building, each holder gets their part), "Haritada göster" and the
## "Ortaklar" card (cap table, "Hisseni sat", an invitation's "Kabul et" / "Reddet"). Data from
## GET /v1/me/partnerships and GET /v1/properties/{id}/partners.

## Emitted when the player wants to see the building on the map: region, chunk, building id.
signal show_on_map(region: String, chunk: Vector2i, building_id: String)

var service: PartnershipService
var wallet: WalletService
## The building shown (set by [method show_property]).
var property_id: String = ""
## The player's row from GET /v1/me/partnerships, or {} (invitation only).
var row: Dictionary = {}
var busy: bool = false

var _headline: Label
var _pending: Label
var _collect: Button
var _map: Button
var _store: PanelContainer
var _note: Label
var _card: PartnersCard


func _init() -> void:
	page_id = "partnership"
	title = "Ortaklık"
	has_back = true


## Opens the screen for [param pid] (call before navigating to the page).
func show_property(pid: String) -> void:
	if pid != property_id:
		row = {}
		if _card != null:
			_card.reset()
	property_id = pid


func build() -> void:
	_store = PanelContainer.new()
	_store.name = "Store"
	var sb := UiTheme.box(UiTheme.NAVY, UiTheme.RADIUS_M)
	sb.set_content_margin_all(UiTheme.SPACE_L)
	_store.add_theme_stylebox_override("panel", sb)
	body.add_child(_store)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_store.add_child(h)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	_headline = UiKit.text("", UiTheme.FONT_CAPTION + 2, Color(1, 1, 1, 0.8))
	_headline.name = "Headline"
	v.add_child(_headline)
	_pending = UiKit.text("", UiTheme.FONT_LARGE, Color.WHITE, true)
	_pending.name = "Pending"
	v.add_child(_pending)
	_collect = Button.new()
	_collect.name = "Collect"
	_collect.text = "Topla"
	_collect.custom_minimum_size = Vector2(170, 96)
	_collect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UiTheme.style_button(_collect, "secondary", UiTheme.FONT_CALLOUT)
	for st in ["normal", "hover", "focus"]:
		_collect.add_theme_stylebox_override(st, UiTheme.box(BusinessPage.GOLD, UiTheme.RADIUS_M))
	_collect.add_theme_stylebox_override("pressed", UiTheme.box(BusinessPage.GOLD_DARK, UiTheme.RADIUS_M))
	_collect.add_theme_stylebox_override("disabled", UiTheme.box(Color(1, 1, 1, 0.18), UiTheme.RADIUS_M))
	_collect.pressed.connect(_on_collect)
	UiFx.attach_press(_collect)
	h.add_child(_collect)
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var group := UiKit.group_card()
	group.name = "Partners"
	body.add_child(group)
	_card = PartnersCard.new()
	_card.service = service
	_card.wallet = wallet
	_card.written.connect(func(_r: Dictionary) -> void: _reload_row())
	UiKit.rows_of(group).add_child(_card)
	_map = Button.new()
	_map.name = "ShowOnMap"
	_map.text = "Haritada göster"
	UiTheme.style_button(_map, "ghost", UiTheme.FONT_BODY)
	_map.pressed.connect(func() -> void:
		var ch: Variant = row.get("chunk")
		if ch is Array and row.get("building_id") != null:
			show_on_map.emit(str(row.get("region", "")), Vector2i(int(ch[0]), int(ch[1])), str(row["building_id"])))
	body.add_child(_map)


func refresh() -> void:
	if service == null or property_id.is_empty():
		UiFx.show_text(_note, "Ortaklık için sunucu bağlantısı gerekli.")
		_store.visible = false
		_card.visible = false
		_map.visible = false
		return
	UiFx.show_text(_note, "")
	await _reload_row()
	await _card.load_property(property_id)


func _reload_row() -> void:
	var pid: String = property_id
	var r: Dictionary = await service.mine()
	if pid != property_id:
		return
	show_mine(r)


## Renders a GET /v1/me/partnerships answer for the shown building (also used by tests).
func show_mine(r: Dictionary) -> void:
	row = {}
	var invite: Dictionary = {}
	if str(r.get("result", "ok")) == "ok":
		for p: Variant in r.get("partnerships", []):
			if str((p as Dictionary).get("property_id", "")) == property_id:
				row = p
		for i: Variant in r.get("invitations", []):
			if str((i as Dictionary).get("property_id", "")) == property_id:
				invite = i
	else:
		UiFx.show_text(_note, PartnershipService.message_for(r))
	var head: String = str(row.get("title", invite.get("title", "Ortaklık")))
	set_title(head)
	_store.visible = not row.is_empty()
	_map.visible = row.get("chunk") is Array
	if row.is_empty():
		if not invite.is_empty():
			UiFx.show_text(_note, PartnershipView.invitation_line(invite) + ". Kabul edersen gelirden hissen kadar pay alırsın.")
		return
	_headline.text = PartnershipView.share_headline(int(row.get("units", 0)), int(row.get("income_per_hour", 0)))
	_pending.text = "%s Akçe" % PropertyInfo.group_thousands(int(row.get("pending", 0)))
	_collect.disabled = busy or int(row.get("pending", 0)) <= 0
	var m: Dictionary = row.get("manager") if row.get("manager") is Dictionary else {}
	UiFx.show_text(_note, "Yönetici %s. Topla'ya bastığında bütün binanın kasası toplanır, herkes hissesi kadar alır." % str(m.get("name", "Oyuncu")))


## Header title (pages build their title label once).
func set_title(t: String) -> void:
	title = t
	if _title_label != null:
		_title_label.text = t


func _on_collect() -> void:
	if service == null or busy:
		return
	busy = true
	_collect.disabled = true
	UiFx.tick()
	var r: Dictionary = await service.collect(property_id)
	busy = false
	if str(r["result"]) == "ok":
		UiFx.show_text(_note, "+%s Akçe toplandı" % PropertyInfo.group_thousands(int(r.get("collected", 0))))
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
	else:
		UiFx.show_text(_note, PartnershipService.message_for(r))
	await _reload_row()
