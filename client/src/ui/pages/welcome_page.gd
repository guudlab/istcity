class_name WelcomePage
extends Control
## First-launch screen "Şehre katıl" (all-screens mockup, reworked for Kaan 14 Dec
## 2026: "canlı, eğlenceli"). A sky with drifting clouds and a sun glow, the
## iCityLive wordmark bouncing in letter by letter, and a living mini city
## ([WelcomeCity]) that builds itself, with cars, trees, a hopping location pin and
## coins when a building is tapped. Below it the join card:
## - "Misafir olarak keşfet" enters the game (the game already signed in anonymously).
## - "E-posta ile devam et" stays here: e-mail → 6-digit code → verified → enter.
##   A new e-mail is linked to the guest account; an e-mail that already has an
##   account (another device) signs in to that account instead.
## The screen never lets the player into the game from the e-mail path before the
## code is verified. Apple/Google sign-in are not built and are not shown.
## Shown once per device. Motion is skipped with [member UiFx.reduce_motion].

## Emitted with "email" (verified) or "guest" when the player is let in.
signal picked(how: String)

const SKY_TOP := Color("7fd3f0")
const SKY_BOTTOM := Color("c9f0e6")
const BG_SHADER := preload("res://src/ui/shaders/welcome_bg.gdshader")
const CONFETTI: Array[Color] = [Color("e8455b"), Color("ffc93c"), Color("21b0a4"), Color("2f86d6"), Color("7c5cd6")]

## Set by main.gd; null offline (the e-mail path then says so).
var auth: AuthService
## Current step: "choose", "email", "code" or "done".
var step: String = "choose"
## "link" (new e-mail on the guest account) or "login" (existing account).
var mode: String = "link"

var _bg_mat: ShaderMaterial
var _clouds: Control
var _letters: Array[Label] = []
var _tag: Label
var _city: WelcomeCity
var _card: PanelContainer
var _body: VBoxContainer
var _margin: MarginContainer
var _email: LineEdit
var _code: LineEdit
var _message: Label
var _busy: bool = false
var _email_text: String = ""
var _t: float = 0.0
var _confetti: Array[Dictionary] = []
var _fx: Control


func _ready() -> void:
	name = "WelcomePage"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	_build()
	resized.connect(_on_resized)
	_on_resized()
	EventBus.keyboard_height_changed.connect(_on_keyboard)
	show_step("choose")
	if not UiFx.reduce_motion:
		_intro.call_deferred()


func _process(delta: float) -> void:
	_t += delta
	if _clouds != null:
		_clouds.queue_redraw()
	if not _confetti.is_empty():
		var i: int = _confetti.size() - 1
		while i >= 0:
			var c: Dictionary = _confetti[i]
			c["v"] = (c["v"] as Vector2) + Vector2(0, 700.0) * delta
			c["pos"] = (c["pos"] as Vector2) + (c["v"] as Vector2) * delta
			c["rot"] = float(c["rot"]) + float(c["spin"]) * delta
			if (c["pos"] as Vector2).y > size.y + 40.0:
				_confetti.remove_at(i)
			i -= 1
		_fx.queue_redraw()


## Shows the card content for [param s] ("choose", "email", "code", "done").
func show_step(s: String) -> void:
	step = s
	UiPage.clear(_body)
	_message = null
	match s:
		"choose":
			_build_choose()
		"email":
			_build_email()
		"code":
			_build_code()
		"done":
			_build_done()
	if not UiFx.reduce_motion and is_inside_tree() and _t > 0.5:
		UiFx.pop_in(_body)


## True when [param code] is a complete 6-digit code (pure, for tests).
static func code_complete(code: String) -> bool:
	var c := code.strip_edges()
	return c.length() == 6 and c.is_valid_int()


func _build_choose() -> void:
	_body.add_child(UiTheme.title_label("Şehre katıl"))
	var email := _button("E-posta ile devam et", "primary", func() -> void: show_step("email"))
	email.name = "Email"
	email.icon = UiKit.icon("mail_01")
	email.add_theme_constant_override("icon_max_width", 36)
	var guest := _button("Misafir olarak keşfet", "ghost", func() -> void: _enter("guest"))
	guest.name = "Guest"
	var note := UiTheme.caption_label("Misafir olarak da mülk alabilirsin. E-posta bağlarsan hesabın telefon değişince de kalır.", UiTheme.FONT_CAPTION + 2)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(note)
	var credit := UiTheme.caption_label("Harita verisi " + AppConfig.OSM_ATTRIBUTION, UiTheme.FONT_CAPTION - 2)
	credit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(credit)


