extends GutTest
## Phase 3 client: backend config, auth sessions, sign-in/refresh and the API client (§14.8).
## All HTTP goes through MockHttpTransport; nothing reaches a network.

const STORE := "user://test_auth.cfg"
var now: int = 1_800_000_000


func _config() -> BackendConfig:
	return BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co/", "publishable_key": "sb_publishable_x"}')


func _session_json(token: String, refresh: String, anon: bool = true, expires_in: int = 3600) -> HttpResult:
	return HttpResult.new(200, JSON.stringify({
		"access_token": token, "refresh_token": refresh, "expires_in": expires_in, "token_type": "bearer",
		"user": {"id": "u-1", "is_anonymous": anon, "email": "" if anon else "kaan@example.com"},
	}))


func _auth(t: MockHttpTransport) -> AuthService:
	var a := AuthService.new()
	a.config = _config()
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return now
	add_child_autofree(a)
	a.clear()
	return a


func _transport() -> MockHttpTransport:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	return t


func after_each() -> void:
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func test_backend_config_parsing() -> void:
	var c := _config()
	assert_true(c.is_configured())
	assert_eq(c.api_base(), "https://abc.supabase.co/functions/v1/api")
	assert_eq(c.auth_base(), "https://abc.supabase.co/auth/v1")
	assert_false(BackendConfig.from_json_text("nope").is_configured())
	assert_false(BackendConfig.from_json_text('{"supabase_url": "http://x", "publishable_key": "k"}').is_configured(), "https only")
	assert_false(BackendConfig.load_from("res://does_not_exist.json").is_configured())


func test_auth_session_from_response_and_expiry() -> void:
	var s := AuthSession.from_auth_response(_session_json("a", "r").json(), now)
	assert_not_null(s)
	assert_eq(s.expires_at, now + 3600)
	assert_true(s.is_anonymous)
	assert_false(s.needs_refresh(now))
	assert_true(s.needs_refresh(now + 3600 - AuthSession.REFRESH_MARGIN_S))
	assert_null(AuthSession.from_auth_response({"access_token": "a"}, now), "incomplete responses are refused")
	var back := AuthSession.from_dict(s.to_dict())
	assert_eq(back.refresh_token, "r")
	assert_null(AuthSession.from_dict({}))


func test_first_launch_signs_in_anonymously_and_saves_the_session() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	var a := _auth(t)
	var s: AuthSession = await a.get_session()
	assert_eq(s.access_token, "tok1")
	assert_eq(t.calls("/signup").size(), 1)
	assert_true((t.calls("/signup")[0]["headers"] as PackedStringArray).has("apikey: sb_publishable_x"))
	# A second call within the token's life does no network work.
	await a.get_session()
	assert_eq(t.requests.size(), 1)
	# A new service instance (app restart) restores the saved session.
	var b := AuthService.new()
	b.config = _config()
	b.transport = t
	b.store_path = STORE
	b.clock = func() -> int: return now
	add_child_autofree(b)
	var s2: AuthSession = await b.get_session()
	assert_eq(s2.refresh_token, "ref1")
	assert_eq(t.requests.size(), 1)


func test_expiring_token_is_refreshed() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	t.answer("grant_type=refresh_token", _session_json("tok2", "ref2"))
	var a := _auth(t)
	await a.get_session()
	now += 3600
	var s: AuthSession = await a.get_session()
	assert_eq(s.access_token, "tok2")
	assert_string_contains(str(t.calls("refresh_token")[0]["body"]), "ref1")


func test_offline_keeps_the_session_and_reports_offline() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	var a := _auth(t)
	await a.get_session()
	now += 7200
	var s: AuthSession = await a.get_session()  # refresh gets status 0 (no route)
	assert_eq(a.last_error(), "offline")
	assert_eq(s.refresh_token, "ref1", "the saved session survives being offline")


func test_revoked_anonymous_session_starts_a_new_anonymous_account() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	t.answer("/auth/v1/signup", _session_json("tok9", "ref9"))
	t.answer("grant_type=refresh_token", HttpResult.new(400, '{"error_code": "refresh_token_not_found"}'))
	var a := _auth(t)
	await a.get_session()
	now += 7200
	var s: AuthSession = await a.get_session()
	assert_eq(s.access_token, "tok9")


func test_email_link_and_verify() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	t.answer("/auth/v1/user", HttpResult.new(200, "{}"))
	t.answer("/auth/v1/verify", _session_json("tok3", "ref3", false))
	var a := _auth(t)
	assert_eq(await a.start_email_link(" kaan@example.com "), "")
	var put: Dictionary = t.calls("/auth/v1/user")[0]
	assert_eq(put["method"], HTTPClient.METHOD_PUT)
	assert_string_contains(str(put["body"]), "kaan@example.com")
	assert_true((put["headers"] as PackedStringArray).has("Authorization: Bearer tok1"))
	assert_eq(await a.verify_email_code("kaan@example.com", "123456"), "")
	assert_false(a.current().is_anonymous)
	assert_eq(a.current().email, "kaan@example.com")


func test_wrong_code_returns_the_server_error() -> void:
	var t := _transport()
	t.answer("/auth/v1/verify", HttpResult.new(403, '{"error_code": "otp_expired", "msg": "Token has expired or is invalid"}'))
	var a := _auth(t)
	assert_eq(await a.verify_email_code("k@example.com", "000000"), "otp_expired")


func test_unconfigured_backend_does_nothing() -> void:
	var t := _transport()
	var a := _auth(t)
	a.config = BackendConfig.new()
	assert_null(await a.get_session())
	assert_eq(a.last_error(), "not_configured")
	assert_eq(t.requests.size(), 0)


func test_api_client_sends_the_token_and_retries_once_after_401() -> void:
	var t := _transport()
	t.answer("/auth/v1/signup", _session_json("tok1", "ref1"))
	t.answer("grant_type=refresh_token", _session_json("tok2", "ref2"))
	t.answer("/v1/zones", HttpResult.new(401, '{"error": {"code": "unauthenticated"}}'))
	t.answer("/v1/zones", HttpResult.new(200, '{"zones": []}'))
	var api := ApiClient.new(_config(), _auth(t), t)
	var res: HttpResult = await api.get_json("/v1/zones", '"1-1-0_0"')
	assert_eq(res.status, 200)
	var calls := t.calls("/v1/zones")
	assert_eq(calls.size(), 2)
	assert_eq(calls[0]["url"], "https://abc.supabase.co/functions/v1/api/v1/zones")
	assert_true((calls[1]["headers"] as PackedStringArray).has("Authorization: Bearer tok2"))
	assert_true((calls[0]["headers"] as PackedStringArray).has('If-None-Match: "1-1-0_0"'))
