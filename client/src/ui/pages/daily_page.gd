class_name DailyPage
extends UiPage
## "Günlük" (architecture §20.8): the 7-day login streak with today's reward, the three daily
## tasks with progress from the server, and the day's bonus after all three. Opens once a day
## after loading and from the calendar button in the top bar. Every amount comes from the
## server; offline the page says so instead of showing rewards.

var service: EngagementService
var wallet: WalletService
## Phone reminders (§20.5): the permission prompt follows the first streak claim.
var phone: PhoneNotifications

var _note: Label
var _streak_title: Label
var _days: HBoxContainer
var _streak_btn: Button
var _tasks: VBoxContainer
var _bonus_box: VBoxContainer
var _data: Dictionary = {}
var _busy: bool = false


func _init() -> void:
	page_id = "daily"
	title = "Günlük"
	has_back = true


func build() -> void:
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)

	body.add_child(UiKit.section("Giriş serisi"))
	var card := UiKit.group_card()
	card.name = "Streak"
	body.add_child(card)
	var rows := UiKit.rows_of(card)
	rows.add_theme_constant_override("separation", UiTheme.SPACE_S)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTheme.SPACE_M)
	rows.add_child(head)
	head.add_child(UiKit.icon_tile("fire", Color.WHITE, UiTheme.CORAL, 64))
	var hv := VBoxContainer.new()
	hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hv.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(hv)
	_streak_title = UiKit.text("", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	_streak_title.name = "StreakTitle"
	hv.add_child(_streak_title)
	hv.add_child(UiKit.text("Her gün gir, 7. gün büyük ödül.", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE))
	_days = HBoxContainer.new()
	_days.name = "Days"
	_days.add_theme_constant_override("separation", 6)
	rows.add_child(_days)
	_streak_btn = Button.new()
	_streak_btn.name = "ClaimStreak"
	UiTheme.style_button(_streak_btn, "primary", UiTheme.FONT_CALLOUT - 2)
	_streak_btn.pressed.connect(_on_streak)
	UiFx.attach_press(_streak_btn)
	rows.add_child(_streak_btn)
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, UiTheme.SPACE_XS)
	rows.add_child(pad)

	body.add_child(UiKit.section("Günlük görevler"))
	var tcard := UiKit.group_card()
	tcard.name = "Tasks"
	body.add_child(tcard)
	_tasks = UiKit.rows_of(tcard)
	_bonus_box = VBoxContainer.new()
	_bonus_box.name = "Bonus"
	body.add_child(_bonus_box)


func refresh() -> void:
	if service == null:
		show_daily({"result": "offline"})
		return
	UiFx.show_text(_note, "")
	UiKit.show_skeleton(_tasks, 3)
	show_daily(await service.daily())


## Renders a GET /v1/me/daily answer (also used by tests).
func show_daily(r: Dictionary) -> void:
	for box: Node in [_tasks, _days, _bonus_box]:
		_wipe(box)
	if str(r.get("result", "ok")) != "ok":
		_data = {}
		UiFx.show_text(_note, EngagementService.message_for(r))
		_streak_title.text = "Seri"
		_streak_btn.visible = false
		_tasks.add_child(UiKit.empty_state("calendar_03", "Görevler yüklenemedi", "Bağlantı gelince bugünün görevleri burada."))
		return
	_data = r
	UiFx.show_text(_note, "")
	var streak: Dictionary = r.get("streak", {})
	_streak_title.text = EngagementView.streak_title(streak)
	for d: Dictionary in EngagementView.streak_days(streak):
		_days.add_child(_day_tile(d))
	_streak_btn.visible = true
	_streak_btn.text = EngagementView.streak_button(streak)
	_streak_btn.disabled = bool(streak.get("claimed_today", false))
	var tasks: Array = r.get("tasks", [])
	if tasks.is_empty():
		_tasks.add_child(UiKit.empty_state("calendar_03", "Bugün görev yok", "İlk binanı alınca görevler gelir."))
	for k in tasks.size():
		if k > 0:
			_tasks.add_child(UiKit.hairline())
		_tasks.add_child(_task_row(tasks[k]))
	var bonus: Dictionary = r.get("bonus", {})
	if not tasks.is_empty():
		var card := UiKit.group_card()
		UiKit.rows_of(card).add_child(_claim_row("gift", "Günün sandığı",
			"Alındı" if bool(bonus.get("claimed", false)) else "Üç görevi bitir, sandığı aç",
			int(bonus.get("reward", 0)), bool(bonus.get("ready", false)), bool(bonus.get("claimed", false)), _on_bonus, -1.0))
		_bonus_box.add_child(card)


## Removes the old rows at once, so the new ones keep their names (Task_1, Day_3).
static func _wipe(c: Node) -> void:
	for n in c.get_children():
		c.remove_child(n)
		n.queue_free()


