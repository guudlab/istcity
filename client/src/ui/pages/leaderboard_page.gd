class_name LeaderboardPage
extends UiPage
## "Sıralama" (all-screens mockup, architecture §18.7): top 50 players by net worth or by
## level from GET /v1/leaderboard, with the player's own rank pinned at the top. Offline it
## says so; it never shows made-up players.

var social: SocialService
var kind: String = "worth"

var _mine: Label
var _list: VBoxContainer


func _init() -> void:
	page_id = "leaderboard"
	title = "Sıralama"
	has_back = true


func build() -> void:
	body.add_child(UiKit.segmented(["Net değer", "Seviye"], func(i: int) -> void:
		kind = "level" if i == 1 else "worth"
		refresh()))
	_mine = UiKit.text("", UiTheme.FONT_BODY, UiTheme.NAVY, true)
	_mine.name = "Mine"
	body.add_child(_mine)
	var card := UiKit.group_card()
	card.name = "Board"
	body.add_child(card)
	_list = UiKit.rows_of(card)


func refresh() -> void:
	if social == null:
		UiPage.clear(_list)
		UiFx.show_text(_mine, "")
		_list.add_child(UiKit.empty_state("champion", "Sıralama için bağlantı gerekli", "Sunucuya bağlanınca en zengin ve en deneyimli oyuncular burada."))
		return
	UiFx.show_text(_mine, "")
	UiKit.show_skeleton(_list, 6, "line")
	var r: Dictionary = await social.leaderboard(kind)
	show_board(r)


## Renders an answer of GET /v1/leaderboard (also used by tests).
func show_board(r: Dictionary) -> void:
	UiPage.clear(_list)
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_mine, SocialService.message_for(r))
		return
	var me: Variant = r.get("me")
	UiFx.show_text(_mine, "Senin sıran: %d." % int((me as Dictionary).get("rank", 0)) if me is Dictionary else "")
	var top: Array = r.get("top", [])
	if top.is_empty():
		_list.add_child(UiKit.empty_state("champion", "Henüz kimse yok", "İlk binayı al, listeye ilk sen gir."))
		return
	for k in top.size():
		var row: Dictionary = top[k]
		if k > 0:
			_list.add_child(UiKit.hairline())
		var b := UiKit.row("%d. %s" % [int(row.get("rank", k + 1)), str(row.get("name", "?"))],
			"%s · %d bina" % [SocialView.level_badge(int(row.get("level", 1))), int(row.get("buildings", 0))],
			SocialView.board_value(row, kind), "", false)
		b.name = "Rank_%d" % (k + 1)
		if bool(row.get("is_me", false)):
			(b.find_child("Title", true, false) as Label).add_theme_color_override("font_color", UiTheme.CORAL)
		_list.add_child(b)
