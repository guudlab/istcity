class_name PartnersCard
extends VBoxContainer
## "Ortaklar" card (architecture §21.9), shared by the manager's business screen and the
## partner screen: the share bar, one row per holder (the manager sees "Geri al" per partner,
## two taps with the amount), the open listings (own: "İptal"; an invitation: "Kabul et" /
## "Reddet") and the "Hisse sat" form (units stepper, price per share with its bounds,
## "Pazara koy" or "Davet et" with a player name). Every write goes to the server through
## [PartnershipService]; the card then reloads the cap table.

## Emitted after a successful write with the server answer (pages re-read their data).
signal written(r: Dictionary)

var service: PartnershipService
var wallet: WalletService
var property_id: String = ""
## Last GET /v1/properties/{id}/partners answer ({} before the first).
var data: Dictionary = {}
## Action waiting for its second tap ("buyout:<user>", "buy:<listing>"), or "".
var confirming: String = ""
var busy: bool = false
## Units chosen in the sell form.
var units: int = 1

var _bar: ShareBar
var _rows: VBoxContainer
var _note: Label
var _sell_box: VBoxContainer
var _units_label: Label
var _price_edit: LineEdit
var _name_edit: LineEdit
var _hint: Label
var _form_open: bool = false


func _init() -> void:
	name = "PartnersCard"
	add_theme_constant_override("separation", UiTheme.SPACE_S)
	var head := HBoxContainer.new()
	add_child(head)
	var t := UiKit.text("Ortaklar", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	_bar = ShareBar.new()
	_bar.name = "ShareBar"
	add_child(_bar)
	_rows = VBoxContainer.new()
	_rows.name = "Holders"
	_rows.add_theme_constant_override("separation", 0)
	add_child(_rows)
	_note = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_note)
	_sell_box = VBoxContainer.new()
	_sell_box.name = "Sell"
	_sell_box.add_theme_constant_override("separation", UiTheme.SPACE_S)
	add_child(_sell_box)


## Forgets the shown building (another one opens).
func reset() -> void:
	data = {}
	confirming = ""
	units = 1
	_form_open = false
	visible = false
	if _price_edit != null and is_instance_valid(_price_edit):
		_price_edit.text = ""
	UiFx.show_text(_note, "")


## Loads the cap table of [param pid] from the server.
func load_property(pid: String) -> void:
	property_id = pid
	if service == null:
		visible = false
		return
	var r: Dictionary = await service.partners(pid)
	if pid != property_id:
		return
	if str(r.get("result", "")) == "ok":
		show_data(r)
	else:
		visible = false


## Renders a cap table answer (also used by tests).
func show_data(d: Dictionary) -> void:
	data = d
	visible = true
	units = clampi(units, 1, maxi(1, PartnershipView.sellable(d)))
	_render()


func _render() -> void:
	_bar.set_cells(PartnershipView.bar_cells(data))
	_clear(_rows)
	var total: int = int(data.get("units", PartnershipView.UNITS))
	var mine: Dictionary = PartnershipView.me(data)
	var i_manage: bool = not mine.is_empty() and bool(mine["is_manager"])
	var k: int = 0
	for h: Dictionary in PartnershipView.holders(data):
		if k > 0:
			_rows.add_child(UiKit.hairline())
		_rows.add_child(_holder_row(h, total, i_manage))
		k += 1
	for l: Variant in data.get("listings", []) if data.get("listings") is Array else []:
		_rows.add_child(UiKit.hairline())
		_rows.add_child(_listing_row(l as Dictionary))
	_render_sell(mine)


func _holder_row(h: Dictionary, total: int, i_manage: bool) -> Control:
	var row := HBoxContainer.new()
	row.name = "Holder_" + str(h["user_id"]).substr(0, 8)
	row.custom_minimum_size = Vector2(0, 96)
	row.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var dot := UiKit.avatar(str(h["name"]).left(2).to_upper(), 64, h["color"])
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	row.add_child(v)
	v.add_child(_clip(UiKit.text(PartnershipView.holder_title(h), UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)))
	v.add_child(_clip(UiKit.text(PartnershipView.holder_line(h, total), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)))
	if i_manage and not bool(h["is_manager"]):
		var price: int = PartnershipView.buyout_price(data, h)
		var key: String = "buyout:" + str(h["user_id"])
		var asking: bool = confirming == key
		var b := _button("Onayla: %s" % PropertyInfo.group_thousands(price) if asking else "Geri al", "success" if asking else "ghost")
		b.name = "Buyout"
		b.pressed.connect(func() -> void: _on_buyout(h, price))
		row.add_child(b)
	return row


