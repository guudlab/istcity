class_name ChatPage
extends UiPage
## "Sohbet" (all-screens mockup, architecture §18.6): channels "Genel" and "Sultanahmet",
## the last messages (polled every few seconds while the page is open), an input and
## "Bildir" on other players' messages. The server filters words and limits the pace.
## Writing needs a player name (Profil).

const POLL_S: float = 5.0

var social: SocialService
var channel: String = "genel"
## Highest message id shown, for ?after=.
var last_id: int = 0

var _list: VBoxContainer
var _entry: LineEdit
var _send: Button
var _note: Label
var _poll: float = 0.0
var _loading: bool = false


func _init() -> void:
	page_id = "chat"
	title = "Sohbet"


func build() -> void:
	var labels: Array = []
	for c: Array in SocialService.CHANNELS:
		labels.append(c[1])
	body.add_child(UiKit.segmented(labels, func(i: int) -> void:
		channel = str(SocialService.CHANNELS[i][0])
		last_id = 0
		UiPage.clear(_list)
		_load()))
	var card := UiKit.group_card()
	card.name = "Messages"
	body.add_child(card)
	_list = UiKit.rows_of(card)
	_note = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_S)
	body.add_child(h)
	_entry = LineEdit.new()
	_entry.name = "Input"
	_entry.placeholder_text = "Mesaj yaz…"
	_entry.max_length = 200
	_entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entry.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	_entry.text_submitted.connect(func(_t: String) -> void: _on_send())
	h.add_child(_entry)
	_send = Button.new()
	_send.name = "Send"
	_send.text = "Gönder"
	UiTheme.style_button(_send, "primary", UiTheme.FONT_BODY)
	_send.pressed.connect(_on_send)
	h.add_child(_send)


func refresh() -> void:
	if social == null:
		UiPage.clear(_list)
		_list.add_child(UiKit.empty_state("message_01", "Sohbet için bağlantı gerekli", "Sunucuya bağlanınca mahalle sohbeti burada."))
		_entry.editable = false
		_send.disabled = true
		return
	_entry.editable = true
	_send.disabled = false
	_load()


func _process(delta: float) -> void:
	if not visible or social == null:
		return
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL_S
		_load()


func _load() -> void:
	if social == null or _loading:
		return
	_loading = true
	if last_id == 0:
		UiKit.show_skeleton(_list, 4, "bubble")
	var ch: String = channel
	var r: Dictionary = await social.chat(ch, last_id)
	_loading = false
	if ch != channel:
		return
	add_messages(r)


## Appends the messages of a GET /v1/chat answer (also used by tests).
func add_messages(r: Dictionary) -> void:
	UiKit.drop_skeleton(_list)
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, SocialService.message_for(r))
		return
	UiFx.show_text(_note, "")
	var msgs: Array = r.get("messages", [])
	if msgs.is_empty() and last_id == 0 and _list.get_child_count() == 0:
		_list.add_child(UiKit.empty_state("message_01", "Henüz mesaj yok", "İlk merhabayı sen de."))
		return
	if not msgs.is_empty() and last_id == 0:
		UiPage.clear(_list)
	for m: Dictionary in msgs:
		if int(m.get("id", 0)) <= last_id:
			continue
		last_id = int(m.get("id", 0))
		_list.add_child(_message_row(m))
	while _list.get_child_count() > 100:
		_list.get_child(0).free()


func _message_row(m: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.name = "Msg_%d" % int(m.get("id", 0))
	v.add_theme_constant_override("separation", 0)
	var head := HBoxContainer.new()
	v.add_child(head)
	var mine: bool = bool(m.get("is_me", false))
	var who := UiKit.text(SocialView.chat_author(m), UiTheme.FONT_CAPTION + 2, UiTheme.CORAL if mine else UiTheme.NAVY, true)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(who)
	if not mine:
		var rep := Button.new()
		rep.name = "Report"
		rep.text = "Bildir"
		rep.flat = true
		rep.add_theme_font_size_override("font_size", UiTheme.FONT_CAPTION)
		rep.add_theme_color_override("font_color", UiTheme.SUBTLE)
		var id: String = str(int(m.get("id", 0)))
		rep.pressed.connect(func() -> void:
			rep.disabled = true
			rep.text = "Bildirildi"
			if social != null:
				social.report("chat", id, "uygunsuz"))
		head.add_child(rep)
	var t := UiKit.text(str(m.get("body", "")), UiTheme.FONT_BODY, UiTheme.TEXT)
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	return v


func _on_send() -> void:
	var text: String = _entry.text.strip_edges()
	if text.is_empty() or social == null:
		return
	_send.disabled = true
	var r: Dictionary = await social.post_chat(channel, text)
	_send.disabled = false
	if str(r["result"]) == "ok":
		_entry.text = ""
		_load()
	else:
		UiFx.show_text(_note, SocialService.message_for(r))
