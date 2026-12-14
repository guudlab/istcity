extends GutTest
## Full-screen pages from the all-screens mockup (§16): navigation stack, data
## helpers, honest empty states, and that every page builds offline.

const CFG := "user://test_ui.cfg"


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false
	UiFx.haptics = true
	if FileAccess.file_exists(CFG):
		DirAccess.remove_absolute(CFG)


func test_page_stack_tabs_and_sub_pages() -> void:
	var s := PageStack.new()
	assert_eq(s.tab(), "map")
	s.reset("profile")
	s.push("settings")
	assert_eq(s.top(), "settings")
	assert_eq(s.tab(), "profile", "sub-page keeps its tab")
	s.push("settings")
	s.pop()
	assert_eq(s.top(), "profile", "no duplicate pushes")
	s.reset("market")
	assert_eq(s.tab(), "market")
	s.pop()
	assert_true(s.is_empty())
	s.push("districts")
	assert_eq(s.tab(), "profile")


func test_properties_summary_filter_and_store() -> void:
	var list: Array = [
		{"price_paid": 185000, "income_per_hour": 3100, "pending": 18420, "business": {"name": "Sur Kahvesi", "level": 3}},
		{"price_paid": 40000, "income_per_hour": 100, "pending": 800},
	]
	var s: Dictionary = PropertiesPage.summary(list)
	assert_eq(s["value"], 225000)
	assert_eq(s["income"], 3200)
	assert_eq(s["pending"], 19220)
	assert_eq(PropertiesPage.filtered(list, "business").size(), 1)
	assert_eq(PropertiesPage.filtered(list, "empty").size(), 1)
	assert_eq(PropertiesPage.filtered(list, "all").size(), 2)
	assert_eq(PropertiesPage.store_fill(list[1]), 1.0, "800 of 100×8 h is full")
	assert_almost_eq(PropertiesPage.store_fill({"income_per_hour": 100, "pending": 200}), 0.25, 0.001)
	assert_eq(PropertiesPage.store_fill({}), 0.0)


func test_properties_page_offline_says_so() -> void:
	var page := PropertiesPage.new()
	add_child_autofree(page)
	page.open()
	await wait_process_frames(1)
	assert_true(page.visible)
	var status: Label = page.body.get_child(2)
	assert_string_contains(status.text, "Sunucuya ulaşılamadı")
	assert_eq((page.find_child("CollectAll", true, false) as Button).disabled, true)


func test_profile_helpers() -> void:
	assert_eq(ProfilePage.display_name(null), "Misafir")
	var s := AuthSession.new()
	s.email = "kaan.ayyildiz@ornek.com"
	s.is_anonymous = false
	assert_eq(ProfilePage.display_name(s), "Kaan Ayyildiz")
	assert_eq(ProfilePage.stats_for(null)[0][0], "—")
	var w := WalletState.new()
	w.properties = 3
	w.income_per_hour = 5000
	w.balance = 60050
	assert_eq(ProfilePage.stats_for(w), [["3", "Mülk"], ["+5.000", "Saatlik gelir"], ["60.050", "Bakiye"]])
	assert_eq(DistrictsPage.open_line(0), "Açık · henüz mülkün yok")
	assert_eq(DistrictsPage.open_line(3), "Açık · 3 mülkün var")


func test_shell_pages_show_empty_states_not_fake_data() -> void:
	# Offline (no social service) each Phase 6 page says so with an empty state, never fake rows.
	for page: UiPage in [MarketPage.new(), ChatPage.new(), LeaderboardPage.new(), OffersPage.new()]:
		add_child_autofree(page)
		page.open()
		assert_not_null(page.find_child("EmptyState", true, false), page.page_id)


func test_every_page_builds_offline_and_blocks_map_input() -> void:
	for page: UiPage in [ProfilePage.new(), DistrictsPage.new(), SettingsPage.new()]:
		add_child_autofree(page)
		page.open()
		assert_true(page.is_in_group(MapInputBlockers.GROUP))
		assert_not_null(page.find_child("Title", true, false))
	var settings := SettingsPage.new()
	add_child_autofree(settings)
	settings.open()
	assert_not_null(settings.find_child("Back", true, false), "sub-pages have a back button")
	assert_string_contains((settings.find_child("MapData", true, false).find_child("Subtitle", true, false) as Label).text, "OpenStreetMap")


