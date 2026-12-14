extends GutTest
## UI/UX pass: design tokens, safe areas, the responsive top bar (long location
## names never push buttons off screen), the tab bar and the loading screen.


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false


func test_safe_insets_scale_window_to_canvas() -> void:
	# iPhone-like: 1179x2556 window, 720 wide canvas, notch 59 pt*3 on top, 34*3 bottom.
	var ins: Vector4 = UiTheme.safe_insets(Vector2(720, 1561), Vector2i(1179, 2556), Rect2i(0, 177, 1179, 2556 - 177 - 102))
	assert_almost_eq(ins.y, 177.0 * 720.0 / 1179.0, 0.01)
	assert_almost_eq(ins.w, 102.0 * 720.0 / 1179.0, 0.01)
	assert_eq(ins.x, 0.0)
	assert_eq(ins.z, 0.0)
	assert_eq(UiTheme.safe_insets(Vector2(720, 1280), Vector2i(0, 0), Rect2i()), Vector4.ZERO)


func test_cards_stay_phone_width_on_tablets() -> void:
	assert_eq(UiTheme.card_side_margin(720.0), 30.0)
	assert_eq(UiTheme.card_side_margin(960.0), 150.0)
	assert_eq(UiTheme.card_side_margin(500.0), float(UiTheme.SPACE_M))


func test_theme_and_buttons_meet_touch_minimum() -> void:
	assert_not_null(UiTheme.build_theme().get_stylebox("normal", "Button"))
	var b := Button.new()
	UiTheme.style_button(b, "primary")
	assert_gte(b.custom_minimum_size.y, float(UiTheme.TOUCH_MIN))
	assert_eq(UiTheme.button_text("primary"), Color.WHITE)
	assert_eq(UiTheme.button_text("secondary"), UiTheme.NAVY)
	b.free()


func test_location_width_is_capped_by_room() -> void:
	assert_eq(TopHud.location_width(200.0, 500.0), 200.0)
	assert_eq(TopHud.location_width(900.0, 300.0), 300.0)
	assert_eq(TopHud.location_width(900.0, -20.0), 0.0)
	assert_eq(TopHud.online_text(1284, true), "1.284")
	assert_eq(TopHud.online_text(-1, true), "—")


func test_long_location_never_pushes_buttons_off_screen() -> void:
	var hud := TopHud.new()
	add_child_autofree(hud)
	var loc: Label = hud.find_child("Location", true, false)
	loc.text = "Hobyar Mahallesi, Hoca Paşa, Sultanahmet Meydanı Çok Uzun Bir İsim, Fatih, İstanbul ".repeat(4)
	var collect: Button = hud.find_child("Collect", true, false)
	collect.visible = true
	collect.text = "Topla  +12.345"
	await wait_physics_frames(3)
	hud._fit_location()
	await wait_physics_frames(3)
	var width: float = hud.get_viewport_rect().size.x
	var row2: Control = hud.find_child("Row2", true, false)
	assert_lte(row2.size.x, width, "row 2 no wider than the screen")
	assert_lte(row2.get_combined_minimum_size().x, row2.size.x + 0.5, "row 2 no wider than its slot")
	var gear: Control = hud.find_child("Settings", true, false)
	assert_lte(gear.get_global_rect().end.x, width + 0.5, "settings stays on screen")
	assert_lte(collect.get_global_rect().end.x, width + 0.5, "Topla stays on screen")
	assert_true(loc.clip_text)
	assert_lt(loc.custom_minimum_size.x, row2.size.x - collect.size.x, "the label shrinks, not the buttons")


