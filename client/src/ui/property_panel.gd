class_name PropertyPanel
extends PanelContainer
## Bottom sheet showing the selected building (portrait layout, final mockup style).
##
## Shows only what [PropertyService] provides. With a server (Phase 4, §15.7) a for-sale
## building shows its price and hourly income, and "Satın al" asks for a second tap to
## confirm ("Onayla"), then lets [PurchaseService] ask the server; the panel shows the
## server's answer. Without a server the buy button stays disabled.
## "Odakla" frames the building with the camera ("Vazgeç" while confirming), "✕" clears the selection.
## Builds its own child controls so it needs no separate scene file.

const NAVY := UiTheme.NAVY
const GREY := UiTheme.SUBTLE
const TILE := UiTheme.FILL
## How far the sheet covers the tab bar's rounded top edge.
const NAV_OVERLAP: float = 40.0
const OWNERSHIP_TEXT := "Sahiplik bilgisi yok: oyun sunucusu henüz bağlı değil."

@export var property_service: PropertyService
@export var selection: SelectionService
@export var camera: CameraController
## Moved above the sheet while it is open so the OSM credit stays visible.
@export var attribution: Control

## Emitted after the server confirmed a purchase of [param p].
signal bought(p: PropertyInfo)

## Set by main.gd when a server is configured (Phase 4); null keeps buying disabled.
var purchases: PurchaseService
var wallet: WalletService
var lookup: BackendPropertyLookup

var info: PropertyInfo = null
## True between the first "Satın al" tap and "Onayla" / "Vazgeç".
var confirming: bool = false
## True while the purchase request is in flight.
var buying: bool = false

var _title: Label
var _subtitle: Label
var _height_value: Label
var _levels_value: Label
var _area_value: Label
var _ownership: Label
var _price: Label
var _message: Label
var _source: Label
var _buy: Button
var _focus: Button
var _close: Button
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
	info = p
	_title.text = p.title()
	_subtitle.text = p.subtitle()
	_height_value.text = "~%d m" % roundi(p.height_m)
	_levels_value.text = str(p.levels) if p.levels > 0 else "—"
	_area_value.text = "%d m²" % roundi(p.footprint_m2)
	# Descriptive facts only (§13.8); ownership and price come from the server later.
	var lines: PackedStringArray = [p.facts_line(), p.sale_line()]
	if not p.place_line().is_empty():
		lines.append(p.place_line())
	if p.server_state == "none" and not p.ownership_available and not p.landmark:
		lines.append(OWNERSHIP_TEXT)
	_ownership.text = "\n".join(lines)
	_source.text = "Kaynak: %s" % p.source_label
	_price.text = p.price_line()
	_price.visible = not _price.text.is_empty()
	_message.visible = not _message.text.is_empty()
	_refresh_buttons()
	var was_hidden: bool = not visible
	_collapse()
	visible = true
	if was_hidden:
		_slide_in.call_deferred()
	_place_attribution.call_deferred()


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
	_message.text = ""
	visible = false
	_place_attribution()


func _on_focus() -> void:
	if confirming:
		confirming = false
		_refresh_buttons()
		return
	if camera != null and info != null:
		camera.focus_on_aabb(info.bounds)


## "Satın al" (first tap asks to confirm) and "Onayla" (second tap buys).
func _on_buy() -> void:
	if info == null or purchases == null or buying or not info.can_buy():
		return
	if not confirming:
		confirming = true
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


func _set_message(text: String) -> void:
	_message.text = text
	_message.visible = not text.is_empty()


func _refresh_buttons() -> void:
	var p: PropertyInfo = info
	var can: bool = p != null and purchases != null and p.can_buy()
	_buy.disabled = not can or buying
	if buying:
		_buy.text = "Satın alınıyor…"
	elif confirming and can:
		_buy.text = "Onayla"
	elif p != null and p.owned_by_me:
		_buy.text = "Senin"
	else:
		_buy.text = "Satın al"
	_focus.text = "Vazgeç" if confirming and can else "Odakla"
	if not confirming and _message.text.ends_with("satın alınsın mı?"):
		_set_message("")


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

	var handle := Panel.new()
	handle.custom_minimum_size = Vector2(80, 8)
	handle.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	handle.add_theme_stylebox_override("panel", _box(Color(0.12, 0.16, 0.27, 0.18), 4))
	handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(handle)

	var head := HBoxContainer.new()
	col.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", 4)
	head.add_child(titles)
	_title = _label(40, NAVY, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(_title)
	_subtitle = _label(24, GREY)
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(_subtitle)
	_close = _button("✕", false)
	_close.name = "Close"
	_close.custom_minimum_size = Vector2(UiTheme.TOUCH_MIN, UiTheme.TOUCH_MIN)
	_close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_close.pressed.connect(_on_close)
	head.add_child(_close)

	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 14)
	col.add_child(stats)
	_height_value = _stat(stats, "Yükseklik")
	_levels_value = _stat(stats, "Kat")
	_area_value = _stat(stats, "Taban alanı")

	_ownership = _label(22, GREY)
	_ownership.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_ownership)

	_price = _label(30, NAVY, true)
	_price.name = "Price"
	_price.visible = false
	col.add_child(_price)
	_message = _label(24, UiTheme.WARNING)
	_message.name = "Message"
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	col.add_child(_message)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 14)
	col.add_child(actions)
	_buy = _button("Satın al", true)
	_buy.name = "Buy"
	_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buy.size_flags_stretch_ratio = 1.6
	_buy.disabled = true
	_buy.tooltip_text = "Satın alma için oyun sunucusu gerekiyor."
	_buy.pressed.connect(_on_buy)
	actions.add_child(_buy)
	_focus = _button("Odakla", false)
	_focus.name = "Focus"
	_focus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_focus.pressed.connect(_on_focus)
	actions.add_child(_focus)

	_source = _label(18, GREY)
	col.add_child(_source)


func _stat(parent: Container, caption: String) -> Label:
	var tile := PanelContainer.new()
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := _box(TILE, 18)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 14
	sb.content_margin_bottom = 14
	tile.add_theme_stylebox_override("panel", sb)
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(tile)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(v)
	v.add_child(_label(20, GREY))
	(v.get_child(0) as Label).text = caption
	var value := _label(30, NAVY, true)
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
