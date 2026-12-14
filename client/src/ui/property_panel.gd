class_name PropertyPanel
extends PanelContainer
## Bottom sheet showing the selected building (portrait layout, final mockup style).
##
## Shows only what [PropertyService] provides. With a server (Phase 4, §15.7) a for-sale
## building shows its price and hourly income, and "Satın al" asks for a second tap to
## confirm ("Onayla"), then lets [PurchaseService] ask the server; the panel shows the
## server's answer. Without a server the buy button stays disabled.
## Layout from Kaan's design (14 Dec 2026): name left and a status chip right, a meta
## line (kind • floors • m² • place), three cards (Fiyat, Tahmini gelir, Turistik
## bölge), then "Satın al" with the Akçe coin, "Teklif ver" ("Vazgeç" while
## confirming) and an icon-only focus button. Tapping the handle closes the sheet.
## Builds its own child controls so it needs no separate scene file.

const NAVY := UiTheme.NAVY
const GREY := UiTheme.SUBTLE
const TILE := UiTheme.FILL
## How far the sheet covers the tab bar's rounded top edge.
const NAV_OVERLAP: float = 40.0
const COIN := preload("res://assets/icons/ui/akce_coin.svg")
const FOCUS_ICON := preload("res://assets/icons/hugeicons/gps_01.svg")
## Chip colours: background, text.
const CHIP_COLORS: Dictionary = {
	"Satılık": [Color("fcefd2"), Color("8a5a00")],
	"Senin": [Color("dcf3e4"), Color("17733f")],
	"Sahipli": [Color("e6e9f0"), Color("3b4256")],
}
const OWNERSHIP_TEXT := "Sahiplik bilgisi yok: oyun sunucusu henüz bağlı değil."

@export var property_service: PropertyService
@export var selection: SelectionService
@export var camera: CameraController
## Moved above the sheet while it is open so the OSM credit stays visible.
@export var attribution: Control

## Emitted after the server confirmed a purchase of [param p].
signal bought(p: PropertyInfo)
## Emitted with the property id when the owner taps "İşletmem" (Phase 5, §17.7).
signal business_requested(property_id: String)

## Set by main.gd when a server is configured (Phase 4); null keeps buying disabled.
var purchases: PurchaseService
var wallet: WalletService
var lookup: BackendPropertyLookup
## Phase 6 (§18.10): owner card, like, offer and listing purchase for other players' buildings; null offline.
var social: SocialService
## Last public card of the shown building (GET /v1/properties/{id}/public), or {}.
var public_card: Dictionary = {}

## Optional "Satın almayı onayla" card (main.gd sets it); without it the second
## tap on "Onayla" confirms, as before.
var confirm_dialog: PurchaseConfirm:
	set(v):
		confirm_dialog = v
		if v != null:
			v.confirmed.connect(func() -> void:
				if confirming:
					_on_buy())
			v.cancelled.connect(func() -> void:
				if confirming:
					confirming = false
					_refresh_buttons())

var info: PropertyInfo = null
## True between the first "Satın al" tap and "Onayla" / "Vazgeç".
var confirming: bool = false
## True while the purchase request is in flight.
var buying: bool = false

var _title: Label
var _subtitle: Label
var _chip: Label
var _chip_box: PanelContainer
var _income: Label
var _tourist: Label
var _offer: Button
var _ownership: Label
var _price: Label
var _message: Label
var _source: Label
var _buy: Button
var _focus: Button
var _close: Button
var _cards: HBoxContainer
var _offer_box: HBoxContainer
var _offer_edit: LineEdit
var _offer_send: Button
## Height kept free at the bottom when the sheet is closed (the tab bar), so the
## OSM credit sits above it.
var base_lift: float = 0.0:
	set(v):
		base_lift = v
		# Overlap the bar's rounded top so sheet and bar read as one white surface.
		var dock: float = maxf(0.0, v - NAV_OVERLAP)
		offset_bottom = -dock
		offset_top = -dock
		if _sheet_style != null:
			_apply_insets()
		_place_attribution()
var _sheet_style: StyleBoxFlat
var _attr_bottom: float = 0.0
var _attr_top: float = 0.0


func _ready() -> void:
	add_to_group(MapInputBlockers.GROUP)
	_build()
	visible = false
	resized.connect(_place_attribution)
	if attribution != null:
		_attr_bottom = attribution.offset_bottom
		_attr_top = attribution.offset_top
	if property_service != null:
		property_service.property_ready.connect(show_info)
		property_service.property_cleared.connect(hide_panel)


