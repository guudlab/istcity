class_name SettingsPage
extends UiPage
## "Ayarlar" (all-screens mockup): account, language, graphics and camera, motion
## and haptics, about (OpenStreetMap credit, version). Only settings that exist:
## notifications and English come later and are not shown as switches that do nothing.

## Emitted when the player taps the account row.
signal account_requested
## Emitted when the player starts the performance test.
signal perf_requested

var auth: AuthService
var quality: QualityManager
var map_manager: MapManager
## Sound (§19); the "Ses" section is hidden without it.
var audio: GameAudio
## Phone reminders (§20.5); the "Bildirimler" section shows only where the plugin exists.
var phone: PhoneNotifications

## "Oyuncu adı" card shared with Profil (set by main.gd); the row is hidden without it.
var name_sheet: NameSheet
## Phase 6 social service for the current name; null offline.
var social: SocialService

var _account: Button
var _name_row: Button
var _quality_seg: PanelContainer
var _quality_note: Label


func _init() -> void:
	page_id = "settings"
	title = "Ayarlar"
	has_back = true


func build() -> void:
	body.add_child(UiKit.section("Hesap"))
	_account = UiKit.row("Hesap", "", "", "mail_01")
	_account.pressed.connect(func() -> void: account_requested.emit())
	var account_rows: Array = [_account]
	if name_sheet != null:
		_name_row = UiKit.row("Oyuncu adı", "Sohbette ve sıralamada görünür", "", "user")
		_name_row.name = "NameRow"
		_name_row.pressed.connect(func() -> void: name_sheet.open(name_sheet.current))
		name_sheet.saved.connect(func(r: Dictionary) -> void: _show_name(r.get("display_name")))
		account_rows.append(_name_row)
	body.add_child(UiKit.fill_group(UiKit.group_card(), account_rows))

	body.add_child(UiKit.section("Dil"))
	body.add_child(UiKit.fill_group(UiKit.group_card(), [UiKit.row("Oyun dili", "İngilizce sonra eklenecek", "Türkçe", "", false)]))

	body.add_child(UiKit.section("Grafik ve kamera"))
	var q := VBoxContainer.new()
	q.add_theme_constant_override("separation", UiTheme.SPACE_XS)
	var qh := HBoxContainer.new()
	qh.add_child(UiKit.text("Kalite", UiTheme.FONT_CALLOUT - 2, UiTheme.TEXT, true))
	_quality_note = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	_quality_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quality_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	qh.add_child(_quality_note)
	q.add_child(qh)
	_quality_seg = UiKit.segmented(QualitySheet.MODE_LABELS, func(i: int) -> void:
		if quality != null:
			quality.choose(QualitySheet.MODES[i])
		_refresh_quality())
	_quality_seg.name = "Quality"
	q.add_child(_quality_seg)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", UiTheme.SPACE_S)
	pad.add_theme_constant_override("margin_bottom", UiTheme.SPACE_S)
	pad.add_child(q)
	var motion := UiKit.toggle_row("Hareketi azalt", "Kart ve geçiş animasyonlarını kapatır", UiFx.reduce_motion, func(on: bool) -> void:
		UiFx.reduce_motion = on
		UiFx.save_settings())
	motion.name = "ReduceMotion"
	var haptic := UiKit.toggle_row("Titreşim", "Dokunuşlarda hafif titreşim", UiFx.haptics, func(on: bool) -> void:
		UiFx.haptics = on
		UiFx.save_settings())
	haptic.name = "Haptics"
	var perf := UiKit.row("Perf testi", "30 sn kamera turu ve ölçüm", "", "", true)
	perf.pressed.connect(func() -> void: perf_requested.emit())
	body.add_child(UiKit.fill_group(UiKit.group_card(), [pad, motion, haptic, perf]))

	if audio != null:
		_build_sound()
	if phone != null and phone.available():
		_build_notifications()

	body.add_child(UiKit.section("Hakkında"))
	var credit: String = AttributionLabel.text_for(map_manager.manifest) if map_manager != null else AppConfig.OSM_ATTRIBUTION
	var data_row := UiKit.row("Harita verisi", credit, "", "", false)
	data_row.name = "MapData"
	var version := UiKit.row("Sürüm", "", BuildInfoLabel.format_info(str(ProjectSettings.get_setting("application/config/version", "0.0.0")), BuildInfoLabel.read_commit(BuildInfoLabel.BUILD_INFO_PATH)).trim_prefix("iCityLive "), "", false)
	body.add_child(UiKit.fill_group(UiKit.group_card(), [data_row, version]))
	# §22.4: virtual ownership, not linked to real owners, tenants or businesses.
	var notice := UiKit.text(AppConfig.VIRTUAL_NOTICE, UiTheme.FONT_CAPTION, UiTheme.SUBTLE)
	notice.name = "VirtualNotice"
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(notice)
	if quality != null:
		quality.tier_changed.connect(func(_q: QualitySettings, _a: bool) -> void: _refresh_quality())


