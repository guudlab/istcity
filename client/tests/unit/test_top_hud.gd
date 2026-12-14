extends GutTest
## Top bar helpers and the mahalle locator (architecture §14.8).

const DOC := '{"format":1,"district":"Fatih","mahalleler":[{"name":"Alemdar","outers":[[0,0,100,0,100,100,0,100]]},{"name":"Cankurtaran","outers":[[200,0,300,0,300,100,200,100]]}]}'


func _session(email: String, anon: bool) -> AuthSession:
	var s := AuthSession.new()
	s.email = email
	s.is_anonymous = anon
	return s


func test_initials() -> void:
	assert_eq(TopHud.initials_for(null), "M")
	assert_eq(TopHud.initials_for(_session("", true)), "M")
	assert_eq(TopHud.initials_for(_session("kaan.ayyildiz@ornek.com", false)), "KA")
	assert_eq(TopHud.initials_for(_session("kaan_ayyildiz@ornek.com", false)), "KA")
	assert_eq(TopHud.initials_for(_session("kaan@ornek.com", false)), "KA")
	assert_eq(TopHud.initials_for(_session("123@ornek.com", false)), "M")


func test_online_text_groups_thousands() -> void:
	assert_eq(TopHud.online_text(-1), "— çevrimiçi")
	assert_eq(TopHud.online_text(7), "7 çevrimiçi")
	assert_eq(TopHud.online_text(1284), "1.284 çevrimiçi")
	assert_eq(TopHud.group_thousands(1234567), "1.234.567")


func test_locator_names_point_and_falls_back() -> void:
	var loc := MahalleLocator.from_json_text(DOC)
	assert_eq(loc.size(), 2)
	assert_eq(loc.label_at(Vector2(50, 50)), "Alemdar, Fatih")
	assert_eq(loc.label_at(Vector2(250, 50)), "Cankurtaran, Fatih")
	assert_eq(loc.label_at(Vector2(150, 50)), "Fatih")
	assert_eq(MahalleLocator.from_json_text("bad").label_at(Vector2.ZERO, "Bölge"), "Bölge")


func test_real_region_file_finds_sultanahmet() -> void:
	var loc := MahalleLocator.load_region("historical_peninsula")
	assert_gt(loc.size(), 100)
	# World origin (41.0082, 28.9784) is next to Hagia Sophia.
	assert_string_ends_with(loc.label_at(Vector2.ZERO), ", Fatih")


func test_hud_builds_without_backend() -> void:
	var hud := TopHud.new()
	add_child_autofree(hud)
	assert_not_null(hud.find_child("Avatar", true, false))
	var card: Control = hud.find_child("SettingsCard", true, false)
	assert_false(card.visible)
	hud.toggle_settings()
	assert_true(card.visible)
	assert_true(card.is_in_group(MapInputBlockers.GROUP))
