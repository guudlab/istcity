extends GutTest
## Phase 8 client (architecture §21.9): PartnershipService answers and keys, PartnershipView
## texts and maths, the "Ortaklar" card, the partner screen, Mülklerim's "Ortaklıklarım" and
## Pazar's "Ortaklık" tab rendering server answers. HTTP goes through MockHttpTransport.

const STORE := "user://test_partnership_auth.cfg"
const PID := "11111111-2222-4333-8444-555555555555"
const LID := "33333333-2222-4333-8444-555555555555"
const ME := "aaaaaaaa-2222-4333-8444-555555555555"
const ALI := "bbbbbbbb-2222-4333-8444-555555555555"
const AYSE := "cccccccc-2222-4333-8444-555555555555"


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


func _service(t: MockHttpTransport) -> PartnershipService:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": false}})))
	return PartnershipService.new(ApiClient.new(cfg, a, t))


## A cap table: I manage 7, Ali 2, Ayşe 1; one public listing of mine.
func _table(me_manager: bool = true) -> Dictionary:
	return {"result": "ok", "property_id": PID, "units": 10, "unit_value": 2000, "unit_price": {"min": 1000, "max": 6000},
		"manager": {"user_id": ME if me_manager else ALI, "name": "Kaan" if me_manager else "Ali", "level": 3, "units": 7, "income_per_hour": 120, "is_me": me_manager},
		"partners": [{"user_id": ALI if me_manager else ME, "name": "Ali" if me_manager else "Kaan", "level": 2, "units": 2, "income_per_hour": 36, "is_me": not me_manager},
			{"user_id": AYSE, "name": "Ayşe", "level": 1, "units": 1, "income_per_hour": 18, "is_me": false}],
		"listings": [{"listing_id": LID, "units": 1, "unit_price": 2500, "price": 2500, "is_mine": me_manager, "seller": {"user_id": ME, "name": "Kaan"}, "invitee": null}]}


func test_view_maths_and_texts() -> void:
	var d := _table()
	assert_eq(PartnershipView.percent(2), "%20")
	var cells: Array[Color] = PartnershipView.bar_cells(d)
	assert_eq(cells.size(), 10)
	assert_eq(cells[0], PartnershipView.MANAGER_COLOR)
	assert_eq(cells[6], PartnershipView.MANAGER_COLOR)
	assert_eq(cells[7], PartnershipView.PARTNER_COLORS[0])
	assert_eq(cells[9], PartnershipView.PARTNER_COLORS[1])
	assert_true(PartnershipView.has_partners(d))
	assert_eq(PartnershipView.listed_units(d), 1)
	assert_eq(PartnershipView.sellable(d), 1, "manager keeps 5, one already listed")
	var p := _table(false)
	assert_eq(PartnershipView.sellable(p), 2, "a partner can sell all their shares")
	assert_eq(PartnershipView.default_price(d), 2000)
	assert_eq(PartnershipView.price_hint(d), "Hisse başı 1.000–6.000 Akçe · defter değeri 2.000")
	assert_eq(PartnershipView.parse_price("2.500"), 2500)
	assert_eq(PartnershipView.parse_price("abc"), 0)
	var ali: Dictionary = PartnershipView.holders(d)[1]
	assert_eq(PartnershipView.holder_line(ali), "Ortak · Sv 2 · %20 · +36/sa")
	assert_eq(PartnershipView.holder_title(PartnershipView.holders(d)[0]), "Kaan (sen)")
	assert_eq(PartnershipView.buyout_price(d, ali), 4000)
	assert_eq(PartnershipView.sheet_line(d), "Ortaklar: Ali %20, Ayşe %10")
	assert_eq(PartnershipView.listing_line(d["listings"][0]), "Pazarda · 1 hisse · 2.500 Akçe")
	var inv := {"units": 2, "price": 4000, "is_mine": false, "seller": {"name": "Ali"}, "invitee": {"name": "Kaan"}}
	assert_eq(PartnershipView.listing_line(inv), "Ali seni davet etti · 2 hisse · 4.000 Akçe")
	var m: Dictionary = PartnershipView.market_row({"title": "Sur Kahvesi", "mahalle": "Sultanahmet", "units": 2, "price": 4000,
		"income_per_hour": 21.6, "payback_days": 7.7, "seller": {"name": "Ali"}, "is_mine": false})
	assert_eq(m["title"], "Sur Kahvesi · Sultanahmet")
	assert_eq(m["line"], "2 hisse (%20) · +21,6/sa · geri dönüş 7,7 gün · Ali")
	assert_eq(m["price"], "4.000")
	assert_eq(PartnershipView.partnership_line({"manager": {"name": "Ali"}, "income_per_hour": 23, "pending": 120}), "Yönetici Ali · +23/sa · kasa 120")
	assert_eq(PartnershipView.invitation_line({"from": {"name": "Ali"}, "units": 2, "price": 4000}), "Ali davet etti · 2 hisse (%20) · 4.000 Akçe")
	assert_eq(PartnershipView.share_headline(2, 23), "Payın %20 · +23/sa")


