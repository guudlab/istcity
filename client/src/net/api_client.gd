class_name ApiClient
extends RefCounted
## Calls the read-only game API (TECHNICAL_ARCHITECTURE.md §14.7) with the player's
## token. One retry after a 401 with a forced token refresh; no other retries.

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


func _headers(s: AuthSession, etag: String) -> PackedStringArray:
	var h: PackedStringArray = ["apikey: " + config.publishable_key, "Authorization: Bearer " + s.access_token, "Accept: application/json"]
	if not etag.is_empty():
		h.append("If-None-Match: " + etag)
	return h