func test_card_exit_animation_then_hides() -> void:
	UiFx.reduce_motion = false
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child_autofree(host)
	var card := PanelContainer.new()
	card.name = "ExitCard"
	card.visible = false
	host.add_child(card)
	UiTheme.frame_card(card)
	card.visible = true
	await wait_seconds(0.3)
	card.hide()
	var scrim: ColorRect = host.find_child("ExitCardScrim", false, false)
	assert_true(card.visible, "still drawn while it shrinks away")
	assert_eq(scrim.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the fading scrim lets taps through")
	await wait_seconds(UiFx.POP_OUT_S + 0.15)
	assert_false(card.visible)
	assert_false(scrim.visible)
	assert_almost_eq(card.modulate.a, 1.0, 0.01, "reset for the next open")
	card.show()
	assert_eq(scrim.mouse_filter, Control.MOUSE_FILTER_STOP)


func test_nav_pill_slides_between_tabs() -> void:
	UiFx.reduce_motion = false
	var nav := BottomNav.new()
	nav.size = Vector2(720, 1280)
	add_child_autofree(nav)
	await wait_process_frames(3)
	var map_tab: Button = nav.find_child("Tab_map", true, false)
	var chat_tab: Button = nav.find_child("Tab_chat", true, false)
	assert_almost_eq(nav.pill_rect().position.x, map_tab.position.x, 0.5, "pill under the active tab")
	var start: float = nav.pill_rect().position.x
	chat_tab.pressed.emit()
	await wait_seconds(BottomNav.SLIDE_S * 0.4)
	var mid: float = nav.pill_rect().position.x
	assert_gt(mid, start + 1.0, "moving towards the new tab")
	assert_lt(mid, chat_tab.position.x - 1.0, "not there yet")
	await wait_seconds(BottomNav.SLIDE_S)
	assert_almost_eq(nav.pill_rect().position.x, chat_tab.position.x, 0.5)
	assert_almost_eq(nav.pill_rect().size.x, chat_tab.size.x, 0.5)
	assert_gt(chat_tab.size.x, map_tab.size.x, "the active tab grew to fit its label")


func test_lerp_rect() -> void:
	var r: Rect2 = BottomNav.lerp_rect(Rect2(0, 0, 10, 10), Rect2(100, 0, 30, 10), 0.5)
	assert_eq(r, Rect2(50, 0, 20, 10))


func test_bottom_nav_tabs() -> void:
	var nav := BottomNav.new()
	add_child_autofree(nav)
	assert_eq(nav.find_child("Bar", true, false).get_child(0).get_child_count(), 9, "5 tabs + 4 gaps")
	var map_tab: Button = nav.find_child("Tab_map", true, false)
	var props_tab: Button = nav.find_child("Tab_properties", true, false)
	assert_eq(map_tab.text, "Harita", "active tab shows its label")
	assert_eq(props_tab.text, "", "inactive tabs are icons only")
	assert_not_null(props_tab.icon)
	watch_signals(nav)
	props_tab.pressed.emit()
	assert_signal_emitted_with_parameters(nav, "tab_selected", ["properties"])
	assert_eq(props_tab.text, "Mülklerim")
	assert_eq(map_tab.text, "")
	assert_gte(props_tab.custom_minimum_size.y, float(UiTheme.TOUCH_MIN))
	assert_true(nav.find_child("Bar", true, false).is_in_group(MapInputBlockers.GROUP))
	assert_gt(nav.covered_height(), 80.0)


func test_frame_card_adds_scrim_that_closes_it() -> void:
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child_autofree(host)
	var card := PanelContainer.new()
	card.name = "TestCard"
	card.visible = false
	host.add_child(card)
	UiTheme.frame_card(card)
	var scrim: ColorRect = host.find_child("TestCardScrim", false, false)
	assert_not_null(scrim)
	assert_false(scrim.visible)
	card.visible = true
	assert_true(scrim.visible)
	assert_lt(scrim.get_index(), card.get_index(), "scrim draws under the card")
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	scrim.gui_input.emit(up)
	assert_false(card.visible)
	assert_false(scrim.visible)


func test_loading_progress_and_ready() -> void:
	assert_eq(LoadingScreen.progress(0, 0), 0.0)
	assert_eq(LoadingScreen.progress(3, 9), 0.25)
	assert_eq(LoadingScreen.progress(12, 0), 1.0)
	assert_false(LoadingScreen.is_ready(3, 9, 2, 1.0))
	assert_false(LoadingScreen.is_ready(12, 0, 1, 2.0), "still building one")
	assert_true(LoadingScreen.is_ready(12, 0, 0, 2.0))
	assert_true(LoadingScreen.is_ready(0, 5, 2, LoadingScreen.TIMEOUT_S), "timeout always wins")
	assert_eq(LoadingScreen.status_text(0.42), "Harita hazırlanıyor…  %42")


func test_loading_logo_matches_boot_splash_size() -> void:
	# Boot splash draws the image unscaled in window pixels; 1179 px window -> 720 canvas.
	var s: Vector2 = LoadingScreen.logo_size(Vector2(541, 678), Vector2(720, 1561), Vector2i(1179, 2556))
	assert_almost_eq(s.x, 541.0 * 720.0 / 1179.0, 0.01)


func test_loading_screen_dismisses_and_frees() -> void:
	var ls := LoadingScreen.new()
	add_child(ls)
	assert_true(ls.is_in_group(MapInputBlockers.GROUP))
	assert_not_null(ls.find_child("Credit", true, false), "OSM credit visible while loading")
	watch_signals(ls)
	ls.dismiss()
	assert_signal_emitted(ls, "finished")
	await wait_physics_frames(2)
	assert_false(is_instance_valid(ls))