func test_back_and_navigate_signals() -> void:
	var page := LeaderboardPage.new()
	add_child_autofree(page)
	page.open()
	watch_signals(page)
	(page.find_child("Back", true, false) as Button).pressed.emit()
	assert_signal_emitted(page, "back_requested")
	var profile := ProfilePage.new()
	add_child_autofree(profile)
	profile.open()
	watch_signals(profile)
	(profile.find_child("Header_settings_02", true, false) as Button).pressed.emit()
	assert_signal_emitted_with_parameters(profile, "navigate", ["settings"])


func test_purchase_confirm_shows_balance_after_and_blocks_short_funds() -> void:
	assert_eq(PurchaseConfirm.after_text(248750, 188700), "60.050 Akçe")
	assert_eq(PurchaseConfirm.after_text(-1, 100), "—")
	var c := PurchaseConfirm.new()
	add_child_autofree(c)
	var p := PropertyInfo.new()
	p.building_id = "w1"
	p.apply_server({"property_id": "p", "listing": "for_sale", "price": 185000, "income_per_hour": 2400, "owner": null})
	watch_signals(c)
	c.ask(p, 50000)
	var ok: Button = c.find_child("Confirm", true, false)
	assert_true(ok.disabled, "cannot confirm without the money")
	c.ask(p, 250000)
	assert_false(ok.disabled)
	ok.pressed.emit()
	assert_signal_emitted(c, "confirmed")
	assert_false((c.find_child("ConfirmCard", true, false) as Control).visible)


func test_panel_uses_confirm_card() -> void:
	var panel := PropertyPanel.new()
	panel.purchases = PurchaseService.new(null)
	add_child_autofree(panel)
	var c := PurchaseConfirm.new()
	add_child_autofree(c)
	panel.confirm_dialog = c
	var p := PropertyInfo.new()
	p.building_id = "w1"
	p.apply_server({"property_id": "p", "listing": "for_sale", "price": 21600, "income_per_hour": 102, "owner": null})
	panel.show_info(p)
	await panel._on_buy()
	assert_true((c.find_child("ConfirmCard", true, false) as Control).visible, "first tap opens the card")
	(c.find_child("Cancel", true, false) as Button).pressed.emit()
	assert_false(panel.confirming, "Vazgeç cancels")


func test_settings_persist() -> void:
	UiFx.reduce_motion = true
	UiFx.haptics = false
	UiFx.save_settings(CFG)
	UiFx.reduce_motion = false
	UiFx.haptics = true
	UiFx.load_settings(CFG)
	assert_true(UiFx.reduce_motion)
	assert_false(UiFx.haptics)
	assert_false(UiFx.welcomed(CFG))
	UiFx.set_welcomed(CFG)
	assert_true(UiFx.welcomed(CFG))
	assert_false(UiFx.haptics, "welcome flag keeps the other keys")
	UiFx.load_settings(CFG)
	assert_false(UiFx.haptics)


func test_welcome_offers_email_and_guest_only() -> void:
	var w := WelcomePage.new()
	add_child(w)
	assert_not_null(w.find_child("Email", true, false))
	assert_not_null(w.find_child("Guest", true, false))
	assert_null(w.find_child("Apple", true, false), "no sign-in that does not exist")
	w.free()


func _welcome_with(t: MockHttpTransport) -> WelcomePage:
	var a := AuthService.new()
	a.config = BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co/", "publishable_key": "k"}')
	a.transport = t
	a.store_path = "user://test_welcome_auth.cfg"
	add_child_autofree(a)
	a.clear()
	var w := WelcomePage.new()
	w.auth = a
	add_child_autofree(w)
	return w


func _session(anon: bool) -> HttpResult:
	return HttpResult.new(200, JSON.stringify({"access_token": "t", "refresh_token": "r", "expires_in": 3600,
		"user": {"id": "u", "is_anonymous": anon, "email": "" if anon else "kaan@example.com"}}))


