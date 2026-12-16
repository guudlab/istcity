class_name UiKit
extends RefCounted
## Building blocks for the full-screen pages (all-screens mockup, 14 Dec 2026):
## segmented controls, grouped list cards and rows, stat tiles, chips, toggles,
## avatars and empty states. Static constructors only; styles come from [UiTheme].

## Colour of skeleton placeholders.
const SKELETON := Color("e6eaf1")

const ICON_DIR: String = "res://assets/icons/hugeicons/%s.svg"
## Avatar colours (stable per name).
const AVATAR_COLORS: Array[Color] = [Color("7c5cd6"), Color("e8455b"), Color("e0782a"), Color("2f86d6"), Color("22a35a"), Color("21b0a4")]


## Hugeicons texture by file name (see assets/icons/hugeicons/README.md).
static func icon(name: String) -> Texture2D:
	return load(ICON_DIR % name) as Texture2D


## A white rounded card that groups rows (iOS inset grouped list).
static func group_card() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
	sb.set_content_margin_all(UiTheme.SPACE_XS)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	p.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.name = "Rows"
	v.add_theme_constant_override("separation", 0)
	p.add_child(v)
	return p


## Rows container of a [method group_card].
static func rows_of(card: PanelContainer) -> VBoxContainer:
	return card.get_node("Rows") as VBoxContainer


## Small grey section title above a group ("Hesap", "Grafik ve kamera").
static func section(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UiTheme.FONT_CAPTION + 2)
	l.add_theme_font_override("font", UiTheme.bold_font())
	l.add_theme_color_override("font_color", UiTheme.SUBTLE)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Text label with size, colour and weight.
static func text(t: String, px: int = UiTheme.FONT_BODY, color: Color = UiTheme.TEXT, bold: bool = false) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_font_override("font", UiTheme.bold_font())
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## A tappable list row: optional icon tile, title + subtitle, right text, chevron.
## Returns the Button (whole row is the hit area, at least TOUCH_MIN tall).
static func row(title: String, subtitle: String = "", right: String = "", icon_name: String = "", chevron: bool = true) -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 12)
	var empty := StyleBoxEmpty.new()
	var hl := UiTheme.box(UiTheme.FILL, UiTheme.RADIUS_S)
	for st in ["normal", "hover", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, empty)
	b.add_theme_stylebox_override("pressed", hl)
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	if not icon_name.is_empty():
		h.add_child(icon_tile(icon_name, UiTheme.NAVY, UiTheme.FILL, 56))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var t := text(title, UiTheme.FONT_CALLOUT - 2, UiTheme.TEXT, true)
	t.name = "Title"
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(t)
	if not subtitle.is_empty():
		var s := text(subtitle, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
		s.name = "Subtitle"
		s.clip_text = true
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		v.add_child(s)
	if not right.is_empty():
		var r := text(right, UiTheme.FONT_BODY, UiTheme.SUBTLE)
		r.name = "Right"
		r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(r)
	if chevron:
		var c := TextureRect.new()
		c.texture = icon("arrow_right_01")
		c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		c.custom_minimum_size = Vector2(32, 32)
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		c.modulate = UiTheme.SUBTLE
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(c)
	b.pressed.connect(UiFx.tick)
	return b


## Thin separator between rows of a group card.
static func hairline() -> HSeparator:
	var s := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = UiTheme.HAIRLINE
	line.thickness = 2
	s.add_theme_stylebox_override("separator", line)
	s.add_theme_constant_override("separation", 2)
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return s


## Adds [param rows] to [param card] with hairlines between them.
static func fill_group(card: PanelContainer, rows: Array) -> PanelContainer:
	var v := rows_of(card)
	for k in rows.size():
		if k > 0:
			v.add_child(hairline())
		v.add_child(rows[k] as Control)
	return card


## Rounded square with a tinted icon.
static func icon_tile(icon_name: String, fg: Color, bg: Color, px: int = 64) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(px, px)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", UiTheme.box(bg, int(px * 0.3)))
	var t := TextureRect.new()
	t.texture = icon(icon_name)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2(px * 0.55, px * 0.55)
	t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.modulate = fg
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(t)
	return p


## Segmented control ("Tümü / Mahalle / Özel"): returns the HBox of toggle buttons;
## [param on_pick] gets the index. The first segment starts selected.
static func segmented(labels: Array, on_pick: Callable) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := UiTheme.box(Color("e7eaf0"), UiTheme.RADIUS_M)
	sb.set_content_margin_all(6)
	p.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.name = "Segments"
	h.add_theme_constant_override("separation", 4)
	p.add_child(h)
	var group := ButtonGroup.new()
	for k in labels.size():
		var b := Button.new()
		b.text = str(labels[k])
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 64)
		b.add_theme_font_size_override("font_size", UiTheme.FONT_BODY)
		b.add_theme_font_override("font", UiTheme.bold_font())
		var off := UiTheme.box(Color(1, 1, 1, 0), UiTheme.RADIUS_S + 2)
		var on := UiTheme.box(UiTheme.NAVY, UiTheme.RADIUS_S + 2)
		for st in ["normal", "hover", "focus", "disabled"]:
			b.add_theme_stylebox_override(st, off)
		b.add_theme_stylebox_override("pressed", on)
		b.add_theme_stylebox_override("hover_pressed", on)
		for st in ["font_color", "font_hover_color", "font_focus_color"]:
			b.add_theme_color_override(st, UiTheme.TEXT)
		b.add_theme_color_override("font_pressed_color", Color.WHITE)
		b.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
		b.button_pressed = k == 0
		var idx: int = k
		b.pressed.connect(func() -> void:
			UiFx.tick()
			on_pick.call(idx))
		h.add_child(b)
	return p