func _day_tile(d: Dictionary) -> Control:
	var state: String = str(d["state"])
	var p := PanelContainer.new()
	p.name = "Day_%d" % int(d["day"])
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg: Color = UiTheme.FILL
	var fg: Color = UiTheme.TEXT
	if state == "done" or state == "claimed":
		bg = UiTheme.NAVY
		fg = Color.WHITE
	var sb := UiTheme.box(bg, UiTheme.RADIUS_S)
	sb.content_margin_top = UiTheme.SPACE_XS
	sb.content_margin_bottom = UiTheme.SPACE_XS
	if state == "today":
		sb.border_color = UiTheme.CORAL
		sb.set_border_width_all(4)
	p.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var day := UiKit.text("%d. gün" % int(d["day"]), UiTheme.FONT_CAPTION - 2, fg)
	day.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(day)
	var amt := UiKit.text(PropertyInfo.group_thousands(int(d["amount"])), UiTheme.FONT_CAPTION, fg, true)
	amt.name = "Amount"
	amt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(amt)
	return p


func _task_row(t: Dictionary) -> Control:
	var slot: int = int(t.get("slot", 0))
	var target: int = int(t.get("target", 1))
	var progress: int = int(t.get("progress", 0))
	var claimed: bool = bool(t.get("claimed", false))
	var row := _claim_row(EngagementView.task_icon(str(t.get("kind", ""))), EngagementView.task_title(str(t.get("kind", "")), target),
		EngagementView.progress_text(progress, target), int(t.get("reward", 0)), progress >= target and not claimed, claimed,
		func() -> void: _on_task(slot), float(progress) / float(maxi(1, target)))
	row.name = "Task_%d" % slot
	return row


## A row with an icon, a title, a line (with a progress bar when [param fill] ≥ 0) and a
## claim button: "Al" when ready, the reward when not, a check when claimed.
func _claim_row(icon_name: String, title_text: String, line: String, reward: int, ready: bool, claimed: bool, on_claim: Callable, fill: float) -> Control:
	var h := HBoxContainer.new()
	h.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 24)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	h.add_child(UiKit.icon_tile(icon_name, UiTheme.NAVY if not claimed else Color.WHITE, UiTheme.FILL if not claimed else UiTheme.SUCCESS, 56))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 4)
	h.add_child(v)
	var t := UiKit.text(title_text, UiTheme.FONT_CALLOUT - 4, UiTheme.TEXT, true)
	t.name = "Title"
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(t)
	if fill >= 0.0:
		var bar := ProgressBar.new()
		bar.name = "Bar"
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 10)
		bar.max_value = 1.0
		bar.value = clampf(fill, 0.0, 1.0)
		bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 5))
		bar.add_theme_stylebox_override("fill", UiTheme.box(UiTheme.SUCCESS if fill >= 1.0 else UiTheme.CORAL, 5))
		v.add_child(bar)
	var s := UiKit.text(line, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	s.name = "Line"
	v.add_child(s)
	var b := Button.new()
	b.name = "Claim"
	b.custom_minimum_size = Vector2(150, UiTheme.TOUCH_MIN - 12)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if claimed:
		b.text = "Alındı"
		UiTheme.style_button(b, "ghost", UiTheme.FONT_BODY)
		b.disabled = true
	elif ready:
		b.text = "Al " + EngagementView.reward_text(reward).trim_prefix("+").trim_suffix(" Akçe")
		UiTheme.style_button(b, "success", UiTheme.FONT_BODY)
		b.pressed.connect(on_claim)
		UiFx.attach_press(b)
	else:
		b.text = EngagementView.reward_text(reward).trim_suffix(" Akçe")
		UiTheme.style_button(b, "ghost", UiTheme.FONT_BODY)
		b.disabled = true
	h.add_child(b)
	return h


func _on_streak() -> void:
	await _claim(func() -> Dictionary: return await service.claim_streak(), true)


func _on_task(slot: int) -> void:
	await _claim(func() -> Dictionary: return await service.claim_task(slot))


func _on_bonus() -> void:
	await _claim(func() -> Dictionary: return await service.claim_bonus())


func _claim(call: Callable, streak: bool = false) -> void:
	if service == null or _busy:
		return
	_busy = true
	var r: Dictionary = await call.call()
	_busy = false
	if str(r["result"]) != "ok":
		UiFx.show_text(_note, EngagementService.message_for(r))
		return
	if wallet != null and r.has("balance"):
		wallet.apply_balance(int(r["balance"]))
	show_daily(await service.daily())
	var text: String = "%s ve %d XP kazandın." % [EngagementView.reward_text(int(r.get("amount", 0))), int(r.get("xp", 0))]
	if streak and phone != null and phone.ask_permission_once():
		text += " Hatırlatma göndermek için bildirim izni istiyoruz."
	UiFx.show_text(_note, text)
