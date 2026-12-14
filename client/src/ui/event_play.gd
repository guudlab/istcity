class_name EventPlay
extends Control
## The business event mini-game (architecture §17.3, §17.7): a card over a dimmed screen with
## a timer, the order cards to tap (each prepares for a few seconds, one at a time, like a real
## counter) and "Bitir". [EventRun] keeps the timing; the server checks it again and pays the
## reward through [BusinessService]. Emits [signal finished] once with the server's answer, or
## {"result": "cancelled"} / {"result": "event_expired"} when the player leaves or runs out of time.

signal finished(result: Dictionary)

var service: BusinessService
## Clock for [EventRun]; tests replace it.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
var run: EventRun
var event_id: String = ""
var sending: bool = false

var _card: PanelContainer
var _title: Label
var _hint: Label
var _timer: Label
var _timer_bar: ProgressBar
var _orders: GridContainer
var _finish: Button
var _cancel: Button
var _task_name: String = "sipariş"
var _order_buttons: Array[Button] = []
var _order_bars: Array[ProgressBar] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	visible = false
	var scrim := ColorRect.new()
	scrim.color = Color(0.06, 0.09, 0.18, 0.55)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_card = PanelContainer.new()
	_card.name = "Card"
	_card.custom_minimum_size = Vector2(640, 0)
	var sb := UiTheme.with_shadow(UiTheme.box(Color.WHITE, UiTheme.RADIUS_L), 20, 0.2)
	sb.set_content_margin_all(UiTheme.SPACE_L)
	_card.add_theme_stylebox_override("panel", sb)
	center.add_child(_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_card.add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	_title = UiKit.text("", UiTheme.FONT_TITLE, UiTheme.NAVY, true)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_title)
	_timer = UiKit.text("2:00", UiTheme.FONT_TITLE, UiTheme.CORAL, true)
	_timer.name = "Timer"
	top.add_child(_timer)
	_timer_bar = ProgressBar.new()
	_timer_bar.show_percentage = false
	_timer_bar.max_value = 1.0
	_timer_bar.custom_minimum_size = Vector2(0, 10)
	_timer_bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 5))
	_timer_bar.add_theme_stylebox_override("fill", UiTheme.box(UiTheme.CORAL, 5))
	v.add_child(_timer_bar)
	_hint = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_hint)
	_orders = GridContainer.new()
	_orders.name = "Orders"
	_orders.columns = 3
	_orders.add_theme_constant_override("h_separation", UiTheme.SPACE_S)
	_orders.add_theme_constant_override("v_separation", UiTheme.SPACE_S)
	v.add_child(_orders)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTheme.SPACE_S)
	v.add_child(actions)
	_cancel = Button.new()
	_cancel.name = "Cancel"
	_cancel.text = "Vazgeç"
	UiTheme.style_button(_cancel, "ghost", UiTheme.FONT_CALLOUT)
	_cancel.pressed.connect(func() -> void: _end({"result": "cancelled"}))
	actions.add_child(_cancel)
	_finish = Button.new()
	_finish.name = "Finish"
	_finish.text = "Bitir"
	_finish.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_button(_finish, "success", UiTheme.FONT_CALLOUT)
	_finish.add_theme_font_override("font", UiTheme.bold_font())
	_finish.pressed.connect(_on_finish)
	UiFx.attach_press(_finish)
	actions.add_child(_finish)


## Starts the mini-game for a started event.
func play(p_event_id: String, tasks: int, window_s: float, min_s: float, title: String, task_name: String, reward: int) -> void:
	event_id = p_event_id
	_task_name = task_name
	run = EventRun.start(tasks, window_s, min_s, clock.call())
	sending = false
	_title.text = title
	_hint.text = "Her %se dokun, hazırlanmasını bekle. Hepsi hazır olunca Bitir. Ödül: +%s Akçe" % [task_name, PropertyInfo.group_thousands(reward)]
	for c in _orders.get_children():
		c.queue_free()
	_order_buttons.clear()
	_order_bars.clear()
	for i in tasks:
		_orders.add_child(_order_card(i))
	visible = true
	UiFx.pop_in(_card)
	_update()


func _order_card(i: int) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := Button.new()
	b.name = "Order%d" % i
	b.text = "%s %d" % [_task_name.capitalize(), i + 1]
	b.custom_minimum_size = Vector2(176, 120)
	UiTheme.style_button(b, "secondary", UiTheme.FONT_BODY)
	b.add_theme_font_override("font", UiTheme.bold_font())
	b.pressed.connect(func() -> void: tap(i))
	UiFx.attach_press(b)
	v.add_child(b)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.custom_minimum_size = Vector2(0, 8)
	bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 4))
	bar.add_theme_stylebox_override("fill", UiTheme.box(UiTheme.SUCCESS, 4))
	v.add_child(bar)
	_order_buttons.append(b)
	_order_bars.append(bar)
	return v


## Taps order [param i] (also used by tests).
func tap(i: int) -> void:
	if run != null and run.tap(i, clock.call()):
		UiFx.tick()
	_update()


func _process(_delta: float) -> void:
	if visible and run != null:
		_update()


func _update() -> void:
	if run == null:
		return
	var now: float = clock.call()
	var left: float = run.time_left(now)
	_timer.text = "%d:%02d" % [int(left) / 60, int(left) % 60]
	_timer_bar.value = left / run.window_s if run.window_s > 0.0 else 0.0
	var busy: bool = run.busy(now)
	for i in _order_buttons.size():
		var p: float = run.progress(i, now)
		_order_bars[i].value = p
		var b: Button = _order_buttons[i]
		if p >= 1.0:
			b.text = "Hazır ✓"
			b.disabled = true
		elif p > 0.0:
			b.text = "Hazırlanıyor…"
			b.disabled = true
		else:
			b.disabled = busy or left <= 0.0
	_finish.disabled = sending or not run.can_finish(now)
	_finish.text = "Gönderiliyor…" if sending else "Bitir"
	if run.failed(now) and not sending:
		_end({"result": "event_expired"})


func _on_finish() -> void:
	if run == null or sending or not run.can_finish(clock.call()) or service == null:
		return
	sending = true
	_update()
	var r: Dictionary = await service.complete_event(event_id)
	sending = false
	if str(r["result"]) == "too_fast":
		_hint.text = BusinessService.message_for(r)
		return
	_end(r)


func _end(r: Dictionary) -> void:
	if not visible:
		return
	visible = false
	run = null
	finished.emit(r)
