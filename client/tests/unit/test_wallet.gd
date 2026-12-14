extends GutTest
## Phase 4 client wallet (architecture §15.7): parsing, display ticking, refresh and "Topla".
## All HTTP goes through MockHttpTransport.

const STORE := "user://test_wallet_auth.cfg"
var local_now: float = 100.0


func _wallet_json(balance: int, pending: int, iph: int, props: int, full_in_s: int = 3600) -> String:
	var server := 1_800_000_000
	return JSON.stringify({
		"balance": balance, "pending": pending, "income_per_hour": iph, "cap_hours": 8, "properties": props,
		"full_at": null if props == 0 else Time.get_datetime_string_from_unix_time(server + full_in_s) + ".000Z",
		"server_time": Time.get_datetime_string_from_unix_time(server) + ".000Z",
	})


func _service(t: MockHttpTransport) -> WalletService:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": true}})))
	var w := WalletService.new()
	w.api = ApiClient.new(cfg, a, t)
	w.clock = func() -> float: return local_now
	w.set_process(false)
	add_child_autofree(w)
	return w


func _transport() -> MockHttpTransport:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	return t


func after_each() -> void:
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func test_state_parses_and_ticks_up_to_the_cap() -> void:
	var w := WalletState.from_json(JSON.parse_string(_wallet_json(45_000, 100, 360, 2)), 10.0)
	assert_eq(w.balance, 45_000)
	assert_eq(w.pending_at(10.0), 100)
	assert_eq(w.pending_at(20.0), 101, "360/h = 1 Akçe per 10 s")
	assert_eq(w.pending_at(10.0 + 3599.0), 459)
	assert_false(w.is_full(10.0 + 3599.0))
	assert_true(w.is_full(10.0 + 3600.0))
	assert_eq(w.pending_at(10.0 + 100_000.0), 360 * 8, "never above the total cap")
	assert_eq(w.pending_at(0.0), 100, "time going backwards adds nothing")
	assert_null(WalletState.from_json({"x": 1}, 0.0))
	assert_eq(WalletState.unix_from_iso("2026-12-14T14:00:00.000Z"), Time.get_unix_time_from_datetime_string("2026-12-14T14:00:00"))
	assert_eq(WalletState.unix_from_iso(null), 0)


func test_no_properties_means_no_pending() -> void:
	var w := WalletState.from_json(JSON.parse_string(_wallet_json(50_000, 0, 0, 0)), 0.0)
	assert_eq(w.pending_at(99_999.0), 0)
	assert_false(w.is_full(99_999.0))


func test_hud_texts() -> void:
	assert_eq(TopHud.akce_text(null), "—")
	var w := WalletState.from_json(JSON.parse_string(_wallet_json(1_234_567, 0, 0, 0)), 0.0)
	assert_eq(TopHud.akce_text(w), "1.234.567")
	assert_eq(TopHud.collect_text(1234, false), "Topla  +1.234")
	assert_eq(TopHud.collect_text(2880, true), "Dolu  +2.880")


func test_refresh_reads_the_wallet_and_offline_clears_it() -> void:
	var t := _transport()
	t.answer("/v1/me/wallet", HttpResult.new(200, _wallet_json(45_000, 10, 100, 1)))
	t.answer("/v1/me/wallet", HttpResult.new(0, ""))
	var w := _service(t)
	watch_signals(w)
	await w.refresh()
	assert_eq(w.state.balance, 45_000)
	assert_signal_emitted(w, "changed")
	await w.refresh()
	assert_null(w.state, "offline: no balance is shown as current")


func test_collect_posts_a_key_reuses_it_after_a_network_failure_and_refreshes() -> void:
	var t := _transport()
	t.answer("/v1/me/wallet", HttpResult.new(200, _wallet_json(45_000, 300, 100, 1)))
	t.answer("/v1/me/collect", HttpResult.new(0, ""))
	t.answer("/v1/me/collect", HttpResult.new(200, JSON.stringify({"collected": 300, "properties": 1, "replayed": false, "wallet": {"balance": 45_300}})))
	var w := _service(t)
	await w.refresh()
	watch_signals(w)
	assert_eq(await w.collect(), 0, "offline: nothing paid")
	assert_eq(await w.collect(), 300)
	assert_signal_emitted_with_parameters(w, "collected", [300])
	var calls := t.calls("/v1/me/collect")
	assert_eq(calls.size(), 2)
	var k1: String = (JSON.parse_string(calls[0]["body"]) as Dictionary)["idempotency_key"]
	var k2: String = (JSON.parse_string(calls[1]["body"]) as Dictionary)["idempotency_key"]
	assert_eq(k1.length(), 32)
	assert_eq(k1, k2, "the retry carries the same key, so the server cannot pay twice")
	assert_eq(calls[1]["method"], HTTPClient.METHOD_POST)
	assert_true(Array(calls[1]["headers"]).has("Content-Type: application/json"))
	assert_eq(t.calls("/v1/me/wallet").size(), 2, "refreshed after Topla")


func test_hud_shows_balance_and_collect_button_from_the_wallet() -> void:
	var t := _transport()
	t.answer("/v1/me/wallet", HttpResult.new(200, _wallet_json(45_000, 50, 100, 1)))
	var w := _service(t)
	var hud := TopHud.new()
	hud.wallet = w
	add_child_autofree(hud)
	var button: Button = hud.find_child("Collect", true, false)
	assert_false(button.visible, "no wallet yet")
	await w.refresh()
	hud._refresh_collect()
	assert_true(button.visible)
	assert_eq(button.text, "Topla  +50")
	assert_false(button.disabled)
	assert_true(button.is_in_group(MapInputBlockers.GROUP))