func _listing_row(l: Dictionary) -> Control:
	var id: String = str(l.get("listing_id", ""))
	var row := HBoxContainer.new()
	row.name = "Listing_" + id.substr(0, 8)
	row.custom_minimum_size = Vector2(0, 88)
	row.add_theme_constant_override("separation", UiTheme.SPACE_S)
	var tile := UiKit.icon_tile("store_01" if l.get("invitee") == null else "mail_01", UiTheme.NAVY, Color("e9eef7"), 56)
	tile.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tile)
	var t := _clip(UiKit.text(PartnershipView.listing_line(l), UiTheme.FONT_CAPTION + 2, UiTheme.TEXT, true))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(t)
	if bool(l.get("is_mine", false)):
		var c := _button("İptal", "ghost")
		c.name = "Cancel"
		c.pressed.connect(func() -> void: _on_close(id, "cancel"))
		row.add_child(c)
	elif l.get("invitee") is Dictionary:
		var key: String = "buy:" + id
		var asking: bool = confirming == key
		var a := _button("Onayla: %s" % PropertyInfo.group_thousands(int(l.get("price", 0))) if asking else "Kabul et", "success" if asking else "primary")
		a.name = "Accept"
		a.pressed.connect(func() -> void: _on_buy(id, int(l.get("price", 0))))
		row.add_child(a)
		var d := _button("Reddet", "ghost")
		d.name = "Decline"
		d.pressed.connect(func() -> void: _on_close(id, "decline"))
		row.add_child(d)
	return row


