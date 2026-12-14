class_name ApiClient
extends RefCounted
## Calls the game API (TECHNICAL_ARCHITECTURE.md §14.7, §15.6) with the player's
## token. One retry after a 401 with a forced token refresh; no other retries
## (writes are safe to repeat because they carry an idempotency key).

var config: BackendConfig
var auth: AuthService
var transport: HttpTransport


func _init(p_config: BackendConfig, p_auth: AuthService, p_transport: HttpTransport) -> void:
	config = p_config
	auth = p_auth
	transport = p_transport


## GET [param path] (e.g. "/v1/zones"). With [param etag] a 304 means "unchanged".
## Status 0 = offline or not signed in.
func get_json(path: String, etag: String = "") -> HttpResult:
	var s: AuthSession = await auth.get_session()
	if s == null:
		return HttpResult.new(0, "")
	var res: HttpResult = await transport.send(HTTPClient.METHOD_GET, config.api_base() + path, _headers(s, etag))
	if res.status == 401:
		s = await auth.get_session(true)
		if s == null:
			return res
		res = await transport.send(HTTPClient.METHOD_GET, config.api_base() + path, _headers(s, etag))
	return res


## POST [param body] as JSON to [param path] (e.g. "/v1/me/collect"). Status 0 = offline or not signed in.
func post_json(path: String, body: Dictionary) -> HttpResult:
	var s: AuthSession = await auth.get_session()
	if s == null:
		return HttpResult.new(0, "")
	var text: String = JSON.stringify(body)
	var h: PackedStringArray = _headers(s, "")
	h.append("Content-Type: application/json")
	var res: HttpResult = await transport.send(HTTPClient.METHOD_POST, config.api_base() + path, h, text)
	if res.status == 401:
		s = await auth.get_session(true)
		if s == null:
			return res
		h = _headers(s, "")
		h.append("Content-Type: application/json")
		res = await transport.send(HTTPClient.METHOD_POST, config.api_base() + path, h, text)
	return res


## A fresh idempotency key for one player action (32 hex characters).
static func new_idempotency_key() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


func _headers(s: AuthSession, etag: String) -> PackedStringArray:
	var h: PackedStringArray = ["apikey: " + config.publishable_key, "Authorization: Bearer " + s.access_token, "Accept: application/json"]
	if not etag.is_empty():
		h.append("If-None-Match: " + etag)
	return h