## Pill chip ("Tümü 3", "Satılık").
static func chip(t: String, bg: Color, fg: Color, px: int = UiTheme.FONT_BODY - 2) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := UiTheme.box(bg, 40)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	p.add_theme_stylebox_override("panel", sb)
	var l := text(t, px, fg, true)
	l.name = "Label"
	p.add_child(l)
	return p


## Keeps the icon of [param b] next to its text, the pair centred in the button
## (a Godot button puts a left icon at the edge). Re-centres when the button or
## its text changes size; only touches the boxes when the margin really changes.
static func center_icon_text(b: Button, icon_w: float) -> void:
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var fit := func() -> void:
		var font: Font = b.get_theme_font("font")
		var px: int = b.get_theme_font_size("font_size")
		var gap: float = float(b.get_theme_constant("h_separation"))
		var group: float = icon_w + gap + (font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x if font != null else 0.0)
		var left: float = roundf(maxf(float(UiTheme.SPACE_M), (b.size.x - group) * 0.5))
		for st in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
			if not b.has_theme_stylebox_override(st):
				continue
			var sb := b.get_theme_stylebox(st) as StyleBoxFlat
			if sb != null and (absf(sb.content_margin_left - left) > 0.5 or sb.content_margin_right != float(UiTheme.SPACE_M)):
				sb.content_margin_left = left
				sb.content_margin_right = float(UiTheme.SPACE_M)
	b.resized.connect(fit)
	b.item_rect_changed.connect(fit)


## White stat tile: big value over a small caption ("3 / Mülk").
static func stat_tile(value: String, caption: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
	sb.set_content_margin_all(UiTheme.SPACE_M)
	p.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var val := text(value, UiTheme.FONT_TITLE - 2, UiTheme.NAVY, true)
	val.name = "Value"
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.clip_text = true
	val.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(val)
	var cap := text(caption, UiTheme.FONT_CAPTION, UiTheme.SUBTLE)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(cap)
	return p


## A settings row with a switch; [param on_toggle] gets the new state.
static func toggle_row(title: String, subtitle: String, on: bool, on_toggle: Callable) -> Control:
	var h := HBoxContainer.new()
	h.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 12)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	h.add_child(v)
	v.add_child(text(title, UiTheme.FONT_CALLOUT - 2, UiTheme.TEXT, true))
	if not subtitle.is_empty():
		v.add_child(text(subtitle, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE))
	var c := CheckButton.new()
	c.name = "Switch"
	c.button_pressed = on
	c.focus_mode = Control.FOCUS_NONE
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		c.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	c.add_theme_icon_override("checked", _switch_texture(true))
	c.add_theme_icon_override("unchecked", _switch_texture(false))
	c.add_theme_icon_override("checked_disabled", _switch_texture(true))
	c.add_theme_icon_override("unchecked_disabled", _switch_texture(false))
	c.toggled.connect(func(v2: bool) -> void:
		UiFx.tick()
		on_toggle.call(v2))
	h.add_child(c)
	return h


static var _switch_on: Texture2D
static var _switch_off: Texture2D


## iOS-style switch drawn once into a texture (teal on, grey off).
static func _switch_texture(on: bool) -> Texture2D:
	if on and _switch_on != null:
		return _switch_on
	if not on and _switch_off != null:
		return _switch_off
	var w: int = 92
	var h: int = 56
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var track: Color = UiTheme.TEAL if on else Color("d9dde5")
	var r: float = h * 0.5
	var knob_x: float = (w - r) if on else r
	for y in h:
		for x in w:
			var px: float = x + 0.5
			var py: float = y + 0.5
			var cx: float = clampf(px, r, w - r)
			var d: float = Vector2(px - cx, py - r).length()
			var a: float = clampf(r - d + 0.5, 0.0, 1.0)
			var col := Color(track, a)
			var kd: float = Vector2(px - knob_x, py - r).length()
			var ka: float = clampf(r - 5.0 - kd + 0.5, 0.0, 1.0)
			col = col.lerp(Color.WHITE, ka) if a > 0.0 else col
			img.set_pixel(x, y, col)
	var tex := ImageTexture.create_from_image(img)
	if on:
		_switch_on = tex
	else:
		_switch_off = tex
	return tex


