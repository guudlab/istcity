class_name OffersPage
extends UiPage
## "Teklifler" (architecture §18.4): offers on the player's buildings ("Gelen": Kabul et /
## Reddet) and the player's own offers ("Giden": Geri çek). Money sits in escrow on the
## server; accepting moves the building with its business. Opened from Profil and Pazar.

var social: SocialService
var wallet: WalletService
var tab: int = 0
## Unix time; tests replace it.
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system())

var _list: VBoxContainer
var _note: Label
var _data: Dictionary = {}
var _confirming: String = ""


func _init() -> void:
	page_id = "offers"
	title = "Teklifler"
	has_back = true


func build() -> void:
	body.add_child(UiKit.segmented(["Gelen", "Giden"], func(i: int) -> void:
		tab = i
		_confirming = ""
		_render()))
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var card := UiKit.group_card()
	card.name = "Offers"
	body.add_child(card)
	_list = UiKit.rows_of(card)


func refresh() -> void:
	_confirming = ""
	if social == null:
		_data = {}
		UiFx.show_text(_note, "Teklifler için sunucu bağlantısı gerekli.")
		_render()
		return
	UiFx.show_text(_note, "")
	UiKit.show_skeleton(_list, 3)
	show_offers(await social.my_offers())


## Renders a GET /v1/me/offers answer (also used by tests).
func show_offers(r: Dictionary) -> void:
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, SocialService.message_for(r))
		_data = {}
	else:
		UiFx.show_text(_note, "Teklif edilen Akçe kabul, ret ya da süre dolana kadar emanette durur. Satışta %5 kesinti alınır.")
		_data = r
	_render()


func _render() -> void:
	UiPage.clear(_list)
	var items: Array = _data.get("incoming" if tab == 0 else "outgoing", [])
	if items.is_empty():
		_list.add_child(UiKit.empty_state("money_safe", "Teklif yok",
			"Binalarına gelen teklifler burada." if tab == 0 else "Başka oyuncuların binasına dokun, \"Teklif ver\"."))
		return
	for k in items.size():
		if k > 0:
			_list.add_child(UiKit.hairline())
		_list.add_child(_offer_row(items[k]))


func _offer_row(o: Dictionary) -> Control:
	var row: Dictionary = SocialView.offer_row(o, tab == 0, clock.call())
	var id: String = str(o.get("offer_id", ""))
	var v := VBoxContainer.new()
	v.name = "Offer_" + id.substr(0, 8)
	v.add_theme_constant_override("separation", 4)
	var head := HBoxContainer.new()
	v.add_child(head)
	var t := UiKit.text(str(row["title"]), UiTheme.FONT_BODY + 2, UiTheme.NAVY, true)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.clip_text = true
	head.add_child(t)
	head.add_child(UiKit.chip(str(row["status"]), UiTheme.FILL, UiTheme.NAVY, UiTheme.FONT_CAPTION + 2))
	var line := UiKit.text(str(row["line"]), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(line)
	var actions: Array = row["actions"]
	if not actions.is_empty():
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", UiTheme.SPACE_S)
		v.add_child(h)
		for a: String in actions:
			var b := Button.new()
			b.name = a.capitalize()
			var asking: bool = _confirming == a + ":" + id
			b.text = {"accept": "Kabul et", "reject": "Reddet", "withdraw": "Geri çek"}[a] if not asking else "Onayla"
			UiTheme.style_button(b, "success" if a == "accept" else "ghost", UiTheme.FONT_BODY)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.pressed.connect(func() -> void: _on_action(id, a))
			h.add_child(b)
	return v


## First tap asks, second tap sends; the server settles everything.
func _on_action(offer_id: String, action: String) -> void:
	var k: String = action + ":" + offer_id
	if _confirming != k:
		_confirming = k
		_render()
		return
	_confirming = ""
	if social == null:
		return
	var r: Dictionary = await social.offer_action(offer_id, action)
	if str(r["result"]) == "ok":
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		UiFx.show_text(_note, {"accept": "Satıldı! Akçe cüzdanında.", "reject": "Teklif reddedildi, Akçe sahibine döndü.", "withdraw": "Teklif geri çekildi, Akçe cüzdanına döndü."}[action])
		var keep: String = _note.text
		show_offers(await social.my_offers())
		UiFx.show_text(_note, keep)
	else:
		UiFx.show_text(_note, SocialService.message_for(r))
