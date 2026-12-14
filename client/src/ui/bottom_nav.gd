class_name BottomNav
extends Control
## Mobile tab bar at the bottom of the screen (Kaan's reference, 14 Dec 2026; tabs
## from the all-screens mockup: Harita, Mülklerim, Pazar, Sohbet, Profil): a white
## bar with rounded top corners; inactive tabs are icons only, the active tab is a
## soft amber pill with its icon and label. Icons: Hugeicons free set (MIT,
## assets/icons/hugeicons). Sits inside the bottom safe area (home indicator).
## The amber pill slides and stretches from tab to tab while the old label folds
## away and the new one fades in (iOS-style, 14 Dec 2026, Kaan's request).
## Tabs only open existing screens; the bar never owns game state.
## Joins [MapInputBlockers] so taps on it never select a building.

## Emitted when a tab is tapped (also when the active tab is tapped again).
signal tab_selected(id: String)

const INK := Color("3b4256")
const ACTIVE_BG := Color("fcefd2")
const ACTIVE_FG := Color("b7791f")
const ICON_PX: int = 48
const BAR_H: int = 112
## Extra width for the active label so it never clips, in canvas pixels.
const LABEL_SLACK: float = 18.0
## Duration of the pill slide between tabs, in seconds.
const SLIDE_S: float = 0.34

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
var _row: HBoxContainer
var _pill: StyleBoxFlat
var _from_rect: Rect2 = Rect2()  # pill rect when the slide started (row space)
var _from_id: String = ""
var _slide: float = 1.0  # 0..1 progress of the pill slide
var _tween: Tween


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()
	set_active(active)


## Highlights tab [param id] without emitting [signal tab_selected]. The pill
## slides there unless [member UiFx.reduce_motion] is on or nothing changed.
func set_active(id: String) -> void:
	if id == active and _from_id != "":
		return
	var animate: bool = _from_id != "" and not UiFx.reduce_motion and is_inside_tree()
	_from_rect = pill_rect()
	_from_id = active if animate else id
	active = id
	for k: String in _buttons:
		_style_tab(_buttons[k], k == id)
	if _tween != null:
		_tween.kill()
	if not animate:
		_set_slide(1.0)
		for k: String in _buttons:
			var b: Button = _buttons[k]
			b.custom_minimum_size.x = _width_for(b, k == id)
		return
	_slide = 0.0
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_set_slide, 0.0, 1.0, SLIDE_S)
	for k: String in _buttons:
		var b: Button = _buttons[k]
		_tween.tween_property(b, "custom_minimum_size:x", _width_for(b, k == id), SLIDE_S)
	var nb: Button = _buttons.get(id)
	if nb != null:
		nb.add_theme_color_override("font_color", Color(ACTIVE_FG, 0.0))
		_tween.tween_method(func(a: float) -> void:
			for st in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
				nb.add_theme_color_override(st, Color(ACTIVE_FG, a)), 0.0, 1.0, SLIDE_S * 0.8).set_delay(SLIDE_S * 0.2)


## Current rectangle of the amber pill in the tab row's space (empty before layout).
func pill_rect() -> Rect2:
	var to: Button = _buttons.get(active)
	if to == null:
		return Rect2()
	var target := Rect2(to.position, to.size)
	var from: Button = _buttons.get(_from_id)
	if _slide >= 1.0 or from == null or _from_rect.size == Vector2.ZERO:
		return target
	return lerp_rect(_from_rect, target, _slide)


## Linear blend of two rectangles (pure, for tests).
static func lerp_rect(a: Rect2, b: Rect2, t: float) -> Rect2:
	return Rect2(a.position.lerp(b.position, t), a.size.lerp(b.size, t))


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
	_row = row
	_pill = UiTheme.box(ACTIVE_BG, UiTheme.TOUCH_MIN / 2)
	# The pill is drawn by the row itself (under its tabs) so it can move freely.
	row.draw.connect(func() -> void:
		var r: Rect2 = pill_rect()
		if r.size.x > 0.0:
			row.draw_style_box(_pill, r))
	row.sort_children.connect(row.queue_redraw)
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
		b.clip_text = true
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.custom_minimum_size = Vector2(UiTheme.TOUCH_MIN + 16, UiTheme.TOUCH_MIN + 4)
		b.add_theme_font_size_override("font_size", UiTheme.FONT_BODY + 2)
		b.add_theme_font_override("font", UiTheme.bold_font())
		b.pressed.connect(func() -> void:
			if id != active:
				set_active(id)
			tab_selected.emit(id))
		UiFx.attach_press(b)
		row.add_child(b)
		_buttons[id] = b


func _set_slide(t: float) -> void:
	_slide = t
	if _row != null:
		_row.queue_redraw()


func _width_for(b: Button, on: bool) -> float:
	if not on:
		return tab_width(false, 0.0)
	var f: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	# A little slack: device fonts render a few pixels wider than the measure ("Profi").
	return tab_width(true, f.get_string_size(b.tooltip_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + LABEL_SLACK if f != null else 140.0)


func _style_tab(b: Button, on: bool) -> void:
	# Inactive: icon only (label hidden, still read as tooltip); active: icon + label.
	# The pill behind the active tab is drawn by the row (see [method pill_rect]).
	b.text = b.tooltip_text if on else ""
	var fg: Color = ACTIVE_FG if on else INK
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	var bg := UiTheme.box(Color(1, 1, 1, 0), UiTheme.TOUCH_MIN / 2)
	bg.content_margin_left = UiTheme.SPACE_L
	bg.content_margin_right = UiTheme.SPACE_L
	var pressed := bg.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0, 0, 0, 0.04)
	for st in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(st, bg)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