## Fills the sheet with [param p] and shows it.
func show_info(p: PropertyInfo) -> void:
	if info != p:
		confirming = false
		_message.text = ""
		public_card = {}
		if _offer_box != null:
			_offer_box.visible = false
	info = p
	_title.text = p.title()
	_subtitle.text = p.meta_line()
	_set_chip(p.status_chip())
	_price.text = p.price_value()
	_income.text = p.income_value()
	_tourist.text = p.tourist_value()
	# Money cards only where the server knows a price or income (§15.7).
	_cards.visible = p.server_state == "ok" or p.landmark_dist_m >= 0.0
	# Without a server answer say why nothing can be bought; never invent ownership.
	var lines: PackedStringArray = []
	if p.server_state != "ok":
		lines.append(p.sale_line())
		if p.server_state == "none" and not p.ownership_available and not p.landmark:
			lines.append(OWNERSHIP_TEXT)
	var owner_line: String = public_line(public_card)
	if not owner_line.is_empty():
		lines.append(owner_line)
	_ownership.text = "\n".join(lines)
	_ownership.visible = not lines.is_empty()
	_source.text = "Kaynak: %s" % p.source_label
	_message.visible = not _message.text.is_empty()
	_refresh_buttons()
	var was_hidden: bool = not visible
	_collapse()
	visible = true
	if was_hidden:
		_slide_in.call_deferred()
	_place_attribution.call_deferred()
	if others_building(p) and public_card.is_empty() and social != null:
		_load_public(p)


## True when [param p] belongs to another player (Phase 6 actions apply).
static func others_building(p: PropertyInfo) -> bool:
	return p != null and p.owned and not p.owned_by_me and not p.property_id.is_empty()


## "Sahibi: Ayşe · Sv 3 · Sur Kahvesi (Sv 2) · 12 beğeni" from a public card; "" without one.
static func public_line(card: Dictionary) -> String:
	if card.is_empty() or not (card.get("owner") is Dictionary):
		return ""
	var o: Dictionary = card["owner"]
	var parts: PackedStringArray = ["Sahibi: %s · %s" % [str(o.get("name", "?")), SocialView.level_badge(int(o.get("level", 1)))]]
	var b: Variant = card.get("business")
	if b is Dictionary:
		parts.append("%s (Sv %d)" % [str((b as Dictionary).get("name", "")), int((b as Dictionary).get("level", 1))])
	parts.append("%d beğeni" % int(card.get("likes", 0)))
	return " · ".join(parts)


func _load_public(p: PropertyInfo) -> void:
	var r: Dictionary = await social.public_property(p.property_id)
	if p != info or str(r.get("result", "")) != "ok":
		return
	public_card = r
	show_info(p)


func _slide_in() -> void:
	if visible:
		_collapse()
		UiFx.slide_up(self)


## Shrinks the sheet back to its content: a Control grown by a long text never
## shrinks by itself, so the top offset is reset to the bottom one.
func _collapse() -> void:
	offset_top = offset_bottom


## Hides the sheet.
func hide_panel() -> void:
	info = null
	confirming = false
	if confirm_dialog != null:
		confirm_dialog.dismiss()
	_message.text = ""
	visible = false
	_place_attribution()


## "Teklif ver": cancels a pending confirm; offers between players come with trading
## (Phase 6), so until then it says so instead of pretending.
func _on_offer() -> void:
	if confirming:
		confirming = false
		_refresh_buttons()
		return
	if others_building(info) and social != null and not public_card.is_empty():
		var mine: Variant = public_card.get("my_offer")
		if mine is Dictionary:
			_set_message("Bu binaya %s Akçe teklifin var. Profil → Teklifler'den geri çekebilirsin." % PropertyInfo.group_thousands(int((mine as Dictionary).get("amount", 0))))
			return
		var b: Dictionary = public_card.get("offer_bounds", {})
		_offer_box.visible = not _offer_box.visible
		if _offer_box.visible:
			_offer_edit.text = str(int(b.get("min", 0)))
			_set_message("Teklif %s – %s Akçe olabilir. Akçe, sahibi karar verene kadar emanette durur (48 saat)." % [
				PropertyInfo.group_thousands(int(b.get("min", 0))), PropertyInfo.group_thousands(int(b.get("max", 0)))])
		_place_attribution.call_deferred()
		return
	if info != null and info.owned and not info.owned_by_me:
		_set_message("Teklif vermek için sunucuya bağlan.")
		return
	_set_message("Teklif, başka oyuncuların binaları için. Bu bina şehirden satılık: \"Satın al\".")


