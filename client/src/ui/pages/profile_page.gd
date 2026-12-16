class_name ProfilePage
extends UiPage
## "Profil" (all-screens mockup): avatar with initials, name and place, stat tiles
## from the server wallet (Mülk, Saatlik gelir, Bakiye) and links to Sıralama,
## İlçeler, Hesap and Ayarlar. Phase 6 (§18.10): the server's player name and level with
## an XP bar, a name editor and the "Teklifler" link. Phase 7 (§20.8): links to "Günlük"
## (streak and daily tasks) and "Başarımlar" (badges).

## Emitted when the player wants the account (e-mail) card.
signal account_requested

var auth: AuthService
var wallet: WalletService
var map_manager: MapManager
var locator: MahalleLocator
## Phase 6 social service; null offline.
var social: SocialService
## Last GET /v1/me/profile answer, or {}.
var server_profile: Dictionary = {}

var _avatar_box: Control
var _name: Label
var _place: Label
var _stats: HBoxContainer
var _account_row: Button
var _level: Label
var _xp_bar: ProgressBar
var _name_row: Button
var _name_box: VBoxContainer
var _name_edit: LineEdit
var _name_note: Label


func _init() -> void:
	page_id = "profile"
	title = "Profil"


## Display name: the e-mail's name part, "Misafir" for a guest.
static func display_name(s: AuthSession) -> String:
	if s == null or s.is_anonymous or s.email.is_empty():
		return "Misafir"
	var local: String = s.email.get_slice("@", 0).replace(".", " ").replace("_", " ")
	return local.capitalize()


## Stat tiles for a wallet: [[value, caption], …]; "—" when unknown.
static func stats_for(w: WalletState) -> Array:
	if w == null:
		return [["—", "Mülk"], ["—", "Saatlik gelir"], ["—", "Bakiye"]]
	return [[str(w.properties), "Mülk"], ["+" + PropertyInfo.group_thousands(w.income_per_hour), "Saatlik gelir"], [PropertyInfo.group_thousands(w.balance), "Bakiye"]]


