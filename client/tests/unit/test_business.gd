extends GutTest
## Phase 5 client services (architecture §17.7): catalog and detail parsing, display lines,
## local ticking, the event mini-game timing, service answers and idempotency key reuse.
## All HTTP goes through MockHttpTransport.

const STORE := "user://test_business_auth.cfg"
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


func test_catalog_parses_and_describes() -> void:
	var c := BusinessCatalog.from_json(CATALOG)
	assert_not_null(c)
	assert_eq(c.economy_version, 2)
	assert_eq(c.type_name("kafe"), "Kafe")
	assert_eq(c.type_icon("kafe"), "coffee_02")
	assert_eq(c.type_name("yok"), "yok")
	assert_eq(c.upgrades_of("kafe").size(), 3)
	assert_eq(c.event_of("kafe")["title"], "Turist kafilesi geldi")
	assert_eq(BusinessCatalog.effect_line(c.upgrades_of("kafe")[0]), "Gelir +%18 · boğaz manzarası")
	assert_eq(BusinessCatalog.effect_line(c.upgrades_of("kafe")[1]), "Etkinlik ödülü +%25")
	assert_eq(BusinessCatalog.effect_line(c.upgrades_of("kafe")[2]), "Kasa +2 sa · kasa büyür")
	assert_eq(c.level_line(2), "Gelir ×1,25 → ×1,55 · kasa +1 sa")
	assert_eq(c.level_line(5), "")
	assert_null(BusinessCatalog.from_json({"types": []}))
	assert_null(BusinessCatalog.from_json("x"))


func test_detail_parses_and_ticks() -> void:
	var d := BusinessDetail.from_json(DETAIL, 100.0)
	assert_not_null(d)
	assert_true(d.has_business())
	assert_eq(d.level(), 2)
	assert_true(d.has_upgrade("teras_kati"))
	assert_eq(d.chunk, Vector2i(3, -2))
	assert_eq(d.cost_level, 15100)
	assert_eq(d.cost_open, -1)
	assert_eq(d.cost_upgrades["celik_kasa"], 1300)
	assert_eq(d.event_status(), "offered")
	assert_eq(d.pending_at(100.0), 1000)
	assert_eq(d.pending_at(100.0 + 3600.0), 1300)
	assert_eq(d.pending_at(100.0 + 3600.0 * 20), 2700, "never above the cap (300 × 9)")
	assert_eq(d.away_s(100.0), 7200)
	assert_eq(d.until_full_s(100.0), 7 * 3600)
	assert_almost_eq(d.store_fill(100.0), 1000.0 / 2700.0, 0.001)
	assert_eq(BusinessDetail.duration_text(6 * 3600 + 12 * 60), "6 sa 12 dk")
	assert_eq(BusinessDetail.duration_text(2 * 3600), "2 sa")
	assert_eq(BusinessDetail.duration_text(30), "1 dk")
	assert_eq(BusinessDetail.duration_text(0), "0 dk")
	d.apply_write({"business": {"type": "kafe", "name": "Sur Kahvesi", "level": 3, "upgrades": ["teras_kati"]}, "income_per_hour": 400, "cap_hours": 10}, 200.0)
	assert_eq(d.level(), 3)
	assert_eq(d.pending_at(200.0), 0)
	assert_eq(d.until_full_s(200.0), 10 * 3600)
	assert_null(BusinessDetail.from_json({}, 0.0))


func test_detail_without_business() -> void:
	var j: Dictionary = DETAIL.duplicate(true)
	j["business"] = null
	j["event"] = null
	j["costs"] = {"open": 2160, "level": null, "upgrades": {}}
	j["allowed_types"] = ["kafe", "lokanta"]
	j["default_name"] = "Divanyolu Kafe"
	var d := BusinessDetail.from_json(j, 0.0)
	assert_false(d.has_business())
	assert_eq(d.level(), 0)
	assert_eq(d.cost_open, 2160)
	assert_eq(d.cost_level, -1)
	assert_eq(Array(d.allowed_types), ["kafe", "lokanta"])
	assert_eq(d.default_name, "Divanyolu Kafe")
	assert_eq(d.event_status(), "")