func _on_focus() -> void:
	if confirming:
		confirming = false
		_refresh_buttons()
	if camera != null and info != null:
		camera.focus_on_aabb(info.bounds)


## "Satın al" (first tap asks to confirm) and "Onayla" (second tap buys).
func _on_buy() -> void:
	if others_building(info) and social != null and not public_card.is_empty():
		await _on_others_buy()
		return
	if info != null and info.owned_by_me and not info.property_id.is_empty():
		UiFx.tick()
		business_requested.emit(info.property_id)
		return
	if info == null or purchases == null or buying or not info.can_buy():
		return
	if not confirming:
		confirming = true
		if confirm_dialog != null:
			var bal: int = wallet.state.balance if wallet != null and wallet.state != null else -1
			confirm_dialog.ask(info, bal)
		else:
			_set_message("%s Akçe ile satın alınsın mı?" % PropertyInfo.group_thousands(info.price))
		_refresh_buttons()
		return
	confirming = false
	buying = true
	UiFx.tick()
	_refresh_buttons()
	var p: PropertyInfo = info
	var r: Dictionary = await purchases.purchase(p.property_id, p.price)
	buying = false
	if p != info:
		return  # the player moved on; the server's answer still holds
	match str(r["result"]):
		"ok":
			p.mark_bought(int(r.get("income_per_hour", 0)))
			if wallet != null:
				wallet.apply_balance(int(r.get("balance", 0)))
			if lookup != null:
				lookup.forget(p)
			bought.emit(p)
		"price_changed":
			p.price = int(r.get("price", p.price))
		"already_owned":
			p.owned = true
			p.listing = "owned"
		"not_for_sale":
			p.listing = "not_for_sale"
	_set_message(PurchaseService.message_for(r))
	show_info(p)


## Another player's building: buy its listing (two taps) or like it.
func _on_others_buy() -> void:
	var p: PropertyInfo = info
	var l: Variant = public_card.get("listing")
	if l is Dictionary:
		if not confirming:
			confirming = true
			_set_message("%s Akçe ile ilandan satın alınsın mı?" % PropertyInfo.group_thousands(int((l as Dictionary).get("price", 0))))
			_refresh_buttons()
			return
		confirming = false
		buying = true
		_refresh_buttons()
		var r: Dictionary = await social.buy_listing(str((l as Dictionary)["listing_id"]), int((l as Dictionary)["price"]))
		buying = false
		if p != info:
			return
		if str(r["result"]) == "ok":
			p.mark_bought(p.income_per_hour)
			if wallet != null and r.has("balance"):
				wallet.apply_balance(int(r["balance"]))
			if lookup != null:
				lookup.forget(p)
			public_card = {}
			bought.emit(p)
			_set_message("Satın alındı! Bina ve işletmesi artık senin.")
		else:
			_set_message(SocialService.message_for(r))
		show_info(p)
		return
	if bool(public_card.get("liked_today", false)):
		return
	UiFx.tick()
	var lr: Dictionary = await social.like(p.property_id)
	if p != info:
		return
	if str(lr["result"]) == "ok":
		public_card["liked_today"] = true
		public_card["likes"] = int(lr.get("likes", int(public_card.get("likes", 0)) + 1))
		_set_message("Beğendin! Sahibine bahşiş gitti." if int(lr.get("tip", 0)) > 0 else "Beğendin!")
	else:
		_set_message(SocialService.message_for(lr))
	show_info(p)


func _on_send_offer() -> void:
	var p: PropertyInfo = info
	if p == null or social == null:
		return
	var amount: int = int(_offer_edit.text.replace(".", "").strip_edges())
	_offer_send.disabled = true
	var r: Dictionary = await social.make_offer(p.property_id, amount)
	_offer_send.disabled = false
	if p != info:
		return
	if str(r["result"]) == "ok":
		_offer_box.visible = false
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		public_card["my_offer"] = {"offer_id": r.get("offer_id"), "amount": amount}
		_set_message("Teklifin gönderildi: %s Akçe emanette. Sahibi 48 saat içinde karar verir." % PropertyInfo.group_thousands(amount))
	else:
		_set_message(SocialService.message_for(r))
	show_info(p)


func _set_message(text: String) -> void:
	_message.text = text
	_message.visible = not text.is_empty()


