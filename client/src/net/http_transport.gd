class_name HttpTransport
extends Node
## Sends HTTP requests (TECHNICAL_ARCHITECTURE.md §14.8). This implementation uses
## one [HTTPRequest] per call; tests replace it with a test double that answers
## from a script, so nothing in the tests touches the network.

## Seconds before a request is given up (status 0).
const TIMEOUT_S: float = 12.0


## Sends a request and waits for the answer. [param body] is sent as-is (JSON text or "").
func send(method: HTTPClient.Method, url: String, headers: PackedStringArray, body: String = "") -> HttpResult:
	var req := HTTPRequest.new()
	req.timeout = TIMEOUT_S
	req.use_threads = true
	add_child(req)
	var err: int = req.request(url, headers, method, body)
	if err != OK:
		req.queue_free()
		return HttpResult.new(0, "")
	var res: Array = await req.request_completed
	req.queue_free()
	var result: int = res[0]
	if result != HTTPRequest.RESULT_SUCCESS:
		return HttpResult.new(0, "")
	var hdrs: Dictionary = {}
	for line: String in (res[2] as PackedStringArray):
		var i: int = line.find(":")
		if i > 0:
			hdrs[line.left(i).strip_edges().to_lower()] = line.substr(i + 1).strip_edges()
	return HttpResult.new(int(res[1]), (res[3] as PackedByteArray).get_string_from_utf8(), hdrs)