func test_event_run_timing() -> void:
	var r := EventRun.start(3, 120.0, 12.0, 10.0)
	assert_false(r.can_finish(10.0))
	assert_true(r.tap(0, 10.0))
	assert_false(r.tap(1, 11.0), "one order at a time")
	assert_false(r.tap(0, 20.0), "already tapped")
	assert_true(r.tap(1, 14.3))
	assert_true(r.tap(2, 18.6))
	assert_eq(r.done_count(18.6), 2)
	assert_almost_eq(r.progress(2, 20.7), 0.5, 0.01)
	assert_true(r.can_finish(23.0))
	assert_false(r.failed(23.0))
	var slow := EventRun.start(3, 120.0, 12.0, 0.0)
	slow.tap(0, 1.0)
	assert_true(slow.failed(121.0))
	assert_false(slow.tap(1, 121.0), "no taps after the window")
	assert_eq(slow.time_left(200.0), 0.0)


func test_parse_answer_and_messages() -> void:
	var ok := BusinessService.parse_answer(HttpResult.new(200, '{"cost": 2160, "business": {"level": 1}, "income_per_hour": 300, "cap_hours": 8, "wallet": {"balance": 9000}}'))
	assert_eq(ok["result"], "ok")
	assert_eq(ok["balance"], 9000)
	assert_eq(int(ok["cost"]), 2160)
	var poor := BusinessService.parse_answer(HttpResult.new(402, '{"error": {"code": "insufficient_funds", "message": "x", "price": 15100, "balance": 900}}'))
	assert_eq(BusinessService.message_for(poor), "Yetersiz bakiye: 15.100 Akçe gerekiyor, cüzdanında 900 Akçe var.")
	var lim := BusinessService.parse_answer(HttpResult.new(429, '{"error": {"code": "event_limit", "message": "x", "limit": 8}}'))
	assert_eq(BusinessService.message_for(lim), "Bugünlük etkinlik hakkın doldu (8). Yarın yine gel!")
	assert_eq(BusinessService.parse_answer(HttpResult.new(422, '{"error": {"code": "bad_name", "message": "x"}}'))["result"], "bad_name")
	assert_eq(BusinessService.parse_answer(HttpResult.new(500, "boom"))["result"], "error")


func test_writes_keep_the_key_after_a_network_failure() -> void:
	var t := _transport()
	t.answer("/upgrade", HttpResult.new(0, ""))
	t.answer("/upgrade", HttpResult.new(200, '{"business": {"level": 3}, "wallet": {"balance": 1}}'))
	var svc := BusinessService.new(_api(t))
	assert_eq((await svc.buy_upgrade(PID, "level", 15100))["result"], "offline")
	assert_eq((await svc.buy_upgrade(PID, "level", 15100))["result"], "ok")
	var calls := t.calls("/v1/me/properties/%s/upgrade" % PID)
	assert_eq(calls.size(), 2)
	var k1: String = JSON.parse_string(calls[0]["body"])["idempotency_key"]
	var k2: String = JSON.parse_string(calls[1]["body"])["idempotency_key"]
	assert_eq(k1, k2, "retry after no answer reuses the key")
	assert_eq(JSON.parse_string(calls[1]["body"])["upgrade"], "level")
	t.answer("/upgrade", HttpResult.new(200, '{"business": {"level": 4}, "wallet": {"balance": 1}}'))
	await svc.buy_upgrade(PID, "level", 20000)
	var k3: String = JSON.parse_string(t.calls("/upgrade")[2]["body"])["idempotency_key"]
	assert_ne(k3, k2, "a new action gets a new key")


func test_catalog_and_detail_through_the_service() -> void:
	var t := _transport()
	t.answer("/v1/catalog/businesses", HttpResult.new(200, JSON.stringify(CATALOG), {"etag": "\"businesses-2\""}))
	t.answer("/v1/me/properties/", HttpResult.new(200, JSON.stringify(DETAIL)))
	var svc := BusinessService.new(_api(t))
	var c := await svc.load_catalog()
	assert_eq(c.type_name("kafe"), "Kafe")
	t.routes["/v1/catalog/businesses"] = [HttpResult.new(304, "")]
	assert_eq(await svc.load_catalog(), c, "304 keeps the cached catalog")
	var d := await svc.detail(PID)
	assert_eq(d.business["name"], "Sur Kahvesi")
	t.answer("/events/", HttpResult.new(200, '{"event_id": "e", "tasks": 4, "window_s": 120, "min_s": 16}'))
	var s := await svc.start_event(EID)
	assert_eq([s["result"], s["tasks"], s["min_s"]], ["ok", 4, 16])
