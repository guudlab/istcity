extends GutTest
## BackendPropertyLookup and the property panel lines with server data (§14.8).

var now: int = 1_800_000_000


func _setup() -> Array:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	var c := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = c
	a.transport = t
	a.store_path = "user://test_lookup_auth.cfg"
	a.clock = func() -> int: return now
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "t", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": true}})))
	return [t, BackendPropertyLookup.new(ApiClient.new(c, a, t))]


func _info() -> PropertyInfo:
	var p := PropertyInfo.new()
	p.building_id = "w101"
	p.region = "historical_peninsula"
	p.chunk = Vector2i(0, -1)
	p.has_chunk = true
	return p


const OVERLAY := '{"region": "historical_peninsula", "chunk": [0, -1], "snapshot": 3, "items": [{"building_id": "w101", "property_id": "11111111-2222-4333-8444-555555555555", "listing": "for_sale"}]}'
const PROPERTY := '{"property_id": "11111111-2222-4333-8444-555555555555", "building_id": "w101", "listing": "for_sale", "owner": null, "price": null, "zone": {"id": "sultanahmet", "name": "Sultanahmet", "state": "open"}, "mahalle": {"key": "ALEMDAR", "name": "Alemdar Mahallesi"}}'


func test_lookup_maps_building_to_property_and_caches_the_overlay_by_etag() -> void:
	var s: Array = _setup()
	var t: MockHttpTransport = s[0]
	var lookup: BackendPropertyLookup = s[1]
	t.answer("/chunks/0_-1", HttpResult.new(200, OVERLAY, {"etag": "\"3-1-0_-1\""}))
	t.answer("/chunks/0_-1", HttpResult.new(304, ""))
	t.answer("/v1/properties/", HttpResult.new(200, PROPERTY))
	var info := _info()
	var r: Dictionary = await lookup.lookup(info)
	assert_eq(r["state"], "ok")
	info.apply_server(r["data"])
	assert_eq(info.property_id, "11111111-2222-4333-8444-555555555555")
	assert_eq(info.sale_line(), "Satılık")
	assert_false(info.can_buy(), "no price from the server → nothing to buy")
	assert_eq(info.place_line(), "Sultanahmet bölgesi · Alemdar Mahallesi")
	assert_false(info.ownership_available, "owner and price stay unknown in Phase 3")
	var r2: Dictionary = await lookup.lookup(_info())
	assert_eq(r2["state"], "ok")
	var second: Dictionary = t.calls("/chunks/0_-1")[1]
	assert_true((second["headers"] as PackedStringArray).has("If-None-Match: \"3-1-0_-1\""))


func test_unknown_building_and_offline_server() -> void:
	var s: Array = _setup()
	var t: MockHttpTransport = s[0]
	var lookup: BackendPropertyLookup = s[1]
	t.answer("/chunks/0_-1", HttpResult.new(200, '{"items": []}'))
	assert_eq((await lookup.lookup(_info()))["state"], "unknown")
	var off := _info()
	off.chunk = Vector2i(5, 5)
	assert_eq((await lookup.lookup(off))["state"], "offline", "no answer for that chunk")
	var no_chunk := _info()
	no_chunk.has_chunk = false
	assert_eq((await lookup.lookup(no_chunk))["state"], "unknown")


func test_sale_lines_for_each_server_state() -> void:
	var p := PropertyInfo.new()
	p.eligible = true
	assert_eq(p.sale_line(), "Satışa uygun tür (karar sunucuda)", "no server: descriptive line as before")
	p.server_state = "loading"
	assert_eq(p.sale_line(), "", "loading shows a skeleton, not text")
	assert_eq(p.status_chip(), "", "no Yükleniyor chip either")
	p.server_state = "offline"
	assert_string_contains(p.sale_line(), "ulaşılamadı")
	for listing: String in PropertyInfo.LISTING_LINES:
		p.apply_server({"property_id": "x", "listing": listing})
		assert_eq(p.sale_line(), PropertyInfo.LISTING_LINES[listing])
	p.apply_server({"property_id": "x", "listing": "landmark"})
	assert_true(p.landmark)
