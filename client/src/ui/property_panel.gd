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

const NAVY := Color(0.10, 0.16, 0.33)
const GREY := Color(0.42, 0.44, 0.50)
const TILE := Color(0.96, 0.94, 0.90)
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
	visible = true
	_place_attribution.call_deferred()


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
	var lift: float = size.y if visible else 0.0
	attribution.offset_bottom = _attr_bottom - lift
	attribution.offset_top = _attr_top - lift


func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sheet := StyleBoxFlat.new()
	sheet.bg_color = Color.WHITE
	sheet.corner_radius_top_left = 36
	sheet.corner_radius_top_right = 36
	sheet.content_margin_left = 36
	sheet.content_margin_right = 36
	sheet.content_margin_top = 18
	sheet.content_margin_bottom = 44
	sheet.shadow_color = Color(0, 0, 0, 0.18)
	sheet.shadow_size = 18
	add_theme_stylebox_override("panel", sheet)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	add_child(col)

	var handle := Panel.new()
	handle.custom_minimum_size = Vector2(80, 8)
	handle.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	handle.add_theme_stylebox_override("panel", _box(Color(0.82, 0.83, 0.86), 4))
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
	_close.custom_minimum_size = Vector2(72, 72)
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
	_message = _label(24, Color(0.75, 0.33, 0.12))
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
	b.custom_minimum_size = Vector2(0, 96)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 30)
	b.add_theme_font_override("font", _bold_font())
	var fg: Color = Color.WHITE if primary else NAVY
	var bg: Color = NAVY if primary else Color.WHITE
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, fg)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.75) if primary else GREY)
	var normal := _box(bg, 24)
	if not primary:
		normal.border_color = Color(0.82, 0.83, 0.86)
		normal.set_border_width_all(3)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = bg.darkened(0.12)
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.62, 0.65, 0.72) if primary else Color(0.95, 0.95, 0.96)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", normal)
	b.add_theme_stylebox_override("focus", normal)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	return b


static var _bold: FontVariation


## Heavier cut of the UI font (Nunito, assets/fonts) for titles, values and buttons.
static func _bold_font() -> FontVariation:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = load("res://assets/fonts/Nunito.ttf") as Font
		_bold.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("weight"): 900}
	return _bold


static func _box(color: Color, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	return sb
