extends GutTest
## iPhone feedback (14 Dec 2026): keyboard dismissal and height, scrolling pages
## under the tab bar, property cards that fit their content, readable names.


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false


func test_keyboard_height_to_canvas() -> void:
	assert_eq(KeyboardHelper.to_canvas(0.0, 1280.0, 2868.0), 0.0)
	assert_almost_eq(KeyboardHelper.to_canvas(1000.0, 1280.0, 2560.0), 500.0, 0.01)
	assert_eq(KeyboardHelper.to_canvas(300.0, 1280.0, 0.0), 0.0)


func test_tap_outside_a_field_closes_the_keyboard() -> void:
	var host := Control.new()
	host.size = Vector2(720, 1280)
	add_child_autofree(host)
	var helper := KeyboardHelper.new()
	add_child_autofree(helper)
	var field := LineEdit.new()
	field.position = Vector2(100, 100)
	field.size = Vector2(300, 60)
	host.add_child(field)
	field.grab_focus()
	assert_true(field.has_focus())
	var inside := InputEventMouseButton.new()
	inside.button_index = MOUSE_BUTTON_LEFT
	inside.pressed = true
	inside.position = Vector2(150, 120)
	helper._input(inside)
	await wait_process_frames(1)
	assert_true(field.has_focus(), "a tap in the field keeps it")
	var outside := inside.duplicate() as InputEventMouseButton
	outside.position = Vector2(500, 900)
	helper._input(outside)
	await wait_process_frames(1)
	assert_false(field.has_focus(), "a tap elsewhere closes the keyboard")
	assert_true(KeyboardHelper.is_text_field(field))
	assert_false(KeyboardHelper.is_text_field(Button.new()))


func test_page_tail_clears_the_tab_bar() -> void:
	assert_eq(UiPage.tail_height(112.0, 34.0, 0.0), 112.0 + UiTheme.SPACE_S)
	assert_eq(UiPage.tail_height(112.0, 34.0, 40.0), 72.0 + UiTheme.SPACE_S)
	assert_eq(UiPage.tail_height(0.0, 50.0, 0.0), 50.0 + UiTheme.SPACE_S)


func test_cards_and_buttons_let_drags_scroll() -> void:
	var p := PanelContainer.new()
	assert_eq(UiPage.scroll_friendly_filter(p), Control.MOUSE_FILTER_PASS)
	var b := Button.new()
	assert_eq(UiPage.scroll_friendly_filter(b), Control.MOUSE_FILTER_PASS)
	var e := LineEdit.new()
	assert_eq(UiPage.scroll_friendly_filter(e), e.mouse_filter, "text fields keep their input")
	var l := Label.new()
	assert_eq(UiPage.scroll_friendly_filter(l), Control.MOUSE_FILTER_IGNORE)
	p.free()
	b.free()
	e.free()
	l.free()


func test_page_body_passes_drags_and_keyboard_shortens_it() -> void:
	var page := UiPage.new()
	page.page_id = "t"
	page.bottom_inset = 112.0
	add_child_autofree(page)
	page.open(UiPage.Transition.NONE)
	var card := PanelContainer.new()
	page.body.add_child(card)
	assert_eq(card.mouse_filter, Control.MOUSE_FILTER_PASS)
	var tail: Control = page.find_child("Tail", true, false)
	assert_gt(tail.custom_minimum_size.y, 100.0, "content can scroll above the tab bar")
	EventBus.keyboard_height_changed.emit(600.0)
	assert_lt(tail.custom_minimum_size.y, 20.0)
	var margin := page.get_child(1) as MarginContainer
	assert_gte(margin.get_theme_constant("margin_bottom"), 600)
	EventBus.keyboard_height_changed.emit(0.0)
	assert_eq(margin.get_theme_constant("margin_bottom"), 0, "the list runs under the tab bar")


func test_fallback_name() -> void:
	assert_eq(PropertiesPage.fallback_name("w530248204"), "Bina #8204")
	assert_eq(PropertiesPage.fallback_name(""), "Bina")


func test_property_card_fits_its_content() -> void:
	var page := PropertiesPage.new()
	add_child_autofree(page)
	page.open(UiPage.Transition.NONE)
	var card: Button = page._card({"property_id": "p1", "building_id": "w530248204", "price_paid": 13300, "income_per_hour": 80, "pending": 2})
	page.body.add_child(card)
	await wait_process_frames(2)
	var chip: Control = card.find_child("Status", true, false)
	assert_not_null(chip)
	assert_true(card.get_global_rect().encloses(chip.get_global_rect()), "the İşletme kur chip stays inside the card")
	assert_gte(card.size.y, (card.get_child(0) as Control).get_combined_minimum_size().y - 0.5)
