class_name MockHttpTransport
extends HttpTransport
## Test double for [HttpTransport]: answers from a queue of canned responses per
## URL substring and records every request. Never touches the network. Tests only.

## Requests seen: [{"method", "url", "headers", "body"}].
var requests: Array[Dictionary] = []
## URL substring -> Array of HttpResult, consumed in order (the last one repeats).
var routes: Dictionary = {}


## Queues [param result] for URLs containing [param url_part].
func answer(url_part: String, result: HttpResult) -> void:
	if not routes.has(url_part):
		routes[url_part] = []
	(routes[url_part] as Array).append(result)


func send(method: HTTPClient.Method, url: String, headers: PackedStringArray, body: String = "") -> HttpResult:
	requests.append({"method": method, "url": url, "headers": headers, "body": body})
	for part: String in routes:
		if url.contains(part):
			var q: Array = routes[part]
			return q.pop_front() if q.size() > 1 else q[0]
	return HttpResult.new(0, "")


## Requests whose URL contains [param url_part].
func calls(url_part: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in requests:
		if (r["url"] as String).contains(url_part):
			out.append(r)
	return out