func refresh() -> void:
	var s: AuthSession = auth.current() if auth != null else null
	var t := _account.find_child("Title", true, false) as Label
	t.text = ProfilePage.display_name(s)
	var sub := _account.find_child("Subtitle", true, false) as Label
	if sub == null:
		sub = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
		sub.name = "Subtitle"
		t.get_parent().add_child(sub)
	sub.text = "Sunucu bağlı değil" if auth == null else ("E-posta ile bağlı" if s != null and not s.is_anonymous else "Misafir · e-posta bağla")
	_refresh_quality()
	if _name_row != null and social != null:
		_load_name()


func _load_name() -> void:
	var r: Dictionary = await social.profile()
	if str(r.get("result", "")) == "ok":
		_show_name(r.get("display_name"))


## Shows the server's display name on the "Oyuncu adı" row (null = none chosen yet).
func _show_name(n: Variant) -> void:
	var name_now: String = str(n) if n != null else ""
	name_sheet.current = name_now
	var sub := _name_row.find_child("Subtitle", true, false) as Label
	if sub != null:
		sub.text = name_now if not name_now.is_empty() else "Seç: sohbet ve ticaret için gerekli"


func _refresh_quality() -> void:
	if quality == null:
		_quality_note.text = ""
		return
	_quality_note.text = quality.describe()
	var k: int = QualitySheet.MODES.find(quality.mode)
	var segs: Node = _quality_seg.get_node("Segments")
	if k >= 0 and k < segs.get_child_count():
		(segs.get_child(k) as Button).set_pressed_no_signal(true)


## "Ses": a switch for all sound and sliders for music, effects and city/sea ambience.
func _build_sound() -> void:
	body.add_child(UiKit.section("Ses"))
	var st: AudioSettings = audio.settings
	var all := UiKit.toggle_row("Ses", "Müzik, efektler ve şehir sesleri", not st.muted, func(on: bool) -> void:
		st.muted = not on
		audio.apply(st, true))
	all.name = "SoundOn"
	var rows: Array = [all]
	for spec: Array in [["Müzik", "music", "Music"], ["Efektler", "sfx", "Effects"], ["Şehir ve deniz", "ambience", "Ambience"]]:
		rows.append(_volume_row(spec[0], spec[1], spec[2]))
	body.add_child(UiKit.fill_group(UiKit.group_card(), rows))


## "Bildirimler": a switch per reminder kind and a test notification.
func _build_notifications() -> void:
	body.add_child(UiKit.section("Bildirimler"))
	var rows: Array = []
	for kind: String in ReminderPlanner.KINDS:
		var label: Array = ReminderPlanner.LABELS[kind]
		var row := UiKit.toggle_row(label[0], label[1], phone.settings.is_on(kind), func(on: bool) -> void:
			phone.settings.enabled[kind] = on
			phone.settings.save(phone.settings_path))
		row.name = "Notify_" + kind
		rows.append(row)
	var test := UiKit.row("Bildirim testi", "10 sn sonra bir bildirim gönderir", "", "notification_01", false)
	test.name = "NotifyTest"
	test.pressed.connect(func() -> void: _on_notify_test(test))
	rows.append(test)
	body.add_child(UiKit.fill_group(UiKit.group_card(), rows))


func _on_notify_test(row: Button) -> void:
	var t := row.find_child("Title", true, false) as Label
	if phone.send_test():
		t.text = "Bildirim testi: 10 sn içinde gelecek"
		return
	if phone.ask_permission_once():
		t.text = "Bildirim testi: önce izin ver"
	else:
		t.text = "Bildirim testi: izin kapalı (iPhone Ayarlar → iCityLive)"


## A labelled volume slider bound to [param key] of the audio settings.
func _volume_row(title_text: String, key: String, node_name: String) -> Control:
	var v := VBoxContainer.new()
	v.name = node_name
	v.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN + 12)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 2)
	v.add_child(UiKit.text(title_text, UiTheme.FONT_CALLOUT - 2, UiTheme.TEXT, true))
	var sl := HSlider.new()
	sl.name = "Slider"
	sl.min_value = 0.0
	sl.max_value = 1.0
	sl.step = 0.05
	sl.value = float(audio.settings.get(key))
	sl.focus_mode = Control.FOCUS_NONE
	sl.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	var track := StyleBoxFlat.new()
	track.bg_color = Color("d9dde5")
	track.set_corner_radius_all(4)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = UiTheme.TEAL
	sl.add_theme_stylebox_override("slider", track)
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	sl.value_changed.connect(func(x: float) -> void:
		audio.settings.set(key, x)
		audio.apply(audio.settings))
	# Save once the finger lifts, and let effects be heard at the new level.
	sl.drag_ended.connect(func(_changed: bool) -> void:
		audio.apply(audio.settings, true)
		if key == "sfx":
			Sfx.play(&"coin"))
	v.add_child(sl)
	return v