func test_messages_and_engagement_texts() -> void:
	assert_eq(PartnershipService.message_for({"result": "manager_must_keep", "sellable": 2}), "Yönetici en az 5 hisse tutar. Satabileceğin: 2.")
	assert_eq(PartnershipService.message_for({"result": "bad_amount", "min": 1000, "max": 6000}), "Hisse başı fiyat 1.000 ile 6.000 Akçe arasında olmalı.")
	assert_string_contains(PartnershipService.message_for({"result": "has_partners"}), "bütün olarak satılamaz")
	assert_eq(PartnershipService.message_for({"result": "needs_link"}), SocialService.MESSAGES["needs_link"], "falls back to Phase 6 texts")
	var res := HttpResult.new(409, '{"error": {"code": "not_enough_units", "sellable": 3, "message": "x"}}')
	var r: Dictionary = PartnershipService.parse_answer(res)
	assert_eq(r["result"], "not_enough_units")
	assert_eq(r["sellable"], 3)
	assert_eq(EngagementView.notification_title({"kind": "share_invite", "from_name": "Ali"}), "Ali seni ortaklığa davet etti")
	assert_eq(EngagementView.notification_detail({"kind": "share_sold", "amount": 4000}), "4.000 Akçe'lik satış, %5 kesinti sonrası cüzdanında")
	assert_eq(EngagementView.notification_target("share_invite"), "properties")
	assert_eq(EngagementView.notification_icon("share_invite"), "mail_01")
	assert_eq(EngagementView.achievement_icon("partner"), "user_group")


func test_buy_keeps_key_after_a_network_failure() -> void:
	var t := _transport()
	var s := _service(t)
	t.answer("/share-listings/", HttpResult.new(0, ""))
	t.answer("/share-listings/", HttpResult.new(200, '{"listing_id": "%s", "units": 1, "price": 2500, "wallet": {"balance": 10}}' % LID))
	var r1: Dictionary = await s.buy(LID, 2500)
	assert_eq(r1["result"], "offline")
	var r2: Dictionary = await s.buy(LID, 2500)
	assert_eq(r2["result"], "ok")
	assert_eq(r2["balance"], 10)
	var calls: Array[Dictionary] = t.calls("/share-listings/")
	assert_eq(calls.size(), 2)
	var k1: String = str(JSON.parse_string(calls[0]["body"])["idempotency_key"])
	assert_eq(str(JSON.parse_string(calls[1]["body"])["idempotency_key"]), k1, "retry reuses the key")
	assert_eq(JSON.parse_string(calls[1]["body"])["expected_price"], 2500.0)
	t.answer("/shares", HttpResult.new(200, '{"listing_id": "%s", "units": 2, "unit_price": 2000, "price": 4000}' % LID))
	await s.sell(PID, 2, 2000, " Ali ")
	var sell: Dictionary = JSON.parse_string(t.calls("/shares")[0]["body"])
	assert_eq(sell, {"units": 2.0, "unit_price": 2000.0, "invitee_name": "Ali"})


func test_card_manager_buyout_and_sell_form() -> void:
	var t := _transport()
	var s := _service(t)
	var card := PartnersCard.new()
	card.service = s
	card.property_id = PID
	add_child_autofree(card)
	card.show_data(_table())
	assert_eq((card.find_child("ShareBar", true, false) as ShareBar).cell_colors().size(), 10)
	assert_not_null(card.find_child("Holder_" + ALI.substr(0, 8), true, false))
	assert_not_null(card.find_child("Cancel", true, false), "own listing can be cancelled")
	var buy_back: Button = card.find_child("Holder_" + ALI.substr(0, 8), true, false).find_child("Buyout", true, false)
	assert_eq(buy_back.text, "Geri al")
	t.answer("/buyout", HttpResult.new(200, '{"property_id": "%s", "units": 2, "price": 4000, "wallet": {"balance": 1}}' % PID))
	t.answer("/partners", HttpResult.new(200, JSON.stringify(_table())))
	var ali: Dictionary = PartnershipView.holders(card.data)[1]
	await card._on_buyout(ali, 4000)
	assert_eq(t.calls("/buyout").size(), 0, "first tap only asks")
	await wait_process_frames(1)
	assert_eq((card.find_child("Holder_" + ALI.substr(0, 8), true, false).find_child("Buyout", true, false) as Button).text, "Onayla: 4.000")
	await card._on_buyout(ali, 4000)
	assert_eq(t.calls("/buyout").size(), 1)
	assert_eq(JSON.parse_string(t.calls("/buyout")[0]["body"])["partner_id"], ALI)
	# Sell form: opens, steps within the sellable units.
	await wait_process_frames(1)
	(card.find_child("OpenSell", true, false) as Button).pressed.emit()
	await wait_process_frames(1)
	assert_not_null(card.find_child("UnitPrice", true, false))
	assert_eq((card.find_child("UnitPrice", true, false) as LineEdit).text, "2000")
	assert_true((card.find_child("Plus", true, false) as Button).disabled, "only one share left to sell")
	await card._on_sell(true)
	assert_eq(card.note_text(), "Davet için oyuncunun adını yaz.")


