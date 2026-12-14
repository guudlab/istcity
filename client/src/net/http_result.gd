class_name HttpResult
extends RefCounted
## One HTTP answer. [member status] 0 means the request never reached a server
## (offline, DNS, TLS, timeout).

var status: int = 0
var body: String = ""
var headers: Dictionary = {}


func _init(p_status: int = 0, p_body: String = "", p_headers: Dictionary = {}) -> void:
	status = p_status
	body = p_body
	headers = p_headers


## 2xx.
func ok() -> bool:
	return status >= 200 and status < 300


## Parsed JSON body, or null when the body is not JSON.
func json() -> Variant:
	var j := JSON.new()
	return j.data if j.parse(body) == OK else null


## Header value by lower-case name, or "".
func header(name: String) -> String:
	return str(headers.get(name.to_lower(), ""))


## The server's error code from {"error": {"code": ...}} or Supabase Auth's {"error_code"/"msg"}, else "".
func error_code() -> String:
	var d: Variant = json()
	if d is Dictionary:
		var e: Variant = (d as Dictionary).get("error")
		if e is Dictionary:
			return str((e as Dictionary).get("code", ""))
		if (d as Dictionary).has("error_code"):
			return str((d as Dictionary)["error_code"])
	return ""
