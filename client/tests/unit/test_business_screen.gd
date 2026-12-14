extends GutTest
## Phase 5 business screen (architecture §17.7): BusinessView texts and row states,
## BusinessPage open flow and event card, EventPlay mini-game with a fake clock.
## All HTTP goes through MockHttpTransport.

const STORE := "user://test_business_screen_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"
const EID := "99999999-2222-4333-8444-555555555555"

const CATALOG := {
	"economy_version": 2, "open_cost": 0.1, "base_cap_hours": 8,
	"levels": {"max": 5, "cost": [0.4, 0.7, 1.0, 1.5], "income_mult": [1.0, 1.25, 1.55, 1.9, 2.3], "cap_hours_per_level": 1},
	"events": {"reward_hours": 2.0, "window_s": 120, "grace_s": 15, "min_s_per_task": 4, "tasks_min": 3, "tasks_max": 5, "daily_limit": 8},
	"name": {"min": 2, "max": 24},
	"types": [
		{"id": "kafe", "name": "Kafe", "icon": "coffee_02", "income_factor": 1.3, "categories": ["commercial"], "min_area_m2": 0,
			"event": {"id": "turist_kafilesi", "title": "Turist kafilesi geldi", "task": "sipariş"},
			"upgrades": [
				{"id": "teras_kati", "name": "Teras katı", "icon": "sun_03", "cost": 0.2, "effect": "income_pct", "value": 0.18, "flavour": "boğaz manzarası"},
				{"id": "espresso_makinesi", "name": "Espresso makinesi", "icon": "coffee_01", "cost": 0.08, "effect": "event_reward_pct", "value": 0.25, "flavour": ""},
				{"id": "celik_kasa", "name": "Çelik kasa", "icon": "safe", "cost": 0.06, "effect": "cap_hours", "value": 2, "flavour": "kasa büyür"}]}],
}

const DETAIL := {
	"property_id": PID, "building_id": "w101", "region": "historical_peninsula", "chunk": [3, -2], "category": "commercial",
	"area_m2": 120, "place": "Divanyolu Caddesi", "price_paid": 21600, "income_per_hour": 300, "cap_hours": 9, "pending": 1000,
	"last_collected_at": "2026-12-14T10:00:00.000Z", "full_at": "2026-12-14T19:00:00.000Z", "server_time": "2026-12-14T12:00:00.000Z",
	"business": {"type": "kafe", "name": "Sur Kahvesi", "level": 2, "upgrades": ["teras_kati"]},
	"event": {"event_id": EID, "kind": "turist_kafilesi", "tasks": 3, "status": "offered", "expires_at": "2026-12-14T12:30:00.000Z", "started_at": null},
	"costs": {"open": null, "level": 15100, "upgrades": {"espresso_makinesi": 1730, "celik_kasa": 1300}},
	"allowed_types": [], "default_name": null, "events_today": 2, "events_daily_limit": 8,
}


func _transport() -> MockHttpTransport:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	return t


func _api(t: MockHttpTransport) -> ApiClient:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": true}})))
	return ApiClient.new(cfg, a, t)


func after_each() -> void:
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func _cat() -> BusinessCatalog:
	return BusinessCatalog.from_json(CATALOG)


func _detail(over: Dictionary = {}) -> BusinessDetail:
	var d: Dictionary = DETAIL.duplicate(true)
	d.merge(over, true)
	return BusinessDetail.from_json(d, 1000.0)


func test_view_texts() -> void:
	var d := _detail()
	var c := _cat()
	assert_eq(BusinessView.title(d), "Sur Kahvesi")
	assert_eq(BusinessView.subtitle(d, c), "Kafe • Seviye 2 • Divanyolu Caddesi")
	assert_eq(BusinessView.rate_chip(d), "+300/sa")
	assert_string_contains(BusinessView.store_caption(d, 1000.0), "Sen yokken kazandın")
	assert_string_contains(BusinessView.store_footer(d, 1000.0), "üst sınır 9 sa")
	assert_string_contains(BusinessView.store_footer(d, 1000.0 + 8 * 3600.0), "Kasa doldu")


