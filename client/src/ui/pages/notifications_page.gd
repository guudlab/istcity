class_name NotificationsPage
extends UiPage
## "Bildirimler" (architecture §20.5, §20.8): the in-game inbox from the server: offers made
## on the player's buildings and how the player's own offers closed, market sales and the
## day's likes. Opening the page marks the shown rows read; offer rows open "Teklifler".

## Emitted after rows were marked read (the top bar clears its dot).
signal read_changed(unread: int)

var service: EngagementService
## Unix time; tests replace it.
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system())

var _note: Label
var _list: VBoxContainer
var _more: Button
var _oldest: int = 0


func _init() -> void:
	page_id = "notifications"
	title = "Bildirimler"
	has_back = true


func build() -> void:
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var card := UiKit.group_card()
	card.name = "Inbox"
	body.add_child(card)
	_list = UiKit.rows_of(card)
	_more = Button.new()
	_more.name = "More"
	_more.text = "Daha eski"
	UiTheme.style_button(_more, "ghost", UiTheme.FONT_BODY)
	_more.visible = false
	_more.pressed.connect(_load_more)
	body.add_child(_more)


func refresh() -> void:
	UiPage.clear(_list)
	_oldest = 0
	if service == null:
		show_notifications({"result": "offline"})
		return
	UiFx.show_text(_note, "")
	UiKit.show_skeleton(_list, 4)
	var r: Dictionary = await service.notifications()
	UiPage.clear(_list)
	show_notifications(r)
	var items: Array = r.get("notifications", [])
	if str(r.get("result", "")) == "ok" and not items.is_empty() and int(r.get("unread", 0)) > 0:
		var m: Dictionary = await service.mark_read(int((items[0] as Dictionary).get("id", 0)))
		if str(m.get("result", "")) == "ok":
			read_changed.emit(int(m.get("unread", 0)))


## Appends the rows of a GET /v1/me/notifications answer (also used by tests).
func show_notifications(r: Dictionary) -> void:
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, EngagementService.message_for(r))
		_more.visible = false
		if _list.get_child_count() == 0:
			_list.add_child(UiKit.empty_state("notification_01", "Bildirimler yüklenemedi", "Bağlantı gelince teklifler ve beğeniler burada."))
		return
	var items: Array = r.get("notifications", [])
	if items.is_empty() and _list.get_child_count() == 0:
		_list.add_child(UiKit.empty_state("notification_01", "Henüz bildirim yok", "Binalarına teklif gelince ya da biri beğenince burada görürsün."))
	for n: Dictionary in items:
		if _list.get_child_count() > 0:
			_list.add_child(UiKit.hairline())
		_list.add_child(_row(n))
		_oldest = int(n.get("id", 0))
	_more.visible = items.size() >= 30


func _row(n: Dictionary) -> Control:
	var kind: String = str(n.get("kind", ""))
	var when: String = EngagementView.time_ago(n.get("created_at"), clock.call())
	var detail: String = EngagementView.notification_detail(n)
	var b := UiKit.row(EngagementView.notification_title(n), detail + (" · " + when if not when.is_empty() else ""), "",
		EngagementView.notification_icon(kind), not EngagementView.notification_target(kind).is_empty())
	b.name = "Note_%d" % int(n.get("id", 0))
	if bool(n.get("read", true)):
		(b.find_child("Title", true, false) as Label).add_theme_color_override("font_color", UiTheme.SUBTLE)
	var target: String = EngagementView.notification_target(kind)
	if not target.is_empty():
		b.pressed.connect(func() -> void: navigate.emit(target))
	return b


func _load_more() -> void:
	if service == null or _oldest <= 0:
		return
	show_notifications(await service.notifications(_oldest))
