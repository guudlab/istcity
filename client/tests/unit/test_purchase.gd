extends GutTest
## Phase 4 buying (architecture §15.5–§15.7): server fields on PropertyInfo, PurchaseService
## answers and messages, idempotency key reuse, and the panel's two-tap confirm.
## All HTTP goes through MockHttpTransport.

const STORE := "user://test_purchase_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"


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


func _for_sale() -> PropertyInfo:
	var p := PropertyInfo.new()
	p.building_id = "w101"
	p.apply_server({"property_id": PID, "listing": "for_sale", "price": 21600, "income_per_hour": 102, "owner": null})
	return p


func after_each() -> void:
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func test_property_info_reads_price_income_and_owner() -> void:
	var p := _for_sale()
	assert_true(p.can_buy())
	assert_eq(p.price_line(), "Fiyat 21.600 Akçe · saatte 102 Akçe")
	assert_eq(p.sale_line(), "Satılık")
	var mine := PropertyInfo.new()
	mine.apply_server({"property_id": PID, "listing": "owned", "price": null, "income_per_hour": 102, "owner": {"is_me": true}})
	assert_false(mine.can_buy())
	assert_eq(mine.sale_line(), "Sahibi: Sen")
	assert_eq(mine.price_line(), "Saatte 102 Akçe kazandırıyor")
	var theirs := PropertyInfo.new()
	theirs.apply_server({"property_id": PID, "listing": "owned", "price": null, "income_per_hour": 50, "owner": {"is_me": false}})
	assert_eq(theirs.sale_line(), "Sahibi: bir oyuncu · satılık değil")
	assert_eq(theirs.price_line(), "")
	p.mark_bought(102)
	assert_eq(p.sale_line(), "Sahibi: Sen")
	assert_eq(PropertyInfo.group_thousands(338000), "338.000")


func test_parse_answer_and_messages() -> void:
	var ok := PurchaseService.parse_answer(HttpResult.new(200, '{"property": {"property_id": "x", "price": 21600, "income_per_hour": 102, "owner": {"is_me": true}}, "replayed": false, "wallet": {"balance": 28400}}'))
	assert_eq(ok, {"result": "ok", "price": 21600, "income_per_hour": 102, "balance": 28400})
	var changed := PurchaseService.parse_answer(HttpResult.new(409, '{"error": {"code": "price_changed", "message": "price changed", "price": 22000}}'))
	assert_eq(changed, {"result": "price_changed", "price": 22000})
	assert_eq(PurchaseService.message_for(changed), "Fiyat değişti: yeni fiyat 22.000 Akçe. Tekrar dokunarak onayla.")
	var poor := PurchaseService.parse_answer(HttpResult.new(402, '{"error": {"code": "insufficient_funds", "message": "x", "price": 60000, "balance": 50000}}'))
	assert_eq(PurchaseService.message_for(poor), "Yetersiz bakiye: 60.000 Akçe gerekiyor, cüzdanında 50.000 Akçe var.")
	assert_eq(PurchaseService.message_for(PurchaseService.parse_answer(HttpResult.new(409, '{"error": {"code": "limit_reached", "message": "x", "limit": 20}}'))), "En fazla 20 mülk alabilirsin.")
	assert_eq(PurchaseService.parse_answer(HttpResult.new(500, "boom"))["result"], "error")
	assert_eq(PurchaseService.parse_answer(HttpResult.new(409, '{"error": {"code": "already_owned", "message": "x"}}'))["result"], "already_owned")