## Round avatar with initials, coloured from the name.
static func avatar(initials: String, px: int = 72, color: Color = Color(0, 0, 0, 0)) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(px, px)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var c: Color = color if color.a > 0.0 else avatar_color(initials)
	p.add_theme_stylebox_override("panel", UiTheme.box(c, px / 2))
	var l := text(initials, int(px * 0.36), Color.WHITE, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


## Stable avatar colour for [param key].
static func avatar_color(key: String) -> Color:
	return AVATAR_COLORS[absi(key.hash()) % AVATAR_COLORS.size()]


## Empty state: icon, title, explanation and an optional action button.
## Skeleton placeholder shown while a list loads, instead of "Yükleniyor…": [param rows]
## grey cards shaped like the real rows ([param shape] "row" = icon tile and two
## lines, "bubble" = chat message, "line" = one text line), pulsing gently. It is
## a single node named "Skeleton": replace it (clear the list) when data arrives.
static func skeleton(rows: int = 3, shape: String = "row") -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = "Skeleton"
	v.add_theme_constant_override("separation", UiTheme.SPACE_S)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in rows:
		var card := PanelContainer.new()
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
		sb.set_content_margin_all(UiTheme.SPACE_M)
		card.add_theme_stylebox_override("panel", sb)
		v.add_child(card)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", UiTheme.SPACE_M)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(h)
		if shape == "row":
			h.add_child(_bone(Vector2(88, 88), UiTheme.RADIUS_S))
		var lines := VBoxContainer.new()
		lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lines.alignment = BoxContainer.ALIGNMENT_CENTER
		lines.add_theme_constant_override("separation", UiTheme.SPACE_S)
		lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(lines)
		# Vary the widths a little so the list reads as text, not as bars.
		var w1: float = [0.62, 0.48, 0.7, 0.55][i % 4]
		lines.add_child(_bone_ratio(w1, 22))
		if shape != "line":
			lines.add_child(_bone_ratio(w1 * 0.7 + 0.15, 16))
		if shape == "row":
			lines.add_child(_bone_ratio(0.9, 8))
	if not UiFx.reduce_motion:
		v.ready.connect(func() -> void:
			v.modulate.a = 1.0
			var tw := v.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tw.tween_property(v, "modulate:a", 0.5, 0.7)
			tw.tween_property(v, "modulate:a", 1.0, 0.7))
	return v


## Shows a [method skeleton] in [param list] while it loads for the first time.
## A list that already has rows keeps them (they are refreshed in place, no flash).
static func show_skeleton(list: Container, rows: int = 3, shape: String = "row") -> void:
	if list != null and list.get_child_count() == 0:
		list.add_child(skeleton(rows, shape))


## Removes a skeleton from [param list] (before adding real rows).
static func drop_skeleton(list: Container) -> void:
	var sk: Node = list.get_node_or_null("Skeleton") if list != null else null
	if sk != null:
		list.remove_child(sk)
		sk.queue_free()


## One skeleton text line for a single value still loading: a grey rounded bar
## [param ratio] of the available width and [param height] px tall.
## The bar keeps its height (centred) when the row is made taller.
static func bone_line(ratio: float, height: int) -> HBoxContainer:
	var row := _bone_ratio(ratio, height)
	(row.get_child(0) as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return row


static func _bone(size: Vector2, radius: int) -> Panel:
	var b := Panel.new()
	b.custom_minimum_size = size
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_theme_stylebox_override("panel", UiTheme.box(SKELETON, radius))
	return b


## A bar [param ratio] of its row's width (a spacer takes the rest).
static func _bone_ratio(ratio: float, height: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := _bone(Vector2(0, height), height / 2)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_stretch_ratio = ratio
	row.add_child(bar)
	var rest := Control.new()
	rest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rest.size_flags_stretch_ratio = maxf(0.01, 1.0 - ratio)
	rest.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(rest)
	return row


static func empty_state(icon_name: String, title: String, body: String, action: String = "", on_action: Callable = Callable()) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = "EmptyState"
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var top := Control.new()
	top.custom_minimum_size = Vector2(0, UiTheme.SPACE_XL)
	v.add_child(top)
	var tile := icon_tile(icon_name, UiTheme.NAVY, Color.WHITE, 112)
	tile.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(tile)
	var t := text(title, UiTheme.FONT_TITLE - 4, UiTheme.NAVY, true)
	t.name = "Title"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	var b := UiTheme.caption_label(body, UiTheme.FONT_BODY)
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(b)
	if not action.is_empty():
		var btn := Button.new()
		btn.text = action
		btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		UiTheme.style_button(btn, "primary")
		btn.add_theme_font_override("font", UiTheme.bold_font())
		UiFx.attach_press(btn)
		if on_action.is_valid():
			btn.pressed.connect(on_action)
		v.add_child(btn)
	return v


## Flow of chips that wraps.
static func chip_row() -> HFlowContainer:
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", UiTheme.SPACE_XS)
	f.add_theme_constant_override("v_separation", UiTheme.SPACE_XS)
	return f
