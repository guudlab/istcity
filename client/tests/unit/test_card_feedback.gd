extends GutTest
## Kaan, 17 Dec 2026: cards must not grow and shrink when a feedback line appears
## ([UiToast] floats outside every container), and the player name is edited in its
## own card ([NameSheet]) instead of a field that drops open under the Profil list.

const STORE := "user://test_card_feedback_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func _social(t: MockHttpTransport) -> SocialService:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": false}})))
	return SocialService.new(ApiClient.new(cfg, a, t))


func test_hold_time_grows_with_text_within_bounds() -> void:
	assert_eq(UiToast.hold_seconds(""), UiToast.MIN_HOLD_S)
	assert_gt(UiToast.hold_seconds("Geliştirme alındı! Kasadaki 1.200 Akçe cüzdanına geçti."), UiToast.hold_seconds("Beğendin!"))
	assert_eq(UiToast.hold_seconds("x".repeat(500)), UiToast.MAX_HOLD_S)


func test_toast_does_not_resize_its_card() -> void:
	var card := PanelContainer.new()
	var col := VBoxContainer.new()
	card.add_child(col)
	var line := Label.new()
	line.text = "İçerik"
	col.add_child(line)
	add_child_autofree(card)
	await wait_process_frames(2)
	var before: Vector2 = card.get_combined_minimum_size()
	var toast := UiToast.of(card)
	toast.say("Geliştirme alındı! Kasadaki 1.200 Akçe cüzdanına geçti.", "good")
	await wait_process_frames(2)
	assert_true(toast.visible)
	assert_true(toast.top_level, "outside the layout")
	assert_eq(card.get_combined_minimum_size(), before, "the card keeps its size")
	assert_eq(toast.message(), "Geliştirme alındı! Kasadaki 1.200 Akçe cüzdanına geçti.")
	assert_eq(UiToast.of(card), toast, "one banner per host")
	toast.say("")
	assert_false(toast.visible)


func test_toast_hides_by_itself() -> void:
	var host := Control.new()
	add_child_autofree(host)
	var toast := UiToast.of(host)
	toast.say("Beğendin!", "good")
	toast.time_left = 0.05
	await wait_seconds(0.2)
	assert_false(toast.visible)
	assert_eq(toast.message(), "")


func test_building_sheet_keeps_its_height_when_a_message_shows() -> void:
	var panel := PropertyPanel.new()
	add_child_autofree(panel)
	var p := PropertyInfo.new()
	p.building_id = "w101"
	p.apply_server({"property_id": PID, "listing": "for_sale", "price": 21600, "income_per_hour": 102, "owner": null})
	p.server_state = "ok"
	panel.show_info(p)
	await wait_process_frames(2)
	var before: float = panel.get_combined_minimum_size().y
	panel._set_message("Teklif, başka oyuncuların binaları için. Bu bina şehirden satılık: \"Satın al\".", "info")
	await wait_process_frames(2)
	assert_eq(panel.get_combined_minimum_size().y, before)
	assert_eq((panel.find_child("Message", true, false) as Label).text.left(6), "Teklif")


func test_name_rules_match_the_server() -> void:
	assert_eq(NameSheet.clean("  Galata   Kaan "), "Galata Kaan")
	assert_eq(NameSheet.problem("Galata Kaan"), "")
	assert_eq(NameSheet.problem("Şükrü_34.ı"), "", "Turkish letters, digits, _ and .")
	assert_string_contains(NameSheet.problem("ab"), "En az 3")
	assert_string_contains(NameSheet.problem("123"), "harf")
	assert_string_contains(NameSheet.problem("kaan!"), "\"!\"")
	assert_string_contains(NameSheet.problem("x".repeat(21)), "En fazla 20")


func test_initials() -> void:
	assert_eq(NameSheet.initials_of("Galata Kaan"), "GK")
	assert_eq(NameSheet.initials_of("ilker"), "İL")
	assert_eq(NameSheet.initials_of("ışık_usta"), "IU")
	assert_eq(NameSheet.initials_of(""), "?")


func test_name_card_checks_while_typing_without_jumping() -> void:
	var sheet := NameSheet.new()
	add_child_autofree(sheet)
	sheet.open("Kaan")
	await wait_process_frames(2)
	var card := sheet.card()
	var field: LineEdit = sheet.find_child("NameField", true, false)
	var save: Button = sheet.find_child("Save", true, false)
	var hint: Label = sheet.find_child("Hint", true, false)
	var count: Label = sheet.find_child("Count", true, false)
	assert_true(card.visible)
	assert_true(save.disabled, "same name: nothing to save")
	var h0: float = card.get_combined_minimum_size().y
	for typed: String in ["ab", "Galata Kaan", "kaan!", "Uzun bir ad ama yirmi"]:
		field.text = typed
		field.text_changed.emit(typed)
		await wait_process_frames(1)
		assert_eq(card.get_combined_minimum_size().y, h0, "card height fixed for \"%s\"" % typed)
	field.text = "Galata Kaan"
	field.text_changed.emit(field.text)
	assert_false(save.disabled)
	assert_eq(count.text, "11/20")
	assert_string_contains(hint.text, "Uygun")
	field.text = "ab"
	field.text_changed.emit(field.text)
	assert_true(save.disabled)


func test_name_card_saves_through_the_server() -> void:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	t.answer("/v1/me/profile", HttpResult.new(200, '{"user_id": "u", "display_name": "Galata Kaan", "name": "Galata Kaan", "xp": 0, "level": 1}'))
	var sheet := NameSheet.new()
	sheet.social = _social(t)
	add_child_autofree(sheet)
	sheet.open("")
	var field: LineEdit = sheet.find_child("NameField", true, false)
	field.text = "Galata Kaan"
	field.text_changed.emit(field.text)
	watch_signals(sheet)
	await sheet._on_save()
	assert_signal_emitted(sheet, "saved")
	assert_false(sheet.card().visible)
	assert_string_contains(UiToast.of(sheet).message(), "Galata Kaan")


func test_name_card_shows_server_refusal_in_the_hint() -> void:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	t.answer("/v1/me/profile", HttpResult.new(409, '{"error": {"code": "name_taken", "message": "taken"}}'))
	var sheet := NameSheet.new()
	sheet.social = _social(t)
	add_child_autofree(sheet)
	sheet.open("")
	var field: LineEdit = sheet.find_child("NameField", true, false)
	field.text = "Galata Kaan"
	field.text_changed.emit(field.text)
	await sheet._on_save()
	assert_true(sheet.card().visible)
	assert_eq((sheet.find_child("Hint", true, false) as Label).text, SocialService.message_for({"result": "name_taken"}))


func test_profile_name_row_opens_the_card() -> void:
	var profile := ProfilePage.new()
	add_child_autofree(profile)
	profile.open()
	assert_null(profile.find_child("NameBox", true, false), "no field under the list")
	(profile.find_child("NameRow", true, false) as Button).pressed.emit()
	assert_true(profile.name_sheet.card().visible)


func test_settings_has_the_name_row_too() -> void:
	var sheet := NameSheet.new()
	add_child_autofree(sheet)
	var settings := SettingsPage.new()
	settings.name_sheet = sheet
	add_child_autofree(settings)
	settings.open()
	(settings.find_child("NameRow", true, false) as Button).pressed.emit()
	assert_true(sheet.card().visible)
	sheet.saved.emit({"display_name": "Galata Kaan"})
	var sub := settings.find_child("NameRow", true, false).find_child("Subtitle", true, false) as Label
	assert_eq(sub.text, "Galata Kaan")