func test_card_partner_sees_no_buyout_and_invitee_can_accept() -> void:
	var card := PartnersCard.new()
	add_child_autofree(card)
	card.show_data(_table(false))
	assert_null(card.find_child("Buyout", true, false), "partners cannot buy others out")
	assert_eq((card.find_child("OpenSell", true, false) as Button).text, "Hisseni sat")
	var inv := _table(false)
	inv["partners"] = [{"user_id": AYSE, "name": "Ayşe", "level": 1, "units": 1, "income_per_hour": 18, "is_me": false}]
	inv["manager"]["units"] = 9
	inv["listings"] = [{"listing_id": LID, "units": 2, "unit_price": 2000, "price": 4000, "is_mine": false,
		"seller": {"user_id": ALI, "name": "Ali"}, "invitee": {"user_id": ME, "name": "Kaan"}}]
	card.show_data(inv)
	await wait_process_frames(1)
	assert_not_null(card.find_child("Accept", true, false))
	assert_not_null(card.find_child("Decline", true, false))
	assert_null(card.find_child("OpenSell", true, false), "an invitee has nothing to sell")


func test_pages_render_server_answers() -> void:
	var t := _transport()
	var s := _service(t)
	var market := MarketPage.new()
	market.partnership = s
	add_child_autofree(market)
	market.open()
	market.tab = 2
	market.show_shares({"result": "ok", "listings": [{"listing_id": LID, "title": "Sur Kahvesi", "units": 2, "price": 4000,
		"income_per_hour": 21.6, "payback_days": 7.7, "seller": {"name": "Ali"}, "is_mine": false}]})
	assert_eq((market.find_child("Buy", true, false) as Button).text, "4.000")
	t.answer("/buy", HttpResult.new(200, '{"listing_id": "%s", "price": 4000, "wallet": {"balance": 5}}' % LID))
	t.answer("/v1/market", HttpResult.new(200, '{"kind": "shares", "listings": []}'))
	await market._on_buy_share(LID, 4000)
	assert_eq(t.calls("/buy").size(), 0, "first tap only asks")
	await market._on_buy_share(LID, 4000)
	assert_eq(t.calls("/share-listings/%s/buy" % LID).size(), 1)

	var props := PropertiesPage.new()
	add_child_autofree(props)
	props.open()
	props.show_partnerships({"result": "ok", "partnerships": [{"property_id": PID, "units": 2, "income_per_hour": 23, "pending": 120,
		"manager": {"name": "Ali"}, "title": "Sur Kahvesi"}], "invitations": [{"listing_id": LID, "property_id": AYSE, "units": 1, "price": 2000,
		"from": {"name": "Ayşe"}, "title": "Bina"}]})
	assert_not_null(props.find_child("Partner_" + PID.substr(0, 8), true, false))
	assert_not_null(props.find_child("Invite_" + AYSE.substr(0, 8), true, false))
	assert_true((props.find_child("PartnershipsTitle", true, false) as Label).visible)
	var got: Array[String] = []
	props.partnership_requested.connect(func(pid: String) -> void: got.append(pid))
	(props.find_child("Partner_" + PID.substr(0, 8), true, false) as Button).pressed.emit()
	assert_eq(got, [PID])

	var page := PartnershipPage.new()
	add_child_autofree(page)
	page.open()
	page.show_property(PID)
	page.show_mine({"result": "ok", "partnerships": [{"property_id": PID, "units": 2, "income_per_hour": 23, "pending": 120,
		"manager": {"name": "Ali"}, "title": "Sur Kahvesi", "chunk": [1, 2], "building_id": "w1", "region": "historical_peninsula"}], "invitations": []})
	assert_eq((page.find_child("Headline", true, false) as Label).text, "Payın %20 · +23/sa")
	assert_eq((page.find_child("Pending", true, false) as Label).text, "120 Akçe")
	assert_eq((page.find_child("Title", true, false) as Label).text, "Sur Kahvesi")
	assert_false((page.find_child("Collect", true, false) as Button).disabled)


func test_business_page_hides_whole_sale_with_partners() -> void:
	var page := BusinessPage.new()
	add_child_autofree(page)
	page.open()
	var card: PartnersCard = page.partners_card()
	assert_not_null(card)
	card.show_data(_table())
	page._sync_market()
	assert_false((page.find_child("MarketBox", true, false) as Control).visible)
