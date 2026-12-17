extends GutTest
## Phase 6 client (architecture §18.10): SocialService answers and keys, SocialView texts,
## and the pages and the building sheet rendering server answers. HTTP goes through
## MockHttpTransport; nothing is invented on the client.

const STORE := "user://test_social_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"
const OID := "22222222-2222-4333-8444-555555555555"
const LID := "33333333-2222-4333-8444-555555555555"


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func _transport() -> MockHttpTransport:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	return t


func _social(t: MockHttpTransport) -> SocialService:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": false}})))
	return SocialService.new(ApiClient.new(cfg, a, t))


func test_levels_and_messages() -> void:
	assert_eq([0, 49, 50, 200, 800, 4050].map(func(x: int) -> int: return SocialService.level_of(x)), [1, 1, 2, 3, 5, 10])
	assert_eq(SocialService.xp_for_level(5), 800)
	var p: Dictionary = SocialView.xp_progress(500)
	assert_eq(p["level"], 4)
	assert_almost_eq(float(p["fill"]), (500.0 - 450.0) / (800.0 - 450.0), 0.001)
	assert_eq(SocialService.message_for({"result": "bad_amount", "min": 10800, "max": 216000}), "Tutar 10.800 ile 216.000 Akçe arasında olmalı.")
	assert_string_contains(SocialService.message_for({"result": "needs_link"}), "e-posta")
	assert_eq(SocialService.message_for({"result": "weird"}), SocialService.MESSAGES["error"])


func test_view_rows() -> void:
	var now: int = SocialView.unix_of("2026-12-14T12:00:00.000Z")
	var o := {"offer_id": OID, "amount": 15000, "status": "open", "expires_at": "2026-12-16T12:00:00.000Z", "title": "Sur Kahvesi",
		"buyer": {"name": "Ayşe"}, "seller": {"name": "Kaan"}}
	var inc: Dictionary = SocialView.offer_row(o, true, now)
	assert_eq(inc["line"], "Teklif veren: Ayşe · 15.000 Akçe · 48 sa kaldı")
	assert_eq(inc["actions"], ["accept", "reject"])
	var out: Dictionary = SocialView.offer_row(o, false, now)
	assert_eq(out["actions"], ["withdraw"])
	o["status"] = "accepted"
	assert_eq(SocialView.offer_row(o, true, now)["actions"], [])
	assert_eq(SocialView.offer_row(o, true, now)["status"], "Kabul edildi")
	var l: Dictionary = SocialView.listing_row({"title": "Bina", "price": 31000, "income_per_hour": 150, "mahalle": "Sultanahmet",
		"business": {"name": "Sur Kahvesi", "level": 2}, "seller": {"name": "Ayşe"}, "is_mine": false})
	assert_eq(l["line"], "Sur Kahvesi Sv 2 · Sultanahmet · +150/sa · Ayşe")
	assert_eq(l["price"], "31.000")
	assert_eq(SocialView.chat_author({"user": {"name": "Kaan", "level": 3}}), "Kaan · Sv 3")
	assert_eq(SocialView.board_value({"worth": 1240000, "level": 12}, "worth"), "1.240.000")
	assert_eq(SocialView.board_value({"worth": 1240000, "level": 12}, "level"), "Sv 12")


func test_offer_keeps_key_after_a_network_failure() -> void:
	var t := _transport()
	var s := _social(t)
	t.answer("/offers", HttpResult.new(0, ""))
	t.answer("/offers", HttpResult.new(200, '{"offer_id": "%s", "amount": 15000, "wallet": {"balance": 100}}' % OID))
	t.answer("/offers", HttpResult.new(422, '{"error": {"code": "bad_amount", "min": 1, "max": 2, "message": "x"}}'))
	var r1: Dictionary = await s.make_offer(PID, 15000)
	assert_eq(r1["result"], "offline")
	var r2: Dictionary = await s.make_offer(PID, 15000)
	assert_eq(r2["result"], "ok")
	assert_eq(r2["balance"], 100)
	var calls: Array = t.calls("/offers")
	assert_eq(calls.size(), 2)
	assert_eq(JSON.parse_string(str(calls[0]["body"]))["idempotency_key"], JSON.parse_string(str(calls[1]["body"]))["idempotency_key"])
	var r3: Dictionary = await s.make_offer(PID, 99)
	assert_eq(r3["result"], "bad_amount")
	assert_eq(r3["max"], 2)


