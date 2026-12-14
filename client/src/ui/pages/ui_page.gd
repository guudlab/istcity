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
## Emitted when an edge swipe starts on a page with a back button: the app shows
## the page below and hands it over in [member under].
signal swipe_back_started

## How pages enter and leave (iOS-style navigation):
## PUSH slides in from the right over the current page, which drifts left;
## POP slides the top page out to the right and the one below drifts back;
## FADE crossfades between tabs and from the map; NONE is instant.
enum Transition { NONE, FADE, PUSH, POP }

## Duration of a push or pop slide, in seconds.
const SLIDE_S: float = 0.36
## Duration of a tab crossfade, in seconds.
const FADE_S: float = 0.2
## How far the page below drifts left while another page covers it (fraction of width).
const PARALLAX: float = 0.3
## Width of the left edge strip that starts a swipe back, in canvas pixels.
const EDGE_PX: float = 36.0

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

## The page shown below this one during an edge swipe (set by the app).
var under: UiPage = null
## True while the page plays its closing animation (it is still visible).
var closing: bool = false

var _margin: MarginContainer
var _title_label: Label
var _built: bool = false
var _tween: Tween
var _swiping: bool = false
var _swipe_x0: float = -1.0
var _swipe_t0: int = 0
var _swipe_dx: float = 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	visible = false
	_build_frame()
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()


## Shows the page (builds it on first use) and reloads its data. [param how]
## is one of [enum Transition].
func open(how: Transition = Transition.FADE) -> void:
	if not _built:
		_built = true
		build()
	var was_shown: bool = visible and not closing
	_stop()
	visible = true
	if not was_shown:
		refresh()
	var w: float = _width()
	if UiFx.reduce_motion or not is_inside_tree() or how == Transition.NONE or was_shown:
		_rest()
		return
	match how:
		Transition.PUSH:
			_set_x(w)
			modulate = Color.WHITE
			_tween = _slide_tween()
			_tween.tween_method(_set_x, w, 0.0, SLIDE_S)
		Transition.POP:
			_set_x(-w * PARALLAX)
			modulate = Color(0.86, 0.87, 0.9)
			_tween = _slide_tween()
			_tween.tween_method(_set_x, -w * PARALLAX, 0.0, SLIDE_S)
			_tween.tween_property(self, "modulate", Color.WHITE, SLIDE_S)
		_:
			_set_x(0.0)
			modulate = Color(1, 1, 1, 0)
			_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_tween.tween_property(self, "modulate:a", 1.0, FADE_S)


## Hides the page. [param how] PUSH drifts it left under the incoming page, POP
## slides it out to the right, FADE waits for the incoming page's fade (tab
## switch) or fades it out (back to the map), NONE hides at once.
func close(how: Transition = Transition.NONE, fade_out: bool = false) -> void:
	if not visible or closing:
		if not visible:
			_rest()
		return
	_stop()
	var w: float = _width()
	if UiFx.reduce_motion or not is_inside_tree() or how == Transition.NONE or position.x >= w - 1.0:
		_hide_now()
		return
	closing = true
	match how:
		Transition.PUSH:
			_tween = _slide_tween()
			_tween.tween_method(_set_x, position.x, -w * PARALLAX, SLIDE_S)
			_tween.tween_property(self, "modulate", Color(0.86, 0.87, 0.9), SLIDE_S)
		Transition.POP:
			_tween = _slide_tween()
			_tween.tween_method(_set_x, position.x, w, SLIDE_S * 0.9)
		_:
			_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			if fade_out:
				_tween.tween_property(self, "modulate:a", 0.0, FADE_S)
			else:
				_tween.tween_interval(FADE_S)
	_tween.finished.connect(_hide_now)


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


func _input(event: InputEvent) -> void:
	if not has_back or not visible or closing:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.index != 0:
			return
		if t.pressed:
			_swiping = false
			_swipe_x0 = t.position.x if _is_top() and t.position.x <= EDGE_PX else -1.0
			_swipe_t0 = Time.get_ticks_msec()
			_swipe_dx = 0.0
		elif _swiping:
			_end_swipe(t.position.x - _swipe_x0)
	elif event is InputEventScreenDrag and _swipe_x0 >= 0.0:
		var d := event as InputEventScreenDrag
		if d.index != 0:
			return
		var dx: float = d.position.x - _swipe_x0
		if not _swiping and dx > 12.0 and absf(d.relative.x) >= absf(d.relative.y):
			_swiping = true
			_stop()
			swipe_back_started.emit()
		if _swiping:
			_swipe_dx = maxf(0.0, dx)
			_place_swipe(_swipe_dx)
			get_viewport().set_input_as_handled()


## Fraction of the width a swipe back must cover to complete, given its speed
## in px/s (pure, for tests): a quick flick completes from a short distance.
static func swipe_completes(dx: float, width: float, speed: float) -> bool:
	return dx > width * 0.4 or (speed > 700.0 and dx > 24.0)


func _place_swipe(dx: float) -> void:
	var w: float = _width()
	_set_x(dx)
	if under != null:
		under._set_x(-w * PARALLAX * (1.0 - dx / w))
		under.modulate = Color(0.86, 0.87, 0.9).lerp(Color.WHITE, dx / w)


func _end_swipe(dx: float) -> void:
	_swiping = false
	_swipe_x0 = -1.0
	var w: float = _width()
	var secs: float = maxf(0.016, float(Time.get_ticks_msec() - _swipe_t0) / 1000.0)
	var done: bool = swipe_completes(dx, w, dx / secs)
	_tween = _slide_tween()
	_tween.tween_method(_place_swipe, maxf(0.0, dx), w if done else 0.0, SLIDE_S * 0.7)
	if done:
		UiFx.tick()
		_tween.finished.connect(func() -> void:
			under = null
			back_requested.emit())
	else:
		var below: UiPage = under
		_tween.finished.connect(func() -> void:
			under = null
			if below != null:
				below._hide_now())


func _is_top() -> bool:
	# The frontmost visible page among its siblings.
	var p: Node = get_parent()
	if p == null:
		return true
	for i in range(p.get_child_count() - 1, get_index(), -1):
		var c := p.get_child(i) as UiPage
		if c != null and c.visible and not c.closing:
			return false
	return true


func _slide_tween() -> Tween:
	return create_tween().set_parallel().set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)


func _set_x(x: float) -> void:
	offset_left = x
	offset_right = x


func _width() -> float:
	return size.x if size.x > 0.0 else get_viewport_rect().size.x


func _stop() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	closing = false


func _rest() -> void:
	_set_x(0.0)
	modulate = Color.WHITE


func _hide_now() -> void:
	_stop()
	visible = false
	_rest()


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