func _build_email() -> void:
	_body.add_child(_back_row("E-posta ile devam et", "choose"))
	var hint := UiTheme.caption_label("E-postana 6 haneli bir kod göndereceğiz.", UiTheme.FONT_BODY)
	_body.add_child(hint)
	_email = _field("ornek@eposta.com", LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS)
	_email.name = "EmailInput"
	_email.text_submitted.connect(func(_x: String) -> void: _on_send())
	_body.add_child(_email)
	_add_message()
	var send := _button("Kod gönder", "primary", _on_send)
	send.name = "Send"
	if not is_inside_tree():
		return
	_email.grab_focus.call_deferred()


func _build_code() -> void:
	_body.add_child(_back_row("Kodu gir", "email"))
	var hint := UiTheme.caption_label("%s adresine gelen 6 haneli kodu yaz." % _email_value(), UiTheme.FONT_BODY)
	_body.add_child(hint)
	_code = _field("• • • • • •", LineEdit.KEYBOARD_TYPE_NUMBER)
	_code.name = "CodeInput"
	_code.max_length = 6
	_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code.add_theme_font_size_override("font_size", UiTheme.FONT_TITLE)
	_code.text_changed.connect(func(tx: String) -> void:
		if code_complete(tx) and not _busy:
			_on_verify())
	_code.text_submitted.connect(func(_x: String) -> void: _on_verify())
	_body.add_child(_code)
	_add_message()
	var ok := _button("Doğrula", "primary", _on_verify)
	ok.name = "Verify"
	var again := _button("Kodu tekrar gönder", "ghost", _on_send)
	again.name = "Resend"
	if is_inside_tree():
		_code.grab_focus.call_deferred()


func _build_done() -> void:
	var t := UiTheme.title_label("Hoş geldin!")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(t)
	var note := UiTheme.caption_label("Hesabın e-postana bağlı. Şehir seni bekliyor.", UiTheme.FONT_BODY)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(note)


func _email_value() -> String:
	return _email_text


func _on_send() -> void:
	if _busy:
		return
	if step == "email":
		_email_text = _email.text.strip_edges()
	if not AccountSheet.looks_like_email(_email_text):
		_say(AccountSheet.error_text("email_address_invalid"))
		return
	if auth == null:
		_say("Sunucuya bağlı değil. Şimdilik misafir olarak keşfedebilirsin.")
		return
	_set_busy(true)
	var err: String = ""
	if mode == "login":
		err = await auth.start_email_login(_email_text)
	else:
		err = await auth.start_email_link(_email_text)
		if err == "email_exists":
			# The e-mail already has an account (another device): sign in to it instead.
			mode = "login"
			err = await auth.start_email_login(_email_text)
	_set_busy(false)
	if not err.is_empty():
		_say(AccountSheet.error_text(err))
		return
	UiFx.tick()
	if step != "code":
		show_step("code")
	_say("Kod gönderildi.", true)


func _on_verify() -> void:
	if _busy or _code == null:
		return
	if not code_complete(_code.text):
		_say("Kod 6 haneli olmalı.")
		return
	if auth == null:
		_say("Sunucuya bağlı değil.")
		return
	_set_busy(true)
	var err: String = ""
	if mode == "login":
		err = await auth.verify_email_login(_email_text, _code.text)
	else:
		err = await auth.verify_email_code(_email_text, _code.text)
	_set_busy(false)
	if not err.is_empty():
		_say(AccountSheet.error_text(err))
		_shake(_code)
		return
	show_step("done")
	_burst()
	UiFx.tick()
	if UiFx.reduce_motion or not is_inside_tree():
		_enter("email")
		return
	get_tree().create_timer(1.4).timeout.connect(_enter.bind("email"))


func _enter(how: String) -> void:
	if is_queued_for_deletion():
		return
	UiFx.tick()
	UiFx.set_welcomed()
	picked.emit(how)
	set_process(false)
	if UiFx.reduce_motion or not is_inside_tree():
		queue_free()
		return
	var tw := create_tween().set_parallel()
	tw.tween_property(self, "modulate:a", 0.0, 0.35)
	tw.tween_property(_city, "scale", Vector2(1.15, 1.15), 0.35)
	tw.chain().tween_callback(queue_free)


func _set_busy(on: bool) -> void:
	_busy = on
	for b in _body.find_children("*", "Button", true, false):
		(b as Button).disabled = on
	if on:
		_say("Bekle…", true)