func _refresh_buttons() -> void:
	var p: PropertyInfo = info
	var can: bool = p != null and purchases != null and p.can_buy()
	var mine: bool = p != null and p.owned_by_me and not p.property_id.is_empty()
	var others: bool = others_building(p) and social != null and not public_card.is_empty()
	_buy.disabled = (not can and not mine and not others) or buying
	_buy.icon = COIN
	if others and not buying:
		var l: Variant = public_card.get("listing")
		_buy.icon = COIN if l is Dictionary else null
		if l is Dictionary:
			_buy.text = "Onayla" if confirming else PropertyInfo.group_thousands(int((l as Dictionary).get("price", 0)))
		else:
			var liked: bool = bool(public_card.get("liked_today", false))
			_buy.text = "Beğenildi" if liked else "Beğen"
			_buy.disabled = liked
		_offer.text = "Teklifin var" if public_card.get("my_offer") is Dictionary else "Teklif ver"
		_center_buy()
		return
	if buying:
		_buy.text = "Satın alınıyor…"
	elif confirming and can:
		_buy.text = "Onayla"
	elif mine:
		_buy.text = "İşletmem"
	elif p != null and p.owned_by_me:
		_buy.text = "Senin"
	else:
		_buy.text = "Satın al"
	_offer.text = "Vazgeç" if confirming and can else "Teklif ver"
	_center_buy()
	if not confirming and _message.text.ends_with("satın alınsın mı?"):
		_set_message("")


## Centres the coin and the label together (Button centres only the text).
func _center_buy() -> void:
	var font: Font = _buy.get_theme_font("font")
	var px: int = _buy.get_theme_font_size("font_size")
	var group: float = 40.0 + float(UiTheme.SPACE_S) + font.get_string_size(_buy.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var left: float = maxf(float(UiTheme.SPACE_M), (_buy.size.x - group) * 0.5)
	left = roundf(left)
	# Only touch the boxes when the margin really changes: a stylebox change resizes the button,
	# and resized calls this again (an endless loop in headless tests otherwise).
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:  # its own boxes (style_button)
		var sb := _buy.get_theme_stylebox(st) as StyleBoxFlat
		if sb != null and (absf(sb.content_margin_left - left) > 0.5 or sb.content_margin_right != float(UiTheme.SPACE_M)):
			sb.content_margin_left = left
			sb.content_margin_right = float(UiTheme.SPACE_M)


func _set_chip(text: String) -> void:
	_chip.text = text
	_chip_box.visible = not text.is_empty()
	var c: Array = CHIP_COLORS.get(text, [UiTheme.FILL, UiTheme.SUBTLE])
	var sb := _box(c[0], 18)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	_chip_box.add_theme_stylebox_override("panel", sb)
	_chip.add_theme_color_override("font_color", c[1])


func _on_close() -> void:
	if selection != null:
		selection.clear()
	else:
		hide_panel()


func _place_attribution() -> void:
	if attribution == null:
		return
	var lift: float = size.y + maxf(0.0, base_lift - NAV_OVERLAP) if visible else base_lift
	attribution.offset_bottom = _attr_bottom - lift
	attribution.offset_top = _attr_top - lift


func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	_sheet_style = UiTheme.sheet()
	add_theme_stylebox_override("panel", _sheet_style)
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	add_child(col)

	_close = Button.new()
	_close.name = "Close"
	_close.flat = true
	_close.focus_mode = Control.FOCUS_NONE
	_close.tooltip_text = "Kapat"
	_close.custom_minimum_size = Vector2(160, 28)
	_close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	for st in ["normal", "hover", "pressed", "focus"]:
		_close.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	_close.pressed.connect(_on_close)
	col.add_child(_close)
	var handle := Panel.new()
	handle.add_theme_stylebox_override("panel", _box(Color(0.12, 0.16, 0.27, 0.18), 4))
	handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	handle.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	handle.offset_left = -40
	handle.offset_right = 40
	handle.offset_top = -4
	handle.offset_bottom = 4
	_close.add_child(handle)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(head)
	_title = _label(UiTheme.FONT_LARGE, NAVY, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_chip_box = PanelContainer.new()
	_chip_box.name = "Status"
	_chip_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_chip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_chip_box)
	_chip = _label(UiTheme.FONT_BODY - 2, NAVY, true)
	_chip_box.add_child(_chip)

	_subtitle = _label(UiTheme.FONT_BODY, GREY)
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_subtitle)

	_cards = HBoxContainer.new()
	_cards.name = "Cards"
	_cards.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(_cards)
	_price = _stat(_cards, "Fiyat")
	_price.name = "Price"
	_income = _stat(_cards, "Tahmini gelir")
	_income.name = "Income"
	_tourist = _stat(_cards, "Turistik bölge")
	_tourist.name = "Tourist"

	_ownership = _label(UiTheme.FONT_CAPTION + 2, GREY)
	_ownership.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_ownership)
	_message = _label(UiTheme.FONT_BODY, UiTheme.WARNING)
	_message.name = "Message"
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	col.add_child(_message)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(actions)
	_buy = _button("Satın al", true)
	_buy.name = "Buy"
	_buy.icon = COIN
	_buy.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_buy.resized.connect(_center_buy)
	_buy.add_theme_constant_override("icon_max_width", 40)
	_buy.add_theme_constant_override("h_separation", UiTheme.SPACE_S)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		_buy.add_theme_color_override(st, Color.WHITE)
	_buy.add_theme_color_override("icon_disabled_color", Color(1, 1, 1, 0.55))
	_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buy.size_flags_stretch_ratio = 1.3
	_buy.disabled = true
	_buy.tooltip_text = "Satın alma için oyun sunucusu gerekiyor."
	_buy.pressed.connect(_on_buy)
	actions.add_child(_buy)
	_offer = _button("Teklif ver", false)
	_offer.name = "Offer"
	_offer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offer.pressed.connect(_on_offer)
	UiTheme.style_button(_offer, "ghost", 30)
	_offer.add_theme_font_override("font", _bold_font())
	actions.add_child(_offer)
	_focus = _button("", false)
	_focus.name = "Focus"
	_focus.tooltip_text = "Odakla"
	_focus.icon = FOCUS_ICON
	_focus.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_focus.add_theme_constant_override("icon_max_width", 44)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		_focus.add_theme_color_override(st, NAVY)
	_focus.custom_minimum_size.x = 92
	_focus.pressed.connect(_on_focus)
	UiTheme.style_button(_focus, "ghost", 30)
	_focus.add_theme_font_override("font", _bold_font())
	actions.add_child(_focus)

	_offer_box = HBoxContainer.new()
	_offer_box.name = "OfferBox"
	_offer_box.visible = false
	_offer_box.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(_offer_box)
	_offer_edit = LineEdit.new()
	_offer_edit.name = "OfferAmount"
	_offer_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_offer_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offer_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	_offer_box.add_child(_offer_edit)
	_offer_send = _button("Teklifi gönder", true)
	_offer_send.name = "OfferSend"
	_offer_send.pressed.connect(_on_send_offer)
	_offer_box.add_child(_offer_send)

	_source = _label(18, GREY)
	col.add_child(_source)


