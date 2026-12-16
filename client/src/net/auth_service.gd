class_name AuthService
extends Node
## Player sign-in through the Supabase Auth REST API, no SDK (TECHNICAL_ARCHITECTURE.md §14.8).
## First launch: an anonymous account. The session is saved in user:// and refreshed
## before it expires. "E-posta ile kaydet" links an email (8-digit code) so the
## account survives a reinstall. Never touches game state: it only proves who the player is.

## A new or refreshed session is ready.
signal session_changed(session: AuthSession)
## Signing in failed; [param code] is "offline", "not_configured", "signed_out" or a server code.
signal auth_failed(code: String)
signal _settled

const STORE_PATH: String = "user://auth.cfg"

var config: BackendConfig
var transport: HttpTransport
## Where the session is saved (tests use a temporary file).
var store_path: String = STORE_PATH
## Unix time source; tests replace it.
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system())

var _session: AuthSession = null
var _loaded: bool = false
var _busy: bool = false
var _last_error: String = ""


## The current session (possibly stale) without network work; null when signed out.
func current() -> AuthSession:
	return _session


## Last failure code, or "".
func last_error() -> String:
	return _last_error


## Returns a session with a fresh access token, signing in or refreshing as needed;
## null when offline or not configured. Concurrent callers share one request.
func get_session(force_refresh: bool = false) -> AuthSession:
	if config == null or not config.is_configured() or transport == null:
		_fail("not_configured")
		return null
	while _busy:
		await _settled
	if not _loaded:
		_load()
	var now: int = clock.call()
	if _session != null and not force_refresh and not _session.needs_refresh(now):
		return _session
	_busy = true
	if _session == null:
		await _sign_in_anonymously()
	else:
		await _refresh()
	_busy = false
	_settled.emit()
	return _session


## Sends an 8-digit code to [param email] to link it to this account. Returns "" or an error code.
func start_email_link(email: String) -> String:
	var s: AuthSession = await get_session()
	if s == null:
		return _last_error
	var res: HttpResult = await transport.send(HTTPClient.METHOD_PUT, config.auth_base() + "/user",
		_headers(s.access_token), JSON.stringify({"email": email.strip_edges()}))
	return "" if res.ok() else _code_of(res)


## Confirms the code from the email; on success the account is permanent. Returns "" or an error code.
func verify_email_code(email: String, code: String) -> String:
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.auth_base() + "/verify",
		_headers(""), JSON.stringify({"type": "email_change", "email": email.strip_edges(), "token": code.strip_edges()}))
	if not res.ok():
		return _code_of(res)
	var s: AuthSession = AuthSession.from_auth_response(res.json(), clock.call())
	if s == null:
		# Some Auth versions confirm without returning a new session: refresh to pick up the email.
		await get_session(true)
		return ""
	_set_session(s)
	return ""


## Sends a sign-in code to [param email] when that email already belongs to an
## account (the player linked it on another device). The Supabase "Magic Link"
## email template must contain {{ .Token }} for the code. Returns "" or an error code.
func start_email_login(email: String) -> String:
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.auth_base() + "/otp",
		_headers(""), JSON.stringify({"email": email.strip_edges(), "create_user": false}))
	return "" if res.ok() else _code_of(res)


## Signs in to the existing account of [param email] with the code from
## [method start_email_login]; replaces the current (guest) session. Returns "" or an error code.
func verify_email_login(email: String, code: String) -> String:
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.auth_base() + "/verify",
		_headers(""), JSON.stringify({"type": "email", "email": email.strip_edges(), "token": code.strip_edges()}))
	if not res.ok():
		return _code_of(res)
	var s: AuthSession = AuthSession.from_auth_response(res.json(), clock.call())
	if s == null:
		return "bad_response"
	_set_session(s)
	return ""


## Forgets the saved session (used by tests and a future "sign out").
func clear() -> void:
	_session = null
	_loaded = true
	if FileAccess.file_exists(store_path):
		DirAccess.remove_absolute(store_path)


func _sign_in_anonymously() -> void:
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.auth_base() + "/signup", _headers(""), "{}")
	if not res.ok():
		_fail(_code_of(res))
		return
	var s: AuthSession = AuthSession.from_auth_response(res.json(), clock.call())
	if s == null:
		_fail("bad_response")
		return
	_set_session(s)


func _refresh() -> void:
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.auth_base() + "/token?grant_type=refresh_token",
		_headers(""), JSON.stringify({"refresh_token": _session.refresh_token}))
	if res.status == 0:
		_fail("offline")  # keep the session: it may still work once online
		return
	if not res.ok():
		var was_anonymous: bool = _session.is_anonymous
		clear()
		if was_anonymous and res.status >= 400 and res.status < 500:
			# The anonymous account's refresh token is gone (revoked or expired): start a new one.
			await _sign_in_anonymously()
		else:
			_fail("signed_out")
		return
	var s: AuthSession = AuthSession.from_auth_response(res.json(), clock.call())
	if s == null:
		_fail("bad_response")
		return
	_set_session(s)


func _set_session(s: AuthSession) -> void:
	_session = s
	_last_error = ""
	_save()
	session_changed.emit(s)


func _fail(code: String) -> void:
	_last_error = code
	auth_failed.emit(code)


func _headers(bearer: String) -> PackedStringArray:
	var h: PackedStringArray = ["apikey: " + config.publishable_key, "Content-Type: application/json"]
	if not bearer.is_empty():
		h.append("Authorization: Bearer " + bearer)
	return h


func _code_of(res: HttpResult) -> String:
	if res.status == 0:
		return "offline"
	var c: String = res.error_code()
	return c if not c.is_empty() else "http_%d" % res.status


func _load() -> void:
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(store_path) != OK:
		return
	var d: Dictionary = {}
	for k: String in cfg.get_section_keys("session") if cfg.has_section("session") else PackedStringArray():
		d[k] = cfg.get_value("session", k)
	_session = AuthSession.from_dict(d)


func _save() -> void:
	var cfg := ConfigFile.new()
	var d: Dictionary = _session.to_dict()
	for k: String in d:
		cfg.set_value("session", k, d[k])
	cfg.save(store_path)