func _render_sell(mine: Dictionary) -> void:
	_clear(_sell_box)
	var can: int = PartnershipView.sellable(data)
	if mine.is_empty():
		_sell_box.visible = false
		return
	_sell_box.visible = true
	if can <= 0:
		_sell_box.add_child(_wrap(UiKit.text("Yönetici en az 5 hisse tutar; satılacak hissen kalmadı." if bool(mine["is_manager"])
			else "Bütün hissen ilanda.", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)))
		return
	if not _form_open:
		var open := _button("Hisse sat" if bool(mine["is_manager"]) else "Hisseni sat", "primary")
		open.name = "OpenSell"
		open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		open.pressed.connect(func() -> void:
			_form_open = true
			_render())
		_sell_box.add_child(open)
		return
	# Units stepper.
	var st := HBoxContainer.new()
	st.name = "Units"
	st.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_sell_box.add_child(st)
	var cap := UiKit.text("Hisse", UiTheme.FONT_BODY, UiTheme.NAVY, true)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st.add_child(cap)
	var minus := _button("−", "ghost")
	minus.name = "Minus"
	minus.custom_minimum_size.x = UiTheme.TOUCH_MIN
	minus.disabled = units <= 1
	minus.pressed.connect(func() -> void: _step(-1))
	st.add_child(minus)
	_units_label = UiKit.text("%d (%s)" % [units, PartnershipView.percent(units, int(data.get("units", 10)))], UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	_units_label.name = "UnitsLabel"
	_units_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_units_label.custom_minimum_size.x = 120
	st.add_child(_units_label)
	var plus := _button("+", "ghost")
	plus.name = "Plus"
	plus.custom_minimum_size.x = UiTheme.TOUCH_MIN
	plus.disabled = units >= can
	plus.pressed.connect(func() -> void: _step(1))
	st.add_child(plus)
	# Price per share.
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_sell_box.add_child(ph)
	var pc := UiKit.text("Hisse başı", UiTheme.FONT_BODY, UiTheme.NAVY, true)
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ph.add_child(pc)
	var keep_price: String = _price_edit.text if _price_edit != null and is_instance_valid(_price_edit) else ""
	_price_edit = LineEdit.new()
	_price_edit.name = "UnitPrice"
	_price_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_price_edit.custom_minimum_size = Vector2(240, UiTheme.TOUCH_MIN)
	_price_edit.text = keep_price if not keep_price.is_empty() else str(PartnershipView.default_price(data))
	ph.add_child(_price_edit)
	_hint = _wrap(UiKit.text(PartnershipView.price_hint(data) + ". Satışta %5 kesinti.", UiTheme.FONT_CAPTION, UiTheme.SUBTLE))
	_hint.name = "Hint"
	_sell_box.add_child(_hint)
	var keep_name: String = _name_edit.text if _name_edit != null and is_instance_valid(_name_edit) else ""
	_name_edit = LineEdit.new()
	_name_edit.name = "Invitee"
	_name_edit.placeholder_text = "Oyuncu adı (davet için)"
	_name_edit.max_length = 20
	_name_edit.text = keep_name
	_name_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	_sell_box.add_child(_name_edit)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_sell_box.add_child(bh)
	var pub := _button("Pazara koy", "primary")
	pub.name = "ListShares"
	pub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pub.pressed.connect(func() -> void: _on_sell(false))
	bh.add_child(pub)
	var inv := _button("Davet et", "secondary")
	inv.name = "Invite"
	inv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inv.pressed.connect(func() -> void: _on_sell(true))
	bh.add_child(inv)


func _step(d: int) -> void:
	units = clampi(units + d, 1, maxi(1, PartnershipView.sellable(data)))
	_render()


func _on_sell(invite: bool) -> void:
	if service == null or busy:
		return
	var price: int = PartnershipView.parse_price(_price_edit.text if _price_edit != null else "")
	var who: String = _name_edit.text.strip_edges() if _name_edit != null else ""
	if invite and who.length() < 3:
		_say("Davet için oyuncunun adını yaz.")
		return
	busy = true
	var r: Dictionary = await service.sell(property_id, units, price, who if invite else "")
	busy = false
	if str(r["result"]) == "ok":
		_form_open = false
		if _name_edit != null:
			_name_edit.text = ""
		_say(("%s davet edildi. 48 saat içinde kabul edebilir." % who) if invite else "Hisse pazarda. 7 gün açık kalır.", true)
		_after(r)
	elif str(r["result"]) == "not_found" and invite:
		_say("\"%s\" adında bir oyuncu yok." % who)
	else:
		_say(PartnershipService.message_for(r))


func _on_close(listing_id: String, action: String) -> void:
	if service == null or busy:
		return
	busy = true
	var r: Dictionary = await service.close(listing_id, action)
	busy = false
	if str(r["result"]) == "ok":
		_say("İlan kaldırıldı." if action == "cancel" else "Davet reddedildi.", true)
		_after(r)
	else:
		_say(PartnershipService.message_for(r))


func _on_buy(listing_id: String, price: int) -> void:
	if service == null or busy:
		return
	var key: String = "buy:" + listing_id
	if confirming != key:
		confirming = key
		_say("%s Akçe ödensin mi? Onaylamak için tekrar dokun." % PropertyInfo.group_thousands(price))
		_render()
		return
	confirming = ""
	busy = true
	var r: Dictionary = await service.buy(listing_id, price)
	busy = false
	if str(r["result"]) == "ok":
		_say("Artık bu binanın ortağısın! Gelirin her toplamada hissene göre bölünür.", true)
		_after(r)
	else:
		_say(PartnershipService.message_for(r))
		_render()


func _on_buyout(h: Dictionary, price: int) -> void:
	if service == null or busy:
		return
	var key: String = "buyout:" + str(h["user_id"])
	if confirming != key:
		confirming = key
		_say("%s Akçe ödeyip %s'in %d hissesini geri alacaksın. Onaylamak için tekrar dokun." % [PropertyInfo.group_thousands(price), str(h["name"]), int(h["units"])])
		_render()
		return
	confirming = ""
	busy = true
	var r: Dictionary = await service.buyout(property_id, str(h["user_id"]), price)
	busy = false
	if str(r["result"]) == "ok":
		_say("Hisse geri alındı.", true)
		_after(r)
	else:
		_say(PartnershipService.message_for(r))
		_render()


func _after(r: Dictionary) -> void:
	if wallet != null and r.has("balance"):
		wallet.apply_balance(int(r["balance"]))
	written.emit(r)
	await load_property(property_id)


func _say(t: String, good: bool = false) -> void:
	UiFx.show_text(_note, t)
	_note.add_theme_color_override("font_color", UiTheme.SUCCESS if good else UiTheme.CORAL)


## Text of the last message (for tests).
func note_text() -> String:
	return _note.text


## Detaches and frees every child at once, so rebuilt rows keep their names.
static func _clear(c: Node) -> void:
	for n in c.get_children():
		c.remove_child(n)
		n.queue_free()


static func _button(t: String, style: String) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(150, 72)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UiTheme.style_button(b, style, UiTheme.FONT_BODY)
	UiFx.attach_press(b)
	return b


static func _clip(l: Label) -> Label:
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return l


static func _wrap(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l
