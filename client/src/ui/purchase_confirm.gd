class_name PurchaseConfirm
extends Control
## "Satın almayı onayla" card (all-screens mockup): building, kind and estimated
## income, the price, the balance after buying (from the wallet), a note that the
## server checks the sale, and "Vazgeç" / "Onayla ve satın al". There is no deed
## fee in the approved economy (§15), so none is shown. The card only asks; the
## property panel's [PurchaseService] call does the buying.

## Emitted when the player confirms.
signal confirmed
## Emitted when the player cancels (button or scrim).
signal cancelled

var _card: PanelContainer
var _name: Label
var _meta: Label
var _income: Label
var _price: Label
var _after: Label
var _ok: Button
var _answered: bool = false


func _ready() -> void:
	name = "PurchaseConfirm"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


## Balance after paying [param price] from [param balance] ("—" when unknown).
static func after_text(balance: int, price: int) -> String:
	if balance < 0:
		return "—"
	return PropertyInfo.group_thousands(balance - price) + " Akçe"


## Opens the card for [param p] with the current [param balance] (-1 = unknown).
func ask(p: PropertyInfo, balance: int) -> void:
	_answered = false
	_name.text = p.title()
	_meta.text = p.meta_line()
	_income.text = "Tahmini gelir +%s/sa" % PropertyInfo.group_thousands(p.income_per_hour) if p.income_per_hour > 0 else ""
	_price.text = PropertyInfo.group_thousands(p.price)
	_after.text = after_text(balance, p.price)
	var short: bool = balance >= 0 and balance < p.price
	_after.add_theme_color_override("font_color", UiTheme.CORAL if short else UiTheme.NAVY)
	_ok.disabled = short
	_ok.text = "Bakiye yetmiyor" if short else "Onayla ve satın al"
	_card.visible = true


## Closes without answering (the panel moved on).
func dismiss() -> void:
	_answered = true
	_card.visible = false


func _answer(ok: bool) -> void:
	if _answered:
		return
	_answered = true
	_card.visible = false
	if ok:
		confirmed.emit()
	else:
		cancelled.emit()


func _build() -> void:
	_card = PanelContainer.new()
	_card.name = "ConfirmCard"
	_card.visible = false
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	UiTheme.frame_card(_card)
	_card.visibility_changed.connect(func() -> void:
		if not _card.visible and not _answered:
			_answer(false))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_card.add_child(v)
	v.add_child(UiTheme.title_label("Satın almayı onayla"))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	v.add_child(h)
	h.add_child(UiKit.icon_tile("building_03", UiTheme.NAVY, Color("e9eef7"), 112))
	var t := VBoxContainer.new()
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(t)
	_name = UiKit.text("", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_child(_name)
	_meta = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_child(_meta)
	_income = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUCCESS, true)
	t.add_child(_income)

	var sums := UiKit.group_card()
	(sums.get_theme_stylebox("panel") as StyleBoxFlat).bg_color = UiTheme.FILL
	_price = _sum_row(sums, "Bina fiyatı", true)
	_price.name = "Price"
	_after = _sum_row(sums, "Satın alma sonrası bakiye", false)
	_after.name = "After"
	v.add_child(sums)

	var note := PanelContainer.new()
	var nb := UiTheme.box(Color("e3f6f4"), UiTheme.RADIUS_S)
	nb.set_content_margin_all(UiTheme.SPACE_M)
	note.add_theme_stylebox_override("panel", nb)
	var nl := UiKit.text("Satış sunucuda doğrulanır. Aynı anda başka biri alırsa ödemen yapılmaz.", UiTheme.FONT_CAPTION + 2, Color("17635c"))
	nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_child(nl)
	v.add_child(note)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTheme.SPACE_S)
	v.add_child(actions)
	var cancel := Button.new()
	cancel.name = "Cancel"
	cancel.text = "Vazgeç"
	UiTheme.style_button(cancel, "ghost")
	cancel.add_theme_font_override("font", UiTheme.bold_font())
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(_answer.bind(false))
	UiFx.attach_press(cancel)
	actions.add_child(cancel)
	_ok = Button.new()
	_ok.name = "Confirm"
	_ok.text = "Onayla ve satın al"
	_ok.icon = preload("res://assets/icons/ui/akce_coin.svg")
	_ok.add_theme_constant_override("icon_max_width", 36)
	UiTheme.style_button(_ok, "primary")
	_ok.add_theme_font_override("font", UiTheme.bold_font())
	_ok.add_theme_color_override("icon_disabled_color", Color(1, 1, 1, 0.5))
	_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ok.size_flags_stretch_ratio = 1.6
	_ok.pressed.connect(_answer.bind(true))
	UiFx.attach_press(_ok)
	actions.add_child(_ok)


func _sum_row(card: PanelContainer, caption: String, bold: bool) -> Label:
	var h := HBoxContainer.new()
	h.custom_minimum_size = Vector2(0, 56)
	var c := UiKit.text(caption, UiTheme.FONT_BODY, UiTheme.TEXT, bold)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(c)
	var val := UiKit.text("", UiTheme.FONT_CALLOUT - 2, UiTheme.NAVY, true)
	val.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(val)
	var rows := UiKit.rows_of(card)
	if rows.get_child_count() > 0:
		rows.add_child(UiKit.hairline())
	rows.add_child(h)
	return val
