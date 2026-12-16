class_name AchievementsPage
extends UiPage
## "Başarımlar" (architecture §20.4, §20.8): nine achievements with bronze, silver and gold
## tiers. Progress comes from the server; a reached tier is claimed with "Ödülü al" and the
## server books the reward. Badges are Hugeicons icons in the tier colour (no drawn shapes).

var service: EngagementService
var wallet: WalletService

var _note: Label
var _list: VBoxContainer
var _busy: bool = false


func _init() -> void:
	page_id = "achievements"
	title = "Başarımlar"
	has_back = true


func build() -> void:
	_note = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_note)
	var card := UiKit.group_card()
	card.name = "Achievements"
	body.add_child(card)
	_list = UiKit.rows_of(card)


func refresh() -> void:
	if service == null:
		show_achievements({"result": "offline"})
		return
	UiFx.show_text(_note, "")
	UiKit.show_skeleton(_list, 5)
	show_achievements(await service.achievements())


## Renders a GET /v1/me/achievements answer (also used by tests).
func show_achievements(r: Dictionary) -> void:
	DailyPage._wipe(_list)
	if str(r.get("result", "ok")) != "ok":
		UiFx.show_text(_note, EngagementService.message_for(r))
		_list.add_child(UiKit.empty_state("medal_01", "Başarımlar yüklenemedi", "Bağlantı gelince rozetlerin burada."))
		return
	var items: Array = r.get("achievements", [])
	var won: int = 0
	for a: Dictionary in items:
		won += int(a.get("claimed", 0))
	UiFx.show_text(_note, "%d rozet kazandın. Her başarımın bronz, gümüş ve altın seviyesi var." % won)
	for k in items.size():
		if k > 0:
			_list.add_child(UiKit.hairline())
		_list.add_child(_row(items[k]))


func _row(a: Dictionary) -> Control:
	var id: String = str(a.get("id", ""))
	var claimed: int = int(a.get("claimed", 0))
	var h := HBoxContainer.new()
	h.name = "Ach_" + id
	h.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 24)
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	var tile := UiKit.icon_tile(EngagementView.achievement_icon(id), Color.WHITE, EngagementView.tier_color(claimed), 64)
	tile.name = "Badge"
	h.add_child(tile)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 4)
	h.add_child(v)
	var t := UiKit.text(str(a.get("name", id)), UiTheme.FONT_CALLOUT - 4, UiTheme.TEXT, true)
	t.name = "Title"
	v.add_child(t)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 10)
	bar.max_value = 1.0
	bar.value = EngagementView.achievement_fill(a)
	bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 5))
	bar.add_theme_stylebox_override("fill", UiTheme.box(EngagementView.tier_color(mini(claimed + 1, 3)), 5))
	v.add_child(bar)
	var line := UiKit.text(EngagementView.achievement_line(a), UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	line.name = "Line"
	v.add_child(line)
	if bool(a.get("claimable", false)):
		var b := Button.new()
		b.name = "Claim"
		b.text = "Ödülü al"
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		UiTheme.style_button(b, "success", UiTheme.FONT_BODY)
		var tier: int = claimed + 1
		b.pressed.connect(func() -> void: _on_claim(id, tier))
		UiFx.attach_press(b)
		h.add_child(b)
	return h


func _on_claim(id: String, tier: int) -> void:
	if service == null or _busy:
		return
	_busy = true
	var r: Dictionary = await service.claim_achievement(id, tier)
	_busy = false
	if str(r["result"]) != "ok":
		UiFx.show_text(_note, EngagementService.message_for(r))
		return
	if wallet != null and r.has("balance"):
		wallet.apply_balance(int(r["balance"]))
	show_achievements(await service.achievements())
	UiFx.show_text(_note, "%s rozet! %s ve %d XP." % [EngagementView.tier_name(tier), EngagementView.reward_text(int(r.get("amount", 0))), int(r.get("xp", 0))])
