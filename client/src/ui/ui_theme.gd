class_name UiTheme
extends RefCounted
## iCityLive design tokens and the shared [Theme] (UI/UX pass, 14 Dec 2026).
## One place for colours, radii, spacing (8 px grid on the 720 px wide portrait
## canvas) and the styles every sheet, card, pill and button uses, so the whole UI
## reads as one iOS-like system: light frosted surfaces, soft shadows, rounded
## corners, a navy/coral brand pair from the logo and large touch targets.
## Pure apart from resource creation; unit-tested.

## Brand navy ("iCity" in the wordmark): titles, primary buttons.
const NAVY := Color("1e3a6e")
## Brand coral ("Live" and the pin): highlights, destructive/attention.
const CORAL := Color("f0485b")
## Brand teal (app icon background).
const TEAL := Color("21b0a4")
## Body text and secondary text.
const TEXT := Color("1f2a44")
const SUBTLE := Color("6b7489")
## App background (also the boot splash and loading screen).
const BACKGROUND := Color("f4f7fb")
## Frosted surfaces over the map.
const SURFACE := Color(1, 1, 1, 0.94)
## Grouped rows inside cards (iOS "secondary system background").
const FILL := Color("eef1f6")
const FILL_PRESSED := Color("dfe4ec")
const HAIRLINE := Color(0.12, 0.16, 0.27, 0.10)
## Money / success (Topla, own buildings).
const SUCCESS := Color("22a35a")
const WARNING := Color("c2571d")

## 8 px grid.
const SPACE_XS: int = 8
const SPACE_S: int = 12
const SPACE_M: int = 16
const SPACE_L: int = 24
const SPACE_XL: int = 32
## Corner radii.
const RADIUS_S: int = 16
const RADIUS_M: int = 24
const RADIUS_L: int = 32
## Smallest touch target on the 720 px canvas (~44 pt on a 3x iPhone).
const TOUCH_MIN: int = 76
## Type scale (canvas pixels).
const FONT_CAPTION: int = 20
const FONT_BODY: int = 24
const FONT_CALLOUT: int = 28
const FONT_TITLE: int = 34
const FONT_LARGE: int = 40
## Cards never get wider than this, so they stay phone-sized on tablets.
const CARD_MAX_W: float = 660.0


## A flat rounded box.
static func box(color: Color, radius: int = RADIUS_M) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	return sb


## Adds the soft drop shadow used by everything that floats over the map.
static func with_shadow(sb: StyleBoxFlat, size: int = 10, alpha: float = 0.14) -> StyleBoxFlat:
	sb.shadow_color = Color(0.06, 0.10, 0.22, alpha)
	sb.shadow_size = size
	sb.shadow_offset = Vector2(0, 3)
	return sb


## Floating card (settings, account, Mülklerim, Grafik, Perf testi).
static func card() -> StyleBoxFlat:
	var sb := with_shadow(box(SURFACE, RADIUS_L), 24, 0.18)
	sb.set_content_margin_all(SPACE_L)
	return sb


## Bottom sheet: top corners rounded only.
static func sheet() -> StyleBoxFlat:
	var sb := with_shadow(box(Color(1, 1, 1, 0.97), RADIUS_L), 24, 0.16)
	sb.corner_radius_bottom_left = 0
	sb.corner_radius_bottom_right = 0
	sb.content_margin_left = SPACE_XL
	sb.content_margin_right = SPACE_XL
	sb.content_margin_top = SPACE_S
	sb.content_margin_bottom = SPACE_XL
	return sb


## Pill over the map (balances, location, online).
static func pill() -> StyleBoxFlat:
	var sb := with_shadow(box(SURFACE, 40), 8, 0.12)
	sb.content_margin_left = SPACE_S
	sb.content_margin_right = SPACE_M + 4
	sb.content_margin_top = SPACE_XS
	sb.content_margin_bottom = SPACE_XS
	return sb


