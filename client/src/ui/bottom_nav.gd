class_name BottomNav
extends Control
## Mobile tab bar at the bottom of the screen (Kaan's reference, 14 Dec 2026; tabs
## from the all-screens mockup: Harita, Mülklerim, Pazar, Sohbet, Profil): a white
## bar with rounded top corners; inactive tabs are icons only, the active tab is a
## soft amber pill with its icon and label. Icons: Hugeicons free set (MIT,
## assets/icons/hugeicons). Sits inside the bottom safe area (home indicator).
## Tabs only open existing screens; the bar never owns game state.
## Joins [MapInputBlockers] so taps on it never select a building.

## Emitted when a tab is tapped (also when the active tab is tapped again).
signal tab_selected(id: String)

const INK := Color("3b4256")
const ACTIVE_BG := Color("fcefd2")
const ACTIVE_FG := Color("b7791f")
const ICON_PX: int = 48
const BAR_H: int = 112

## Tabs in order: [id, label, icon file in assets/icons/hugeicons].
var tabs: Array = [
	["map", "Harita", "maps"],
	["properties", "Mülklerim", "home_01"],
	["market", "Pazar", "arrow_data_transfer_horizontal"],
	["chat", "Sohbet", "message_01"],
	["profile", "Profil", "user"],
]
## The highlighted tab.
var active: String = "map"

var _bar: PanelContainer
var _style: StyleBoxFlat
var _buttons: Dictionary = {}  # id -> Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()
	set_active(active)


## Highlights tab [param id] without emitting [signal tab_selected].
func set_active(id: String) -> void:
	active = id
	for k: String in _buttons:
		_style_tab(_buttons[k], k == id)


## Height the bar covers from the bottom of the screen, in canvas pixels.
func covered_height() -> float:
	return _bar.get_combined_minimum_size().y if _bar != null else float(BAR_H)


## Width of a tab: the active one grows to fit its label (pure, for layout tests).
static func tab_width(is_active: bool, label_w: float) -> float:
	return float(UiTheme.TOUCH_MIN + 16) if not is_active else float(ICON_PX) + label_w + float(UiTheme.SPACE_L * 2 + UiTheme.SPACE_XS)


func _apply_insets() -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = maxf(UiTheme.card_side_margin(get_viewport_rect().size.x) - float(UiTheme.SPACE_M), float(UiTheme.SPACE_L))
	_style.content_margin_left = maxf(side, ins.x + UiTheme.SPACE_M)
	_style.content_margin_right = maxf(side, ins.z + UiTheme.SPACE_M)
	_style.content_margin_bottom = maxf(float(UiTheme.SPACE_M), ins.w)


func _build() -> void:
	_bar = PanelContainer.new()
	_bar.name = "Bar"
	_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_style = UiTheme.with_shadow(UiTheme.box(Color.WHITE, UiTheme.RADIUS_L + 8), 18, 0.10)
	_style.corner_radius_bottom_left = 0
	_style.corner_radius_bottom_right = 0
	_style.shadow_offset = Vector2(0, -2)
	_style.content_margin_top = UiTheme.SPACE_M
	_bar.add_theme_stylebox_override("panel", _style)
	_bar.add_to_group(MapInputBlockers.GROUP)
	add_child(_bar)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.add_child(row)
	for i in tabs.size():
		var t: Array = tabs[i]
		if i > 0:
			var gap := Control.new()
			gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(gap)
		var b := Button.new()
		var id: String = str(t[0])
		b.name = "Tab_" + id
		b.text = str(t[1])
		b.icon = load("res://assets/icons/hugeicons/%s.svg" % str(t[2])) as Texture2D
		b.expand_icon = false
		b.add_theme_constant_override("icon_max_width", ICON_PX)
		b.add_theme_constant_override("h_separation", UiTheme.SPACE_XS)
		b.tooltip_text = str(t[1])
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(UiTheme.TOUCH_MIN + 16, UiTheme.TOUCH_MIN + 4)
		b.add_theme_font_size_override("font_size", UiTheme.FONT_BODY + 2)
		b.add_theme_font_override("font", UiTheme.bold_font())
		b.pressed.connect(func() -> void:
			set_active(id)
			tab_selected.emit(id))
		UiFx.attach_press(b)
		row.add_child(b)
		_buttons[id] = b


func _style_tab(b: Button, on: bool) -> void:
	# Inactive: icon only (label hidden, still read as tooltip); active: pill + label.
	b.text = b.tooltip_text if on else ""
	var fg: Color = ACTIVE_FG if on else INK
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	var bg := UiTheme.box(ACTIVE_BG if on else Color(1, 1, 1, 0), UiTheme.TOUCH_MIN / 2)
	bg.content_margin_left = UiTheme.SPACE_L
	bg.content_margin_right = UiTheme.SPACE_L
	var pressed := bg.duplicate() as StyleBoxFlat
	pressed.bg_color = ACTIVE_BG.darkened(0.04) if on else UiTheme.FILL
	for st in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(st, bg)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