func build() -> void:
	header_right.add_child(header_button("settings_02", "Ayarlar", func() -> void: navigate.emit("settings")))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTheme.SPACE_L)
	body.add_child(head)
	_avatar_box = Control.new()
	_avatar_box.custom_minimum_size = Vector2(136, 136)
	head.add_child(_avatar_box)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(v)
	_name = UiKit.text("", UiTheme.FONT_LARGE, UiTheme.NAVY, true)
	_name.name = "Name"
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(_name)
	_place = UiKit.text("", UiTheme.FONT_BODY, UiTheme.SUBTLE)
	_place.clip_text = true
	_place.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(_place)
	_level = UiKit.text("", UiTheme.FONT_BODY, UiTheme.CORAL, true)
	_level.name = "Level"
	v.add_child(_level)
	_xp_bar = ProgressBar.new()
	_xp_bar.name = "XpBar"
	_xp_bar.show_percentage = false
	_xp_bar.custom_minimum_size = Vector2(0, 12)
	_xp_bar.max_value = 1.0
	_xp_bar.add_theme_stylebox_override("background", UiTheme.box(UiTheme.FILL, 6))
	_xp_bar.add_theme_stylebox_override("fill", UiTheme.box(UiTheme.CORAL, 6))
	_xp_bar.visible = false
	v.add_child(_xp_bar)
	_stats = HBoxContainer.new()
	_stats.name = "Stats"
	_stats.add_theme_constant_override("separation", UiTheme.SPACE_S)
	body.add_child(_stats)

	_name_row = UiKit.row("Oyuncu adı", "Sohbette ve sıralamada görünür", "", "user")
	_name_row.name = "NameRow"
	_name_row.pressed.connect(func() -> void:
		_name_box.visible = not _name_box.visible
		_name_edit.text = str(server_profile.get("display_name", "")) if server_profile.get("display_name") != null else "")
	var offers := UiKit.row("Teklifler", "Binalarına gelen ve senin verdiğin teklifler", "", "money_safe")
	offers.name = "OffersRow"
	offers.pressed.connect(func() -> void: navigate.emit("offers"))
	# Phase 7 (§20.8): daily rewards and badges.
	var daily := UiKit.row("Günlük", "Giriş serisi ve bugünün görevleri", "", "calendar_03")
	daily.name = "DailyRow"
	daily.pressed.connect(func() -> void: navigate.emit("daily"))
	var achievements := UiKit.row("Başarımlar", "Rozetler: bronz, gümüş, altın", "", "medal_01")
	achievements.name = "AchievementsRow"
	achievements.pressed.connect(func() -> void: navigate.emit("achievements"))
	body.add_child(UiKit.fill_group(UiKit.group_card(), [_name_row, offers, daily, achievements]))
	_name_box = VBoxContainer.new()
	_name_box.name = "NameBox"
	_name_box.visible = false
	body.add_child(_name_box)
	var nh := HBoxContainer.new()
	nh.add_theme_constant_override("separation", UiTheme.SPACE_S)
	_name_box.add_child(nh)
	_name_edit = LineEdit.new()
	_name_edit.name = "NameEdit"
	_name_edit.placeholder_text = "3–20 harf"
	_name_edit.max_length = 20
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	nh.add_child(_name_edit)
	var save := Button.new()
	save.name = "SaveName"
	save.text = "Kaydet"
	UiTheme.style_button(save, "primary", UiTheme.FONT_BODY)
	save.pressed.connect(_on_save_name)
	nh.add_child(save)
	_name_note = UiKit.text("İlk ad ücretsiz; sonra haftada bir değiştirilebilir.", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_name_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name_box.add_child(_name_note)

	var rank := UiKit.row("Sıralama", "Net değer ve seviye sıralaması", "", "ranking")
	rank.pressed.connect(func() -> void: navigate.emit("leaderboard"))
	var districts := UiKit.row("İlçeler", "Hangi semtler açık, sırada hangileri var", "", "mosque_01")
	districts.pressed.connect(func() -> void: navigate.emit("districts"))
	_account_row = UiKit.row("Hesap", "", "", "mail_01")
	_account_row.pressed.connect(func() -> void: account_requested.emit())
	var settings := UiKit.row("Ayarlar", "Grafik, hareket, titreşim, hakkında", "", "settings_02")
	settings.pressed.connect(func() -> void: navigate.emit("settings"))
	body.add_child(UiKit.fill_group(UiKit.group_card(), [rank, districts, _account_row, settings]))
	if wallet != null:
		wallet.changed.connect(func(_w: WalletState) -> void:
			if visible:
				refresh())
	if auth != null:
		auth.session_changed.connect(func(_s: AuthSession) -> void:
			if visible:
				refresh())


func refresh() -> void:
	var s: AuthSession = auth.current() if auth != null else null
	_name.text = display_name(s)
	_show_level()
	if social != null:
		_load_profile()
	UiPage.clear(_avatar_box)
	var av := UiKit.avatar(TopHud.initials_for(s), 136, UiTheme.NAVY)
	_avatar_box.add_child(av)
	var place: String = ""
	if map_manager != null and locator != null:
		place = locator.label_at(map_manager.focus_xz(), "")
	_place.text = place if not place.is_empty() else "İstanbul"
	UiPage.clear(_stats)
	for st: Array in stats_for(wallet.state if wallet != null else null):
		_stats.add_child(UiKit.stat_tile(str(st[0]), str(st[1])))
	var sub := _account_row.find_child("Subtitle", true, false) as Label
	var text: String = "Misafir · e-posta bağla" if s == null or s.is_anonymous else s.email
	if sub == null:
		sub = UiKit.text(text, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
		sub.name = "Subtitle"
		(_account_row.find_child("Title", true, false) as Label).get_parent().add_child(sub)
	sub.text = text


func _load_profile() -> void:
	var r: Dictionary = await social.profile()
	if str(r.get("result", "")) == "ok":
		show_profile(r)


## Shows a GET /v1/me/profile answer: name, level, XP bar (also used by tests).
func show_profile(r: Dictionary) -> void:
	server_profile = r
	if r.has("name"):
		_name.text = str(r["name"])
	_show_level()
	var sub := _name_row.find_child("Subtitle", true, false) as Label
	if sub != null:
		sub.text = str(r["display_name"]) if r.get("display_name") != null else "Seç: sohbet ve ticaret için gerekli"


func _show_level() -> void:
	if server_profile.is_empty():
		_level.text = ""
		_xp_bar.visible = false
		return
	var p: Dictionary = SocialView.xp_progress(int(server_profile.get("xp", 0)))
	var rank: Variant = server_profile.get("rank")
	_level.text = "%s · %s%s" % [SocialView.level_badge(int(p["level"])), p["text"], " · %d. sırada" % int(rank) if rank != null else ""]
	_xp_bar.visible = true
	_xp_bar.value = float(p["fill"])


func _on_save_name() -> void:
	if social == null:
		UiFx.show_text(_name_note, "Sunucuya bağlı değil.")
		return
	var r: Dictionary = await social.set_name(_name_edit.text.strip_edges())
	if str(r["result"]) == "ok":
		_name_box.visible = false
		show_profile(r)
	else:
		UiFx.show_text(_name_note, SocialService.message_for(r))
