class_name AccountSheet
extends Control
## "Hesap" button under "Grafik" (TECHNICAL_ARCHITECTURE.md §14.7). Every player
## starts as an anonymous guest; this card links an email with an 8-digit code so
## the account survives a reinstall. Created by main.gd only when a backend is
## configured. Joins [MapInputBlockers] so taps on it never select a building.

const NAVY := Color(0.10, 0.16, 0.33)
const ERROR_TEXT: Dictionary = {
	"email_exists": "Bu e-posta başka bir hesaba bağlı.",
	"email_address_invalid": "E-posta adresi geçersiz.",
	"validation_failed": "E-posta adresi geçersiz.",
	"otp_expired": "Kod geçersiz ya da süresi dolmuş.",
	"over_email_send_rate_limit": "Çok sık denendi, biraz sonra tekrar dene.",
	"over_request_rate_limit": "Çok sık denendi, biraz sonra tekrar dene.",
	"offline": "Sunucuya ulaşılamıyor.",
}

var auth: AuthService

var _button: Button
var _card: PanelContainer
var _status: Label
var _email: LineEdit
var _code: LineEdit
var _send: Button
var _verify: Button
var _message: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if auth != null:
		auth.session_changed.connect(func(_s: AuthSession) -> void: _refresh())
	_refresh()


## Opens or closes the card.
func toggle() -> void:
	_card.visible = not _card.visible
	UiFx.show_text(_message, "")
	_refresh()


## One line describing the account for [param s] (null = not signed in yet).
static func status_text(s: AuthSession) -> String:
	if s == null:
		return "Henüz giriş yapılmadı."
	if s.is_anonymous or s.email.is_empty():
		return "Misafir hesap. E-posta bağlarsan hesabın telefon değişince de kalır."
	return "Bağlı e-posta: " + s.email


## Turkish text for an auth error [param code] from [AuthService].
static func error_text(code: String) -> String:
	return str(ERROR_TEXT.get(code, "Bir sorun oldu (" + code + ")."))


## True when [param email] looks like an address worth sending to the server.
static func looks_like_email(email: String) -> bool:
	var e := email.strip_edges()
	var at := e.find("@")
	return at > 0 and e.find(".", at) > at + 1 and not e.ends_with(".") and e.find(" ") == -1


func _on_send() -> void:
	var email := _email.text
	if not looks_like_email(email):
		UiFx.show_text(_message, error_text("email_address_invalid"))
		return
	_set_busy(true, _send)
	var err: String = await auth.start_email_link(email)
	_set_busy(false)
	if err.is_empty():
		UiFx.show_text(_message, "Kod gönderildi. E-postandaki %d haneli kodu yaz." % WelcomePage.CODE_LENGTH)
		_code.visible = true
		_verify.visible = true
	else:
		UiFx.show_text(_message, error_text(err))


func _on_verify() -> void:
	_set_busy(true, _verify)
	var err: String = await auth.verify_email_code(_email.text, _code.text)
	_set_busy(false)
	if err.is_empty():
		UiFx.show_text(_message, "E-posta bağlandı.")
		_code.text = ""
		_code.visible = false
		_verify.visible = false
	else:
		UiFx.show_text(_message, error_text(err))
	_refresh()


## Locks both buttons while a request runs; [param spin] shows a spinner instead of
## its label (no "Bekle…" text, Kaan 16 Dec 2026).
func _set_busy(busy: bool, spin: Button = null) -> void:
	for b: Button in [_send, _verify]:
		if busy and b == spin:
			ButtonSpinner.start(b)
		elif ButtonSpinner.is_spinning(b):
			ButtonSpinner.stop(b)
		else:
			b.disabled = busy
	if busy:
		UiFx.show_text(_message, "")


func _refresh() -> void:
	if _status == null:
		return
	var s: AuthSession = auth.current() if auth != null else null
	UiFx.show_text(_status, status_text(s))
	var linked := s != null and not s.is_anonymous and not s.email.is_empty()
	_email.visible = not linked
	_send.visible = not linked
	if linked:
		_code.visible = false
		_verify.visible = false


## Shows or hides this sheet's own top-right button (the top bar's settings card opens it instead).
func set_button_visible(on: bool) -> void:
	_button.visible = on


func _build() -> void:
	_button = Button.new()
	_button.name = "AccountButton"
	_button.text = "Hesap"
	_button.focus_mode = Control.FOCUS_NONE
	_button.add_theme_font_size_override("font_size", 22)
	_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_button.offset_left = -190
	_button.offset_top = 152
	_button.offset_right = -20
	_button.offset_bottom = 208
	_button.add_to_group(MapInputBlockers.GROUP)
	_button.pressed.connect(toggle)
	add_child(_button)

	_card = PanelContainer.new()
	_card.name = "AccountCard"
	_card.visible = false
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	UiTheme.frame_card(_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_card.add_child(col)
	col.add_child(UiTheme.title_label("Hesap"))
	_status = UiTheme.caption_label()
	col.add_child(_status)
	_email = _make_input("E-posta adresi", LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS)
	col.add_child(_email)
	_send = _action("Kod gönder", _on_send, "primary")
	col.add_child(_send)
	_code = _make_input("%d haneli kod" % WelcomePage.CODE_LENGTH, LineEdit.KEYBOARD_TYPE_NUMBER)
	_code.max_length = WelcomePage.CODE_MAX
	_code.visible = false
	col.add_child(_code)
	_verify = _action("Doğrula", _on_verify, "primary")
	_verify.visible = false
	col.add_child(_verify)
	_message = UiTheme.caption_label()
	_message.add_theme_color_override("font_color", UiTheme.WARNING)
	col.add_child(_message)
	col.add_child(_action("Kapat", func() -> void: _card.visible = false))


func _make_input(placeholder: String, keyboard: LineEdit.VirtualKeyboardType) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.virtual_keyboard_type = keyboard
	e.custom_minimum_size = Vector2(0, 76)
	e.add_theme_font_size_override("font_size", UiTheme.FONT_CALLOUT)
	return e


func _action(text: String, on_press: Callable, kind: String = "secondary") -> Button:
	var b := Button.new()
	b.text = text
	UiTheme.style_button(b, kind)
	UiFx.attach_press(b)
	b.pressed.connect(on_press)
	return b


func _label(text: String, px: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", NAVY)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## The floating card (lets the tab bar follow whether it is open).
func card() -> Control:
	return _card