func _say(t: String, good: bool = false) -> void:
	if _message == null:
		return
	_message.add_theme_color_override("font_color", UiTheme.SUBTLE if good else UiTheme.CORAL)
	UiFx.show_text(_message, t)


func _add_message() -> void:
	_message = UiKit.text("", UiTheme.FONT_BODY, UiTheme.CORAL, true)
	_message.name = "Message"
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	_body.add_child(_message)


func _shake(c: Control) -> void:
	if UiFx.reduce_motion or not c.is_inside_tree():
		return
	var tw := c.create_tween()
	for k in 4:
		tw.tween_property(c, "position:x", c.position.x + (10.0 if k % 2 == 0 else -10.0), 0.05)
	tw.tween_property(c, "position:x", c.position.x, 0.05)


func _button(text: String, kind: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	UiTheme.style_button(b, kind)
	b.add_theme_font_override("font", UiTheme.bold_font())
	b.pressed.connect(on_press)
	UiFx.attach_press(b)
	_body.add_child(b)
	return b


func _field(placeholder: String, kb: LineEdit.VirtualKeyboardType) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.virtual_keyboard_type = kb
	e.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 8)
	e.add_theme_font_size_override("font_size", UiTheme.FONT_CALLOUT)
	var sb := UiTheme.box(UiTheme.FILL, UiTheme.RADIUS_S)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	var focus := sb.duplicate() as StyleBoxFlat
	focus.border_color = Color("21b0a4")
	focus.set_border_width_all(3)
	e.add_theme_stylebox_override("normal", sb)
	e.add_theme_stylebox_override("focus", focus)
	e.add_theme_color_override("font_color", UiTheme.NAVY)
	e.add_theme_color_override("font_placeholder_color", UiTheme.SUBTLE)
	e.add_theme_color_override("caret_color", UiTheme.NAVY)
	return e


func _back_row(title: String, back_to: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_S)
	var back := Button.new()
	back.name = "Back"
	back.icon = UiKit.icon("arrow_left_01")
	back.flat = true
	back.add_theme_constant_override("icon_max_width", 36)
	back.custom_minimum_size = Vector2(UiTheme.TOUCH_MIN, UiTheme.TOUCH_MIN)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		back.add_theme_color_override(st, UiTheme.NAVY)
	back.pressed.connect(func() -> void:
		if back_to == "choose":
			mode = "link"
		show_step(back_to))
	h.add_child(back)
	var t := UiTheme.title_label(title)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(t)
	return h


func _build() -> void:
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = SKY_TOP
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_mat = ShaderMaterial.new()
	_bg_mat.shader = BG_SHADER
	_bg_mat.set_shader_parameter("top_color", SKY_TOP)
	_bg_mat.set_shader_parameter("bottom_color", SKY_BOTTOM)
	_bg_mat.set_shader_parameter("speed", 0.0 if UiFx.reduce_motion else 1.0)
	bg.material = _bg_mat
	add_child(bg)
	_clouds = Control.new()
	_clouds.name = "Clouds"
	_clouds.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_clouds.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clouds.draw.connect(_draw_sky)
	add_child(_clouds)

	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTheme.SPACE_M)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(col)
	var word := HBoxContainer.new()
	word.name = "Wordmark"
	word.alignment = BoxContainer.ALIGNMENT_CENTER
	word.add_theme_constant_override("separation", 0)
	word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(word)
	for i in "iCityLive".length():
		var ch: String = "iCityLive"[i]
		var l := UiKit.text(ch, 76, UiTheme.NAVY if i < 5 else UiTheme.CORAL, true)
		l.add_theme_color_override("font_outline_color", Color.WHITE)
		l.add_theme_constant_override("outline_size", 14)
		word.add_child(l)
		_letters.append(l)
	_tag = UiKit.text("Gerçek İstanbul sokaklarında mülk al, işletmeni büyüt.", UiTheme.FONT_CALLOUT, UiTheme.NAVY)
	_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_tag)
	_city = WelcomeCity.new()
	_city.name = "City"
	_city.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_city.custom_minimum_size = Vector2(0, 220)
	_city.building_tapped.connect(UiFx.tick)
	col.add_child(_city)
	_card = PanelContainer.new()
	_card.name = "JoinCard"
	_card.add_theme_stylebox_override("panel", UiTheme.card())
	col.add_child(_card)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_card.add_child(_body)
	_fx = Control.new()
	_fx.name = "Confetti"
	_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.draw.connect(_draw_confetti)
	add_child(_fx)
	_apply_margins(0.0)