## Button styles: "primary" (navy), "success" (green), "secondary" (light fill), "ghost" (white with hairline).
static func button_styles(kind: String) -> Dictionary:
	var bg: Color
	match kind:
		"primary":
			bg = NAVY
		"success":
			bg = SUCCESS
		"ghost":
			bg = Color.WHITE
		_:
			bg = FILL
	var normal := box(bg, RADIUS_M)
	normal.content_margin_left = SPACE_L
	normal.content_margin_right = SPACE_L
	normal.content_margin_top = SPACE_S
	normal.content_margin_bottom = SPACE_S
	if kind == "ghost":
		normal.border_color = HAIRLINE
		normal.set_border_width_all(2)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = FILL_PRESSED if kind in ["secondary", "ghost"] else bg.darkened(0.14)
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color("b8bfcc") if kind in ["primary", "success"] else Color("f3f4f7")
	return {"normal": normal, "hover": normal, "focus": normal, "pressed": pressed, "disabled": disabled}


## Text colour on a button of [param kind].
static func button_text(kind: String) -> Color:
	return Color.WHITE if kind in ["primary", "success"] else NAVY


## Styles [param b] as a [param kind] button with large-touch sizing.
static func style_button(b: Button, kind: String, font_px: int = FONT_CALLOUT) -> void:
	var st: Dictionary = button_styles(kind)
	for k: String in st:
		b.add_theme_stylebox_override(k, st[k])
	var fg: Color = button_text(kind)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(state, fg)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.85) if kind in ["primary", "success"] else SUBTLE)
	b.add_theme_font_size_override("font_size", font_px)
	b.focus_mode = Control.FOCUS_NONE
	if b.custom_minimum_size.y < TOUCH_MIN:
		b.custom_minimum_size.y = TOUCH_MIN


## The shared Theme set on the UI root: every default Button, Label, LineEdit,
## ScrollContainer and PanelContainer inside picks up the design system.
static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = FONT_BODY
	var st: Dictionary = button_styles("secondary")
	for k: String in st:
		t.set_stylebox(k, "Button", st[k])
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "Button", NAVY)
	t.set_color("font_disabled_color", "Button", SUBTLE)
	t.set_font_size("font_size", "Button", FONT_CALLOUT - 2)
	var on := box(NAVY, RADIUS_M)
	on.content_margin_left = SPACE_L
	on.content_margin_right = SPACE_L
	t.set_color("font_pressed_color", "Button", Color.WHITE)
	t.set_stylebox("pressed", "Button", on)  # toggle buttons: selected state reads as navy
	t.set_color("font_color", "Label", TEXT)
	var field := box(FILL, RADIUS_S)
	field.content_margin_left = SPACE_M
	field.content_margin_right = SPACE_M
	field.content_margin_top = SPACE_S
	field.content_margin_bottom = SPACE_S
	var field_focus := field.duplicate() as StyleBoxFlat
	field_focus.border_color = TEAL
	field_focus.set_border_width_all(3)
	t.set_stylebox("normal", "LineEdit", field)
	t.set_stylebox("focus", "LineEdit", field_focus)
	t.set_stylebox("read_only", "LineEdit", field)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", SUBTLE)
	t.set_color("caret_color", "LineEdit", TEAL)
	t.set_font_size("font_size", "LineEdit", FONT_CALLOUT - 2)
	t.set_stylebox("panel", "PanelContainer", card())
	var grabber := box(Color(0.12, 0.16, 0.27, 0.25), 6)
	t.set_stylebox("grabber", "VScrollBar", grabber)
	t.set_stylebox("grabber_highlight", "VScrollBar", grabber)
	t.set_stylebox("grabber_pressed", "VScrollBar", grabber)
	t.set_stylebox("scroll", "VScrollBar", StyleBoxEmpty.new())
	return t


## Canvas pixels per window pixel (canvas_items stretch, 720 px wide base).
static func canvas_per_window_px(viewport_size: Vector2, window_size: Vector2i) -> float:
	if window_size.x <= 0:
		return 1.0
	return viewport_size.x / float(window_size.x)


