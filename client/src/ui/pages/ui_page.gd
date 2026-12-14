class_name UiPage
extends Control
## Full-screen page (all-screens mockup): light background, large title with an
## optional back button and a right-hand slot, scrolling body. Sits above the map
## and the top bar, below the tab bar and the cards; keeps clear of the safe area
## and of the tab bar ([member bottom_inset]). Subclasses override [method build]
## (once) and [method refresh] (every time the page opens). Pages show server data
## only; screens whose systems do not exist yet show an honest empty state.

## Emitted when the back button is tapped.
signal back_requested
## Emitted when the page asks the app to go somewhere: a page id or "map".
signal navigate(target: String)

## Page id ("properties", "market", …), set by the subclass.
var page_id: String = ""
## Large title.
var title: String = ""
## Shows a back button (sub-pages such as Sıralama, İlçeler, Ayarlar).
var has_back: bool = false
## Space kept free at the bottom for the tab bar, in canvas pixels.
var bottom_inset: float = 0.0:
	set(v):
		bottom_inset = v
		if _margin != null:
			_apply_insets()

## Scrolling content column; subclasses add to it in [method build].
var body: VBoxContainer
## Right side of the header row (icon buttons, balance pill).
var header_right: HBoxContainer

var _margin: MarginContainer
var _title_label: Label
var _built: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	visible = false
	_build_frame()
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()


## Shows the page (builds it on first use) and reloads its data.
func open() -> void:
	if not _built:
		_built = true
		build()
	visible = true
	refresh()
	if not UiFx.reduce_motion:
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 0.16)


## Hides the page.
func close() -> void:
	visible = false


## Override: add the page's widgets to [member body] (called once).
func build() -> void:
	pass


## Override: reload data (called on every open).
func refresh() -> void:
	pass


## Removes every child of [param c] (rebuilding lists).
static func clear(c: Node) -> void:
	for n in c.get_children():
		n.queue_free()


## Round icon button for the header (filter, settings, +).
func header_button(icon_name: String, tooltip: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.name = "Header_" + icon_name
	b.tooltip_text = tooltip
	b.icon = UiKit.icon(icon_name)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_constant_override("icon_max_width", 40)
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(UiTheme.TOUCH_MIN, UiTheme.TOUCH_MIN)
	var sb := UiTheme.box(Color.WHITE, UiTheme.TOUCH_MIN / 2)
	var sp := UiTheme.box(UiTheme.FILL_PRESSED, UiTheme.TOUCH_MIN / 2)
	for st in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_stylebox_override("pressed", sp)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(st, UiTheme.NAVY)
	b.pressed.connect(on_press)
	UiFx.attach_press(b)
	return b


func _apply_insets() -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = maxf(UiTheme.card_side_margin(get_viewport_rect().size.x) - 8.0, float(UiTheme.SPACE_L))
	_margin.add_theme_constant_override("margin_left", int(maxf(side, ins.x + UiTheme.SPACE_M)))
	_margin.add_theme_constant_override("margin_right", int(maxf(side, ins.z + UiTheme.SPACE_M)))
	_margin.add_theme_constant_override("margin_top", int(ins.y + UiTheme.SPACE_M))
	_margin.add_theme_constant_override("margin_bottom", int(maxf(bottom_inset, ins.w) + UiTheme.SPACE_S))


func _build_frame() -> void:
	var bg := ColorRect.new()
	bg.color = UiTheme.BACKGROUND
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTheme.SPACE_M)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(col)

	var head := HBoxContainer.new()
	head.name = "Header"
	head.add_theme_constant_override("separation", UiTheme.SPACE_S)
	head.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	col.add_child(head)
	if has_back:
		var back := header_button("arrow_left_01", "Geri", func() -> void: back_requested.emit())
		back.name = "Back"
		head.add_child(back)
	_title_label = UiKit.text(title, 46, UiTheme.NAVY, true)
	_title_label.name = "Title"
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_title_label)
	header_right = HBoxContainer.new()
	header_right.add_theme_constant_override("separation", UiTheme.SPACE_XS)
	header_right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(header_right)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	col.add_child(scroll)
	body = VBoxContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UiTheme.SPACE_M)
	scroll.add_child(body)
