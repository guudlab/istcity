extends GutTest
## Loading and message polish (Kaan, 14 Dec 2026): skeletons instead of
## "Yükleniyor…", text that fades in instead of popping, one side inset, the
## animated welcome screen.


func after_each() -> void:
	UiFx.reduce_motion = false


func test_skeleton_rows_and_replacement() -> void:
	var list := VBoxContainer.new()
	add_child_autofree(list)
	UiKit.show_skeleton(list, 3)
	var sk: Node = list.get_node_or_null("Skeleton")
	assert_not_null(sk)
	assert_eq(sk.get_child_count(), 3)
	UiKit.show_skeleton(list, 3)
	assert_eq(list.get_child_count(), 1, "never twice")
	UiKit.drop_skeleton(list)
	assert_eq(list.get_child_count(), 0)
	list.add_child(Label.new())
	UiKit.show_skeleton(list, 3)
	assert_null(list.get_node_or_null("Skeleton"), "a list with rows keeps them while it refreshes")


func test_show_text_fades_in() -> void:
	var l := Label.new()
	l.visible = false
	add_child_autofree(l)
	UiFx.show_text(l, "Sunucuya ulaşılamadı.")
	assert_true(l.visible)
	assert_eq(l.text, "Sunucuya ulaşılamadı.")
	assert_lt(l.modulate.a, 0.5, "starts transparent")
	await wait_seconds(UiFx.TEXT_IN_S + 0.1)
	assert_almost_eq(l.modulate.a, 1.0, 0.01)
	UiFx.show_text(l, "Sunucuya ulaşılamadı.")
	assert_almost_eq(l.modulate.a, 1.0, 0.01, "same text does not flicker")
	UiFx.show_text(l, "")
	assert_eq(l.text, "")


func test_show_text_reduce_motion() -> void:
	UiFx.reduce_motion = true
	var l := Label.new()
	add_child_autofree(l)
	UiFx.show_text(l, "Tamam")
	assert_eq(l.modulate.a, 1.0)


func test_pulse_on_off() -> void:
	var c := Control.new()
	add_child_autofree(c)
	UiFx.pulse(c, true)
	await wait_seconds(0.4)
	assert_lt(c.modulate.a, 0.95)
	UiFx.pulse(c, false)
	assert_eq(c.modulate.a, 1.0)


func test_one_side_inset() -> void:
	assert_eq(UiTheme.page_side(720.0), float(UiTheme.SPACE_L))
	assert_gt(UiTheme.page_side(1400.0), 300.0, "tablets: centred column")


func test_welcome_animates_in() -> void:
	var w := WelcomePage.new()
	add_child_autofree(w)
	await wait_seconds(0.3)
	var card: Control = w.find_child("JoinCard", true, false)
	var city: WelcomeCity = w.find_child("City", true, false)
	assert_lt(card.modulate.a, 0.5, "card waits for the city and the wordmark")
	assert_gt(city.building_count(), 10)
	assert_eq((w.find_child("Wordmark", true, false) as Control).get_child_count(), "iCityLive".length())
	await wait_seconds(2.4)
	assert_almost_eq(card.modulate.a, 1.0, 0.01)


func test_city_helpers() -> void:
	assert_eq(WelcomeCity.iso(0, 0, 0, 100.0, Vector2(50, 10)), Vector2(50, 10))
	assert_eq(WelcomeCity.iso(1, 0, 0, 100.0, Vector2.ZERO), Vector2(50, 25))
	assert_eq(WelcomeCity.iso(0, 0, 1, 100.0, Vector2.ZERO), Vector2(0, -50))
	assert_eq(WelcomeCity.back_out(0.0), 0.0)
	assert_eq(WelcomeCity.back_out(1.0), 1.0)
	assert_gt(WelcomeCity.back_out(0.7), 1.0, "overshoots before settling")
	assert_true(WelcomePage.code_complete("123456"))
	assert_false(WelcomePage.code_complete("12345"))
	assert_false(WelcomePage.code_complete("12a456"))