func test_email_path_never_enters_before_the_code() -> void:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	t.answer("/auth/v1/signup", _session(true))
	t.answer("/auth/v1/user", HttpResult.new(200, "{}"))
	t.answer("/auth/v1/verify", HttpResult.new(400, '{"error_code":"otp_expired"}'))
	var w := _welcome_with(t)
	watch_signals(w)
	(w.find_child("Email", true, false) as Button).pressed.emit()
	assert_eq(w.step, "email", "the e-mail button opens the e-mail step, not the game")
	(w.find_child("EmailInput", true, false) as LineEdit).text = "kaan@example.com"
	await w._on_send()
	assert_eq(w.step, "code")
	assert_signal_not_emitted(w, "picked")
	(w.find_child("CodeInput", true, false) as LineEdit).text = "111111"
	await w._on_verify()
	assert_eq(w.step, "code", "a wrong code stays here")
	assert_signal_not_emitted(w, "picked")
	t.routes.erase("/auth/v1/verify")
	t.answer("/auth/v1/verify", _session(false))
	await w._on_verify()
	assert_eq(w.step, "done")
	assert_signal_emitted_with_parameters(w, "picked", ["email"])


func test_existing_email_signs_in_instead() -> void:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	t.answer("/auth/v1/signup", _session(true))
	t.answer("/auth/v1/user", HttpResult.new(422, '{"error_code":"email_exists"}'))
	t.answer("/auth/v1/otp", HttpResult.new(200, "{}"))
	var w := _welcome_with(t)
	w.show_step("email")
	(w.find_child("EmailInput", true, false) as LineEdit).text = "kaan@example.com"
	await w._on_send()
	assert_eq(w.mode, "login")
	assert_eq(w.step, "code")
	assert_eq(t.calls("/otp").size(), 1)
	assert_string_contains(str(t.calls("/otp")[0]["body"]), '"create_user":false')


func test_email_offline_says_so() -> void:
	var w := WelcomePage.new()
	add_child_autofree(w)
	w.show_step("email")
	(w.find_child("EmailInput", true, false) as LineEdit).text = "kaan@example.com"
	await w._on_send()
	assert_eq(w.step, "email")
	assert_string_contains((w.find_child("Message", true, false) as Label).text, "Sunucuya bağlı değil")


func test_page_stack_below() -> void:
	var st := PageStack.new()
	assert_eq(st.below(), "")
	st.reset("profile")
	assert_eq(st.below(), "")
	st.push("settings")
	assert_eq(st.below(), "profile")


func test_swipe_completes() -> void:
	assert_false(UiPage.swipe_completes(50.0, 720.0, 100.0))
	assert_true(UiPage.swipe_completes(400.0, 720.0, 100.0))
	assert_true(UiPage.swipe_completes(60.0, 720.0, 1500.0), "quick flick")
	assert_false(UiPage.swipe_completes(10.0, 720.0, 1500.0), "too short even when fast")


func test_push_slides_in_and_pop_slides_out() -> void:
	UiFx.reduce_motion = false
	var host := Control.new()
	host.size = Vector2(720, 1280)
	add_child_autofree(host)
	var a := UiPage.new()
	a.page_id = "a"
	var b := UiPage.new()
	b.page_id = "b"
	b.has_back = true
	host.add_child(a)
	host.add_child(b)
	a.open(UiPage.Transition.NONE)
	b.open(UiPage.Transition.PUSH)
	a.close(UiPage.Transition.PUSH)
	await wait_process_frames(2)
	assert_gt(b.offset_left, 0.0, "pushed page comes from the right")
	assert_lt(a.offset_left, 0.0, "the page below drifts left")
	await wait_seconds(UiPage.SLIDE_S + 0.1)
	assert_almost_eq(b.offset_left, 0.0, 0.5)
	assert_false(a.visible)
	assert_almost_eq(a.offset_left, 0.0, 0.5, "hidden page is reset")
	a.open(UiPage.Transition.POP)
	b.close(UiPage.Transition.POP)
	await wait_process_frames(2)
	assert_true(b.closing)
	assert_gt(b.offset_left, 0.0, "popped page leaves to the right")
	await wait_seconds(UiPage.SLIDE_S + 0.1)
	assert_false(b.visible)
	assert_almost_eq(a.offset_left, 0.0, 0.5)
	UiFx.reduce_motion = true
