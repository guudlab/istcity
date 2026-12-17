class_name WelcomePage
extends Control
## First-launch screen "Şehre katıl" (Kaan, 14 Dec 2026: no drawn shapes, our own
## logo). The real game map is the background: the camera circles slowly over
## the historic peninsula while soft gradients keep the logo (client/assets/brand/
## splash.png, the app icon and wordmark) and the join card readable.
## - "Misafir olarak keşfet" enters the game (the game already signed in anonymously).
## - "E-posta ile devam et" stays here: e-mail → 8-digit code → verified → enter.
##   A new e-mail is linked to the guest account; an e-mail that already has an
##   account (another device) signs in to that account instead.
## The game is never entered from the e-mail path before the code is verified.
## Apple/Google sign-in are not built and are not shown. Shown once per device.
## Motion (logo and card entrance, camera drift) is skipped with reduce-motion.

## Emitted with "email" (verified) or "guest" when the player is let in.
signal picked(how: String)

const LOGO := preload("res://assets/brand/splash.png")
## Camera drift while the screen is shown, degrees per second.
const ORBIT_DEG_S: float = 4.0
## Digits in the e-mail code Supabase sends (Auth → Email → "Email OTP Length", 8).
## The code is checked as soon as this many digits are typed.
const CODE_LENGTH: int = 8
## Shortest and longest code accepted by "Doğrula" (Supabase allows 6–10), so a
## changed dashboard setting never locks players out.
const CODE_MIN: int = 6
const CODE_MAX: int = 10

## Set by main.gd; null offline (the e-mail path then says so).
var auth: AuthService
## Set by main.gd: drifts slowly behind the screen; null in tests.
var camera: CameraController
## Current step: "choose", "email", "code" or "done".
var step: String = "choose"
## "link" (new e-mail on the guest account) or "login" (existing account).
var mode: String = "link"

var _logo: TextureRect
var _tag: Label
var _card: PanelContainer
var _body: VBoxContainer
var _margin: MarginContainer
var _email: LineEdit
var _code: LineEdit
var _message: Label
var _busy: bool = false
var _email_text: String = ""
var _t: float = 0.0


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
	if camera != null and not UiFx.reduce_motion:
		camera.rotate_by(ORBIT_DEG_S * delta)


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


## True when [param code] has exactly [constant CODE_LENGTH] digits: checked at once (pure, for tests).
static func code_complete(code: String) -> bool:
	var c := code.strip_edges()
	return c.length() == CODE_LENGTH and _digits(c)


## True when [param code] is [constant CODE_MIN]–[constant CODE_MAX] digits: worth sending (pure, for tests).
static func code_valid(code: String) -> bool:
	var c := code.strip_edges()
	return c.length() >= CODE_MIN and c.length() <= CODE_MAX and _digits(c)


static func _digits(c: String) -> bool:
	for ch in c:
		if ch < "0" or ch > "9":
			return false
	return true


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
	var hint := UiTheme.caption_label("E-postana %d haneli bir kod göndereceğiz." % CODE_LENGTH, UiTheme.FONT_BODY)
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
	var hint := UiTheme.caption_label("%s adresine gelen %d haneli kodu yaz." % [_email_value(), CODE_LENGTH], UiTheme.FONT_BODY)
	_body.add_child(hint)
	_code = _field("• ".repeat(CODE_LENGTH).strip_edges(), LineEdit.KEYBOARD_TYPE_NUMBER)
	_code.name = "CodeInput"
	_code.max_length = CODE_MAX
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
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_body.add_child(row)
	var t := UiTheme.title_label("Hoş geldin!")
	row.add_child(t)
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
	_set_busy(true, "Send" if step == "email" else "Resend")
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
	if not code_valid(_code.text):
		_say("Kod %d haneli olmalı." % CODE_LENGTH)
		return
	if auth == null:
		_say("Sunucuya bağlı değil.")
		return
	_set_busy(true, "Verify")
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
	if camera != null:
		camera.recenter()
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.35)
	tw.tween_callback(queue_free)