func test_purchase_reuses_the_key_after_a_network_failure() -> void:
	var t := _transport()
	t.answer("/purchase", HttpResult.new(0, ""))
	t.answer("/purchase", HttpResult.new(200, '{"property": {"price": 21600, "income_per_hour": 102}, "wallet": {"balance": 28400}}'))
	var svc := PurchaseService.new(_api(t))
	assert_eq((await svc.purchase(PID, 21600))["result"], "offline")
	assert_eq((await svc.purchase(PID, 21600))["result"], "ok")
	var calls := t.calls("/v1/properties/%s/purchase" % PID)
	assert_eq(calls.size(), 2)
	var b1: Dictionary = JSON.parse_string(calls[0]["body"])
	var b2: Dictionary = JSON.parse_string(calls[1]["body"])
	assert_eq(int(b1["expected_price"]), 21600)
	assert_eq(b1["idempotency_key"], b2["idempotency_key"])
	assert_eq((await svc.purchase(PID, 0))["result"], "error", "no price, no request")


func test_panel_asks_to_confirm_then_buys_and_shows_the_answer() -> void:
	var t := _transport()
	t.answer("/purchase", HttpResult.new(200, '{"property": {"price": 21600, "income_per_hour": 102}, "wallet": {"balance": 28400}}'))
	var panel := PropertyPanel.new()
	panel.purchases = PurchaseService.new(_api(t))
	add_child_autofree(panel)
	var p := _for_sale()
	p.server_state = "ok"
	panel.show_info(p)
	var buy: Button = panel.find_child("Buy", true, false)
	var offer: Button = panel.find_child("Offer", true, false)
	assert_false(buy.disabled)
	assert_eq(buy.text, "Satın al")
	assert_eq((panel.find_child("Price", true, false) as Label).text, "21.600")
	assert_eq((panel.find_child("Income", true, false) as Label).text, "+102/sa")
	assert_eq((panel.find_child("Status", true, false).get_child(0) as Label).text, "Satılık")
	assert_eq(offer.text, "Teklif ver")
	assert_not_null(buy.icon, "Akçe coin on the buy button")
	await panel._on_buy()
	assert_eq(buy.text, "Onayla", "first tap only asks")
	assert_eq(offer.text, "Vazgeç")
	assert_eq(t.calls("/purchase").size(), 0)
	panel._on_offer()
	assert_eq(buy.text, "Satın al", "Vazgeç cancels")
	await panel._on_buy()
	await panel._on_buy()
	assert_eq(t.calls("/purchase").size(), 1)
	assert_eq(buy.text, "İşletmem", "owned: the button opens the business screen (Phase 5)")
	assert_false(buy.disabled)
	watch_signals(panel)
	await panel._on_buy()
	assert_signal_emitted(panel, "business_requested")
	assert_eq(t.calls("/purchase").size(), 1, "no second purchase")
	assert_eq((panel.find_child("Message", true, false) as Label).text, "Satın alındı! Bina artık senin.")
	assert_eq(p.sale_line(), "Sahibi: Sen")


func test_panel_without_server_keeps_buy_disabled() -> void:
	var panel := PropertyPanel.new()
	add_child_autofree(panel)
	panel.show_info(_for_sale())
	assert_true((panel.find_child("Buy", true, false) as Button).disabled)


func test_sheet_values_for_kaans_layout() -> void:
	var p := _for_sale()
	p.server_state = "ok"
	p.category = "commercial"
	p.levels = 5
	p.footprint_m2 = 286.0
	p.address = "Divanyolu"
	p.display_name = "Alemdar Cd. No. 14"
	assert_eq(p.meta_line(), "%s • 5 kat • 286 m² • Divanyolu" % p.category_label())
	assert_eq(p.status_chip(), "Satılık")
	p.landmark_dist_m = 120.0
	assert_eq(p.tourist_value(), "Evet · 120 m")
	p.landmark_dist_m = 900.0
	assert_eq(p.tourist_value(), "Hayır")
	p.landmark_dist_m = -1.0
	assert_eq(p.tourist_value(), "—")
	p.mark_bought(102)
	assert_eq(p.status_chip(), "Senin")
	assert_eq(p.price_value(), "—")
	assert_eq(p.income_value(), "+102/sa")
	var q := PropertyInfo.new()
	assert_eq(q.status_chip(), "", "no server, no invented status")
