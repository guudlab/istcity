class_name AccountSheet
extends Control
## "Hesap" button under "Grafik" (TECHNICAL_ARCHITECTURE.md §14.7). Every player
## starts as an anonymous guest; this card links an email with a 6-digit code so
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
	_message.text = ""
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
		_message.text = error_text("email_address_invalid")
		return
	_set_busy(true)
	var err: String = await auth.start_email_link(email)
	_set_busy(false)
	if err.is_empty():
		_message.text = "Kod gönderildi. E-postandaki 6 haneli kodu yaz."
		_code.visible = true
		_verify.visible = true
	else:
		_message.text = error_text(err)


func _on_verify() -> void:
	_set_busy(true)
	var err: String = await auth.verify_email_code(_email.text, _code.text)
	_set_busy(false)
	if err.is_empty():
		_message.text = "E-posta bağlandı."
		_code.text = ""
		_code.visible = false
		_verify.visible = false
	else:
		_message.text = error_text(err)
	_refresh()


func _set_busy(busy: bool) -> void:
	_send.disabled = busy
	_verify.disabled = busy
	if busy:
		_message.text = "Bekle…"


func _refresh() -> void:
	if _status == null:
		return
	var s: AuthSession = auth.current() if auth != null else null
	_status.text = status_text(s)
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
	_card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_card.offset_left = -330
	_card.offset_right = 330
	_card.offset_top = 260
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.97)
	sb.set_corner_radius_all(28)
	sb.set_content_margin_all(28)
	sb.shadow_color = Color(0, 0, 0, 0.2)
	sb.shadow_size = 16
	_card.add_theme_stylebox_override("panel", sb)
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	_card.add_child(col)
	col.add_child(_label("Hesap", 32))
	_status = _label("", 22)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_status)
	_email = _make_input("E-posta adresi", LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS)
	col.add_child(_email)
	_send = _action("Kod gönder", _on_send)
	col.add_child(_send)
	_code = _make_input("6 haneli kod", LineEdit.KEYBOARD_TYPE_NUMBER)
	_code.max_length = 10
	_code.visible = false
	col.add_child(_code)
	_verify = _action("Doğrula", _on_verify)
	_verify.visible = false
	col.add_child(_verify)
	_message = _label("", 22)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_message)
	col.add_child(_action("Kapat", func() -> void: _card.visible = false))


func _make_input(placeholder: String, keyboard: LineEdit.VirtualKeyboardType) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.virtual_keyboard_type = keyboard
	e.custom_minimum_size = Vector2(0, 76)
	e.add_theme_font_size_override("font_size", 26)
	return e


func _action(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 76)
	b.add_theme_font_size_override("font_size", 26)
	b.pressed.connect(on_press)
	return b


func _label(text: String, px: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", NAVY)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