func test_view_event_card_states() -> void:
	var c := _cat()
	var card: Dictionary = BusinessView.event_card(_detail(), c)
	assert_true(card["visible"])
	assert_eq(card["button"], "Başla")
	assert_string_contains(str(card["text"]), "ödül +600 Akçe")
	assert_eq(BusinessView.event_card(_detail({"events_today": 8}), c)["button"], "")
	assert_eq(BusinessView.event_card(_detail({"event": null}), c)["title"], "Sıradaki etkinlik yakında")
	var espresso := _detail({"business": {"type": "kafe", "name": "X", "level": 2, "upgrades": ["espresso_makinesi"]}})
	assert_eq(BusinessView.event_reward(espresso, c), 750, "+25 % from the espresso upgrade")
	assert_false(BusinessView.event_card(_detail({"business": null}), c)["visible"])


func test_view_upgrade_rows() -> void:
	var rows: Array[Dictionary] = BusinessView.upgrade_rows(_detail(), _cat(), 1500)
	assert_eq(rows.size(), 4)
	assert_eq(rows[0]["id"], "level")
	assert_eq(rows[0]["name"], "Seviye atla: 2 → 3")
	assert_eq(rows[0]["state"], "poor", "15.100 > 1.500")
	assert_eq(rows[1]["state"], "bought", "teras katı")
	assert_eq(rows[2]["state"], "poor", "espresso 1.730 > 1.500")
	assert_eq(rows[3]["state"], "buy", "kasa 1.300 <= 1.500")
	var maxed := _detail({"business": {"type": "kafe", "name": "X", "level": 5, "upgrades": []}})
	assert_eq(BusinessView.upgrade_rows(maxed, _cat(), 99999)[0]["state"], "max")


func test_view_type_cards_and_default_name() -> void:
	var d := _detail({"business": null, "allowed_types": ["kafe"], "default_name": "Divanyolu Kafe"})
	var cards: Array[Dictionary] = BusinessView.type_cards(d, _cat())
	assert_eq(cards.size(), 1)
	assert_eq(cards[0]["name"], "Kafe")
	assert_string_contains(str(cards[0]["line"]), "Gelir ×1,3")
	assert_eq(BusinessView.title(d), "İşletme kur")
	assert_false(BusinessPage.default_name_for(d, _cat(), "kafe").is_empty())


func test_event_play_runs_and_pays() -> void:
	var t := _transport()
	t.answer("/complete", HttpResult.new(200, '{"reward": 600, "wallet": {"balance": 9000}}'))
	var play := EventPlay.new()
	play.service = BusinessService.new(_api(t))
	var now: Array[float] = [0.0]
	play.clock = func() -> float: return now[0]
	add_child_autofree(play)
	watch_signals(play)
	play.play(EID, 3, 120.0, 12.0, "Turist kafilesi geldi", "sipariş", 600)
	assert_true(play.visible)
	assert_true(play.find_child("Finish", true, false) == null or (play.find_child("Finish", true, false) as Button).disabled)
	play.tap(0)
	now[0] = 4.5
	play.tap(1)
	now[0] = 9.0
	play.tap(2)
	now[0] = 14.0
	play._update()
	assert_true(play.run.can_finish(now[0]))
	await play._on_finish()
	assert_eq(t.calls("/complete").size(), 1)
	assert_signal_emitted(play, "finished")
	assert_false(play.visible)
	var r: Dictionary = get_signal_parameters(play, "finished")[0]
	assert_eq(r["result"], "ok")
	assert_eq(r["balance"], 9000)


func test_event_play_expires() -> void:
	var play := EventPlay.new()
	var now: Array[float] = [0.0]
	play.clock = func() -> float: return now[0]
	add_child_autofree(play)
	watch_signals(play)
	play.play(EID, 3, 120.0, 12.0, "T", "sipariş", 1)
	now[0] = 200.0
	play._update()
	assert_signal_emitted_with_parameters(play, "finished", [{"result": "event_expired"}])