func _stat(parent: Container, caption: String) -> Label:
	var tile := PanelContainer.new()
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := _box(TILE, 18)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_S
	sb.content_margin_top = UiTheme.SPACE_S
	sb.content_margin_bottom = UiTheme.SPACE_S
	tile.add_theme_stylebox_override("panel", sb)
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(tile)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(v)
	var cap := _label(UiTheme.FONT_CAPTION, GREY)
	cap.text = caption
	cap.clip_text = true
	cap.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(cap)
	# Equal-width cards: values shrink with "…" instead of widening their card.
	var value := _label(UiTheme.FONT_CALLOUT - 2, NAVY, true)
	value.clip_text = true
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(value)
	return value


func _label(px: int, color: Color, bold: bool = false) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_font_override("font", _bold_font())
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 92)
	UiTheme.style_button(b, "primary" if primary else "secondary", 30)
	b.add_theme_font_override("font", _bold_font())
	UiFx.attach_press(b)
	return b


## Heavier cut of the UI font for titles, values and buttons (shared with [UiTheme]).
static func _bold_font() -> FontVariation:
	return UiTheme.bold_font()


## Keeps the sheet's content clear of the home indicator and rounded corners, and
## phone-width on tablets.
func _apply_insets() -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = maxf(float(UiTheme.SPACE_XL), UiTheme.card_side_margin(get_viewport_rect().size.x) - float(UiTheme.SPACE_M))
	_sheet_style.content_margin_left = maxf(side, ins.x + UiTheme.SPACE_L)
	_sheet_style.content_margin_right = maxf(side, ins.z + UiTheme.SPACE_L)
	# Above the tab bar the bar already keeps the home indicator clear.
	_sheet_style.content_margin_bottom = float(UiTheme.SPACE_L) + NAV_OVERLAP if base_lift > 0.0 else UiTheme.SPACE_XL + ins.w


static func _box(color: Color, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	return sb
