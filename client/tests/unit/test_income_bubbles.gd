extends GutTest
## Map income bubbles (architecture §17.4, ROADMAP 5.8): which buildings get a bubble,
## the local ticking cap, parsing the owned list and the per-building collect on tap.

const STORE := "user://test_bubbles_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"


func after_each() -> void:
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func _row(pending: int, iph: int = 100, cap: int = 8) -> Dictionary:
	return {"property_id": PID, "building_id": "w1", "chunk": [0, 0], "income_per_hour": iph, "cap_hours": cap, "pending": pending, "received_at": 0.0}


func test_threshold_is_ten_percent_of_the_cap() -> void:
	assert_false(IncomeBubbles.wants_bubble(_row(79), 0.0), "cap 800, 79 < 80")
	assert_true(IncomeBubbles.wants_bubble(_row(80), 0.0))
	assert_true(IncomeBubbles.wants_bubble(_row(0), 3600.0), "grows 100 in an hour")
	assert_false(IncomeBubbles.wants_bubble(_row(0, 0), 99999.0), "no income, no bubble")


func test_pending_grows_and_caps() -> void:
	assert_eq(IncomeBubbles.pending_of(_row(100), 1800.0), 150)
	assert_eq(IncomeBubbles.pending_of(_row(100), 999999.0), 800, "capped at income × cap_hours")
	assert_eq(IncomeBubbles.bubble_text(1240), "+1.240")


func test_parse_rows_keeps_only_rows_on_the_map() -> void:
	var d := {"properties": [_row(5), {"property_id": "x", "building_id": null, "chunk": null}]}
	var rows: Array[Dictionary] = IncomeBubbles.parse_rows(d, 42.0)
	assert_eq(rows.size(), 1)
	assert_eq(rows[0]["received_at"], 42.0)
	assert_eq(IncomeBubbles.parse_rows("junk", 0.0).size(), 0)


func test_tap_collects_that_building_only() -> void:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": true}})))
	t.answer("/collect", HttpResult.new(200, '{"collected": 400, "wallet": {"balance": 1400}}'))
	var b := IncomeBubbles.new()
	b.service = BusinessService.new(ApiClient.new(cfg, a, t))
	b.clock = func() -> float: return 10.0
	add_child_autofree(b)
	b.rows = [_row(400)]
	b._shown_pid[0] = PID
	b._shown_count = 1
	await b._on_pressed(0)
	var calls: Array = t.calls("/v1/me/properties/%s/collect" % PID)
	assert_eq(calls.size(), 1)
	assert_eq(b.rows[0]["pending"], 0)
	assert_false(IncomeBubbles.wants_bubble(b.rows[0], 10.0))