func test_pages_render_server_answers() -> void:
	var t := _transport()
	var s := _social(t)
	var board := LeaderboardPage.new()
	board.social = s
	add_child_autofree(board)
	board.open()
	board.show_board({"result": "ok", "kind": "worth", "me": {"rank": 7},
		"top": [{"rank": 1, "name": "Ayşe", "level": 4, "worth": 300000, "buildings": 3, "is_me": false}, {"rank": 2, "name": "Kaan", "level": 2, "worth": 120000, "buildings": 1, "is_me": true}]})
	assert_not_null(board.find_child("Rank_2", true, false))
	assert_eq((board.find_child("Mine", true, false) as Label).text, "Senin sıran: 7.")
	var chat := ChatPage.new()
	chat.social = s
	add_child_autofree(chat)
	chat.open()
	chat.add_messages({"result": "ok", "messages": [{"id": 5, "body": "Merhaba", "is_me": false, "user": {"name": "Ayşe", "level": 2}},
		{"id": 6, "body": "Selam", "is_me": true, "user": {"name": "Kaan", "level": 1}}]})
	assert_eq(chat.last_id, 6)
	assert_not_null(chat.find_child("Msg_5", true, false).find_child("Report", true, false), "others' messages can be reported")
	assert_null(chat.find_child("Msg_6", true, false).find_child("Report", true, false), "own messages cannot")
	chat.add_messages({"result": "ok", "messages": [{"id": 6, "body": "Selam", "user": {}}]})
	assert_eq(chat.find_children("Msg_6", "", true, false).size(), 1, "no duplicates")
	var market := MarketPage.new()
	market.social = s
	add_child_autofree(market)
	market.open()
	market.show_market({"result": "ok", "listings": [{"listing_id": LID, "price": 31000, "income_per_hour": 150, "title": "Sur Kahvesi", "seller": {"name": "Ayşe"}, "is_mine": false}], "city": []})
	var buy: Button = market.find_child("Buy", true, false)
	assert_eq(buy.text, "31.000")
	t.answer("/buy", HttpResult.new(200, '{"listing_id": "%s", "price": 31000, "wallet": {"balance": 5}}' % LID))
	t.answer("/v1/market", HttpResult.new(200, '{"listings": [], "city": []}'))
	await market._on_buy(LID, 31000)
	assert_eq(t.calls("/buy").size(), 0, "first tap only asks")
	await wait_process_frames(1)
	assert_eq((market.find_child("Buy", true, false) as Button).text, "Onayla")
	await market._on_buy(LID, 31000)
	assert_eq(t.calls("/buy").size(), 1)
	var offers := OffersPage.new()
	offers.social = s
	offers.clock = func() -> int: return SocialView.unix_of("2026-12-14T12:00:00Z")
	add_child_autofree(offers)
	offers.open()
	offers.show_offers({"result": "ok", "incoming": [{"offer_id": OID, "amount": 15000, "status": "open", "expires_at": "2026-12-16T12:00:00Z", "title": "Sur Kahvesi", "buyer": {"name": "Ayşe"}}], "outgoing": []})
	assert_not_null(offers.find_child("Accept", true, false))
	assert_not_null(offers.find_child("Reject", true, false))


func test_sheet_for_another_players_building() -> void:
	var t := _transport()
	var s := _social(t)
	var panel := PropertyPanel.new()
	panel.social = s
	add_child_autofree(panel)
	var p := PropertyInfo.new()
	p.building_id = "w1"
	p.apply_server({"property_id": PID, "listing": "owned", "price": null, "income_per_hour": 300, "owner": {"is_me": false}})
	assert_true(PropertyPanel.others_building(p))
	panel.public_card = {"result": "ok", "owner": {"name": "Ayşe", "level": 3}, "business": {"name": "Sur Kahvesi", "level": 2}, "likes": 4,
		"liked_today": false, "listing": null, "my_offer": null, "offer_bounds": {"min": 10800, "max": 216000}}
	panel.info = p
	panel.show_info(p)
	assert_eq(PropertyPanel.public_line(panel.public_card), "Sahibi: Ayşe · Sv 3 · Sur Kahvesi (Sv 2) · 4 beğeni")
	var buy: Button = panel.find_child("Buy", true, false)
	assert_eq(buy.text, "Beğen")
	assert_false(buy.disabled)
	t.answer("/like", HttpResult.new(200, '{"likes": 5, "tip": 3}'))
	await panel._on_buy()
	assert_eq(buy.text, "Beğenildi")
	assert_true(buy.disabled)
	panel._on_offer()
	assert_true((panel.find_child("OfferBox", true, false) as Control).visible)
	assert_eq((panel.find_child("OfferAmount", true, false) as LineEdit).text, "10800")
	t.answer("/offers", HttpResult.new(200, '{"offer_id": "%s", "amount": 12000, "wallet": {"balance": 1}}' % OID))
	(panel.find_child("OfferAmount", true, false) as LineEdit).text = "12000"
	await panel._on_send_offer()
	assert_eq(t.calls("/offers").size(), 1)
	assert_eq((panel.find_child("Offer", true, false) as Button).text, "Teklifin var")
	panel.public_card["listing"] = {"listing_id": LID, "price": 31000}
	panel.show_info(p)
	assert_eq(buy.text, "31.000", "a listed building can be bought from the sheet")


func test_panel_report_and_virtual_notice() -> void:
	# §22.3/§22.4: sellable buildings show the virtual-ownership notice and a "Bildir" button.
	var t := _transport()
	var s := _social(t)
	var panel := PropertyPanel.new()
	panel.social = s
	add_child_autofree(panel)
	var lm := PropertyInfo.new()
	lm.landmark = true
	lm.source_label = "OSM"
	assert_eq(PropertyPanel.source_text(lm), "Kaynak: OSM", "landmarks: no notice")
	assert_eq(str(PropertyPanel.report_target(lm, {})["kind"]), "")
	var p := PropertyInfo.new()
	p.building_id = "w1"
	p.source_label = "OSM"
	p.apply_server({"property_id": PID, "listing": "for_sale", "price": 1000, "income_per_hour": 5})
	assert_string_contains(PropertyPanel.source_text(p), AppConfig.VIRTUAL_NOTICE_SHORT)
	assert_eq(PropertyPanel.report_target(p, {}), {"kind": "property", "target": PID, "reason": "gercek_bina"})
	var theirs := PropertyInfo.new()
	theirs.apply_server({"property_id": PID, "listing": "owned", "price": null, "income_per_hour": 300, "owner": {"is_me": false}})
	assert_eq(str(PropertyPanel.report_target(theirs, {"business": {"name": "Starbucks"}})["kind"]), "business")
	panel.show_info(p)
	var rep: Button = panel.find_child("Report", true, false)
	assert_true(rep.visible)
	t.answer("/v1/reports", HttpResult.new(200, '{"ok": true}'))
	await panel._on_report()
	assert_eq(rep.text, "Bildirildi")
	assert_true(rep.disabled)