func _apply_margins(keyboard: float) -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = UiTheme.page_side(get_viewport_rect().size.x)
	_margin.add_theme_constant_override("margin_left", int(maxf(side, ins.x + UiTheme.SPACE_M)))
	_margin.add_theme_constant_override("margin_right", int(maxf(side, ins.z + UiTheme.SPACE_M)))
	_margin.add_theme_constant_override("margin_top", UiTheme.SPACE_L + int(ins.y))
	_margin.add_theme_constant_override("margin_bottom", int(maxf(float(UiTheme.SPACE_L) + ins.w, keyboard + UiTheme.SPACE_M)))


func _on_keyboard(h: float) -> void:
	_apply_margins(h)


func _on_resized() -> void:
	if _bg_mat != null and size.x > 0.0:
		_bg_mat.set_shader_parameter("rect_size", size)
	_apply_margins(KeyboardHelper.height)


## Entrance: letters drop in with a bounce, the tagline fades, the card springs up.
## The city builds itself (see [WelcomeCity]).
func _intro() -> void:
	if not is_inside_tree():
		return
	var tw := create_tween().set_parallel()
	for i in _letters.size():
		var l: Label = _letters[i]
		l.modulate.a = 0.0
		l.pivot_offset = Vector2(l.size.x * 0.5, l.size.y)
		l.scale = Vector2(0.3, 0.3)
		var d: float = 0.1 + 0.06 * float(i)
		tw.tween_property(l, "modulate:a", 1.0, 0.2).set_delay(d)
		tw.tween_property(l, "scale", Vector2.ONE, 0.5).set_delay(d).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_tag.modulate.a = 0.0
	tw.tween_property(_tag, "modulate:a", 1.0, 0.5).set_delay(0.8)
	_card.modulate.a = 0.0
	_card.pivot_offset = Vector2(_card.size.x * 0.5, _card.size.y)
	_card.scale = Vector2(0.9, 0.9)
	tw.tween_property(_card, "modulate:a", 1.0, 0.35).set_delay(1.6)
	tw.tween_property(_card, "scale", Vector2.ONE, 0.6).set_delay(1.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(_wave)


## Every few seconds a letter of the wordmark hops (a little life while waiting).
func _wave() -> void:
	if UiFx.reduce_motion or not is_inside_tree():
		return
	var tw := create_tween().set_loops()
	tw.tween_interval(2.6)
	for l: Label in _letters:
		tw.tween_property(l, "scale", Vector2(1.0, 1.18), 0.08)
		tw.tween_property(l, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _draw_sky() -> void:
	var w: float = size.x
	var h: float = size.y
	# Sun glow top-right.
	var sun := Vector2(w * 0.82, h * 0.1)
	for k in 5:
		_clouds.draw_circle(sun, w * (0.05 + 0.05 * float(k)), Color(1.0, 0.95, 0.7, 0.16))
	_clouds.draw_circle(sun, w * 0.06, Color(1.0, 0.92, 0.55, 0.9))
	# Clouds drift right and wrap around.
	for i in 4:
		var speed: float = 14.0 + 6.0 * float(i)
		var x: float = fmod(float(i) * w * 0.37 + _t * speed, w + 300.0) - 150.0
		var y: float = h * (0.17 + 0.07 * float(i % 3))
		var s: float = 1.0 - 0.15 * float(i % 2)
		var c := Color(1, 1, 1, 0.85)
		_clouds.draw_circle(Vector2(x, y), 34.0 * s, c)
		_clouds.draw_circle(Vector2(x + 38.0 * s, y - 14.0 * s), 42.0 * s, c)
		_clouds.draw_circle(Vector2(x + 80.0 * s, y), 32.0 * s, c)
		_clouds.draw_rect(Rect2(x, y - 2.0, 80.0 * s, 32.0 * s), c)


func _burst() -> void:
	if UiFx.reduce_motion:
		return
	var rng := RandomNumberGenerator.new()
	var from := Vector2(size.x * 0.5, size.y * 0.55)
	for i in 80:
		var a: float = -PI * 0.5 + rng.randf_range(-1.1, 1.1)
		_confetti.append({"pos": from, "v": Vector2(cos(a), sin(a)) * rng.randf_range(600.0, 1300.0),
			"rot": rng.randf() * TAU, "spin": rng.randf_range(-8.0, 8.0), "color": CONFETTI[i % CONFETTI.size()]})


func _draw_confetti() -> void:
	for c: Dictionary in _confetti:
		_fx.draw_set_transform(c["pos"], float(c["rot"]), Vector2.ONE)
		_fx.draw_rect(Rect2(-7, -4, 14, 8), c["color"])
	_fx.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