## Safe-area insets in canvas pixels: Vector4(left, top, right, bottom).
## [param safe] and [param window] are in window pixels (DisplayServer).
static func safe_insets(viewport_size: Vector2, window_size: Vector2i, safe: Rect2i) -> Vector4:
	if window_size.x <= 0 or window_size.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Vector4.ZERO
	var k: float = canvas_per_window_px(viewport_size, window_size)
	return Vector4(
		maxf(0.0, safe.position.x) * k,
		maxf(0.0, safe.position.y) * k,
		maxf(0.0, window_size.x - safe.end.x) * k,
		maxf(0.0, window_size.y - safe.end.y) * k)


## Current safe-area insets of [param node]'s viewport (zero on desktop).
static func current_insets(node: Node) -> Vector4:
	if not OS.has_feature("mobile") or not node.is_inside_tree():
		return Vector4.ZERO
	return safe_insets(node.get_viewport().get_visible_rect().size, DisplayServer.window_get_size(), DisplayServer.get_display_safe_area())


## One side inset for every full-width surface (pages, the building sheet, the tab
## bar) so their content lines up on the same vertical edges: 24 px on phones,
## the centred column on tablets.
static func page_side(width: float) -> float:
	return maxf(float(SPACE_L), card_side_margin(width) - 6.0)


## Horizontal margin that centres a card of at most CARD_MAX_W on [param width].
static func card_side_margin(width: float) -> float:
	return maxf(float(SPACE_M), (width - CARD_MAX_W) * 0.5)


static var _bold: FontVariation


## Heavier cut of the UI font (Nunito, weight 900) for titles, values and buttons.
static func bold_font() -> FontVariation:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = load("res://assets/fonts/Nunito.ttf") as Font
		_bold.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("weight"): 900}
	return _bold


## Distance from the top of the screen (below the safe area) to a floating card,
## so it opens under the top bar.
const CARD_TOP: float = 200.0


## Turns [param c] (already in the tree, child of a full-screen Control) into a
## modal card: card style, centred and at most CARD_MAX_W wide, below the top bar
## inside the safe area, with a dimmed scrim behind it that closes it on tap.
## Opening pops it in ([UiFx]); both join [MapInputBlockers].
static func frame_card(c: PanelContainer) -> void:
	c.add_theme_stylebox_override("panel", card())
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.set_anchors_preset(Control.PRESET_TOP_WIDE)
	var host := c.get_parent() as Control
	var scrim := ColorRect.new()
	scrim.name = c.name + "Scrim"
	scrim.color = Color(0.06, 0.09, 0.18, 0.28)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.visible = c.visible
	scrim.add_to_group(MapInputBlockers.GROUP)
	scrim.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			c.hide())
	host.add_child(scrim)
	host.move_child(scrim, c.get_index())
	var place := func() -> void:
		var w: float = host.size.x if host.size.x > 0.0 else c.get_viewport_rect().size.x
		var m: float = card_side_margin(w)
		var ins: Vector4 = current_insets(c)
		c.offset_left = m
		c.offset_right = -m
		c.offset_top = ins.y + CARD_TOP
	host.resized.connect(place)
	place.call()
	c.visibility_changed.connect(func() -> void:
		if c.has_meta(UiFx.CLOSING_META):
			# Our own re-show during the exit animation, or its final hide.
			if not c.visible:
				c.remove_meta(UiFx.CLOSING_META)
				scrim.visible = false
				c.modulate.a = 1.0
				c.scale = Vector2.ONE
			return
		if c.visible:
			scrim.mouse_filter = Control.MOUSE_FILTER_STOP
			scrim.visible = true
			UiFx.fade_in(scrim)
			UiFx.pop_in(c)
		elif UiFx.reduce_motion or not c.is_inside_tree():
			scrim.visible = false
		else:
			UiFx.pop_out(c, scrim))


## Title label in the card style.
static func title_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", FONT_TITLE)
	l.add_theme_font_override("font", bold_font())
	l.add_theme_color_override("font_color", NAVY)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Secondary text label (wraps).
static func caption_label(text: String = "", px: int = FONT_BODY - 2) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", SUBTLE)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
