class_name QualitySheet
extends Control
## Small "Grafik" button under "Perf testi" that opens a card to pick the graphics
## tier: Otomatik, Düşük, Orta or Yüksek (TECHNICAL_ARCHITECTURE.md §13.7).
## Joins [MapInputBlockers] so taps on it never select a building.

const NAVY := Color(0.10, 0.16, 0.33)
const MODES: Array[String] = ["auto", "low", "medium", "high"]
const MODE_LABELS: Array[String] = ["Otomatik", "Düşük", "Orta", "Yüksek"]

@export var quality: QualityManager

var _button: Button
var _card: PanelContainer
var _status: Label
var _choices: Array[Button] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if quality != null:
		quality.tier_changed.connect(func(_q: QualitySettings, _auto: bool) -> void: _refresh())
	_refresh()


## Opens or closes the card.
func toggle() -> void:
	_card.visible = not _card.visible
	_refresh()


## Applies the choice at [param index] of [constant MODES].
func pick(index: int) -> void:
	if quality != null:
		quality.choose(MODES[index])
	_refresh()


func _refresh() -> void:
	if quality == null or _status == null:
		return
	var text: String = "Şu an: " + quality.describe()
	if quality.is_measuring():
		text += " · ölçülüyor…"
	UiFx.show_text(_status, text)
	for k in _choices.size():
		_choices[k].button_pressed = MODES[k] == quality.mode


## Shows or hides this sheet's own top-right button (the top bar's settings card opens it instead).
func set_button_visible(on: bool) -> void:
	_button.visible = on


func _build() -> void:
	_button = Button.new()
	_button.name = "QualityButton"
	_button.text = "Grafik"
	_button.focus_mode = Control.FOCUS_NONE
	_button.add_theme_font_size_override("font_size", 22)
	_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_button.offset_left = -190
	_button.offset_top = 86
	_button.offset_right = -20
	_button.offset_bottom = 142
	_button.add_to_group(MapInputBlockers.GROUP)
	_button.pressed.connect(toggle)
	add_child(_button)

	_card = PanelContainer.new()
	_card.name = "QualityCard"
	_card.visible = false
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	UiTheme.frame_card(_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_card.add_child(col)
	col.add_child(UiTheme.title_label("Grafik kalitesi"))
	_status = UiTheme.caption_label()
	col.add_child(_status)
	var group := ButtonGroup.new()
	for k in MODES.size():
		var b := Button.new()
		b.text = MODE_LABELS[k]
		b.toggle_mode = true
		b.button_group = group
		UiTheme.style_button(b, "secondary")
		var on := UiTheme.box(UiTheme.NAVY, UiTheme.RADIUS_M)
		b.add_theme_stylebox_override("pressed", on)
		b.add_theme_stylebox_override("hover_pressed", on)
		b.add_theme_color_override("font_pressed_color", Color.WHITE)
		b.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
		UiFx.attach_press(b)
		b.pressed.connect(pick.bind(k))
		col.add_child(b)
		_choices.append(b)
	var close := Button.new()
	close.text = "Kapat"
	UiTheme.style_button(close, "secondary")
	UiFx.attach_press(close)
	close.pressed.connect(func() -> void: _card.visible = false)
	col.add_child(close)


func _label(text: String, px: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", NAVY)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## The floating card (lets the tab bar follow whether it is open).
func card() -> Control:
	return _card