## Locks the card's buttons while a request runs; the button named [param spin]
## shows a spinner instead of its label (no "Bekle…" text, Kaan 16 Dec 2026).
func _set_busy(on: bool, spin: String = "") -> void:
	_busy = on
	for n in _body.find_children("*", "Button", true, false):
		var b := n as Button
		if on and b.name == spin:
			ButtonSpinner.start(b)
		elif ButtonSpinner.is_spinning(b):
			ButtonSpinner.stop(b)
		else:
			b.disabled = on
	if on and _message != null:
		_message.visible = false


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
	# Soft light at the top for the logo, a gentle shade at the bottom for the card;
	# the live map shows through in between.
	add_child(_gradient("TopFade", [Color(UiTheme.BACKGROUND, 1.0), Color(UiTheme.BACKGROUND, 0.92), Color(UiTheme.BACKGROUND, 0.0)], Control.PRESET_TOP_WIDE, 0.6))
	add_child(_gradient("BottomFade", [Color(0.06, 0.09, 0.18, 0.0), Color(0.06, 0.09, 0.18, 0.38)], Control.PRESET_BOTTOM_WIDE, 0.5))
	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTheme.SPACE_M)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(col)
	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.texture = LOGO
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_logo.custom_minimum_size = Vector2(0, 300)
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_logo)
	_tag = UiKit.text("İstanbul sokaklarında sanal mülk al, işletmeni büyüt.", UiTheme.FONT_CALLOUT, UiTheme.NAVY, true)
	_tag.name = "Tagline"
	_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_tag)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(gap)
	_card = PanelContainer.new()
	_card.name = "JoinCard"
	_card.add_theme_stylebox_override("panel", UiTheme.card())
	col.add_child(_card)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_card.add_child(_body)
	# §22.4: the virtual-ownership notice, under the card on the first screen.
	var notice := UiKit.text(AppConfig.VIRTUAL_NOTICE_SHORT, UiTheme.FONT_CAPTION, UiTheme.NAVY)
	notice.name = "VirtualNotice"
	notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(notice)
	_apply_margins(0.0)


func _gradient(node_name: String, colors: Array, preset: Control.LayoutPreset, height_ratio: float) -> TextureRect:
	var g := Gradient.new()
	g.colors = PackedColorArray(colors)
	g.offsets = PackedFloat32Array([0.0, 0.55, 1.0]) if colors.size() == 3 else PackedFloat32Array([0.0, 1.0])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)
	tex.width = 4
	tex.height = 64
	var r := TextureRect.new()
	r.name = node_name
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.set_anchors_and_offsets_preset(preset)
	if preset == Control.PRESET_TOP_WIDE:
		r.anchor_bottom = height_ratio
	else:
		r.anchor_top = 1.0 - height_ratio
	r.offset_top = 0
	r.offset_bottom = 0
	return r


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
	if _logo != null and size.y > 0.0:
		# Smaller logo on short screens so the card always fits.
		_logo.custom_minimum_size.y = clampf(size.y * 0.27, 200.0, 380.0)
	_apply_margins(KeyboardHelper.height)


## Entrance: the logo settles in from slightly larger, the tagline fades, the card
## rises; the map behind keeps drifting.
func _intro() -> void:
	if not is_inside_tree():
		return
	var tw := create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_logo.pivot_offset = _logo.size * 0.5
	_logo.modulate.a = 0.0
	_logo.scale = Vector2(1.08, 1.08)
	tw.tween_property(_logo, "modulate:a", 1.0, 0.6)
	tw.tween_property(_logo, "scale", Vector2.ONE, 0.9)
	_tag.modulate.a = 0.0
	tw.tween_property(_tag, "modulate:a", 1.0, 0.6).set_delay(0.35)
	_card.modulate.a = 0.0
	_card.pivot_offset = Vector2(_card.size.x * 0.5, _card.size.y)
	_card.scale = Vector2(0.96, 0.96)
	tw.tween_property(_card, "modulate:a", 1.0, 0.45).set_delay(0.6)
	tw.tween_property(_card, "scale", Vector2.ONE, 0.6).set_delay(0.6).set_trans(Tween.TRANS_QUINT)
