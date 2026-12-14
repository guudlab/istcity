class_name ProfilePage
extends UiPage
## "Profil" (all-screens mockup): avatar with initials, name and place, stat tiles
## from the server wallet (Mülk, Saatlik gelir, Bakiye) and links to Sıralama,
## İlçeler, Hesap and Ayarlar. Level, XP, badges and daily tasks are not in the game
## yet (Phase 6), so they are not shown rather than faked.

## Emitted when the player wants the account (e-mail) card.
signal account_requested

var auth: AuthService
var wallet: WalletService
var map_manager: MapManager
var locator: MahalleLocator

var _avatar_box: Control
var _name: Label
var _place: Label
var _stats: HBoxContainer
var _account_row: Button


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
	_stats = HBoxContainer.new()
	_stats.name = "Stats"
	_stats.add_theme_constant_override("separation", UiTheme.SPACE_S)
	body.add_child(_stats)

	var rank := UiKit.row("Sıralama", "Haftalık net değer sıralaması", "", "ranking")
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
