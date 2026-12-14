class_name WalletService
extends Node
## Keeps the player's Akçe wallet in sync with the server (architecture §15.7):
## refreshes on start, every minute, when the app comes back to the foreground and
## after every write; "Topla" collects through POST /v1/me/collect. The server is the
## only authority: the client never changes a balance itself.

## Emitted whenever a new wallet arrives (null when offline / unknown).
signal changed(state: WalletState)
## Emitted after a successful "Topla" with the amount paid.
signal collected(amount: int)

const REFRESH_S: float = 60.0

var api: ApiClient
## Local monotonic seconds; tests replace it.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Last wallet from the server, or null.
var state: WalletState
## True while a "Topla" request is in flight.
var collecting: bool = false

var _timer: float = 1.0
var _collect_key: String = ""
var _refreshing: bool = false


func _process(delta: float) -> void:
	if api == null:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = REFRESH_S
		refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_timer = 0.0


## Asks the server for the wallet. Offline keeps the last state but marks nothing as current.
func refresh() -> void:
	if api == null or _refreshing:
		return
	_refreshing = true
	var res: HttpResult = await api.get_json("/v1/me/wallet")
	_refreshing = false
	if res.ok():
		var w := WalletState.from_json(res.json(), clock.call())
		if w != null:
			state = w
			changed.emit(state)
	elif res.status == 0 or res.status == 503:
		state = null
		changed.emit(null)


## Sets the balance from a write's answer (purchase) and refreshes the rest.
func apply_balance(balance: int) -> void:
	if state != null:
		state.balance = balance
		changed.emit(state)
	refresh()


## Pending income to show now (0 when unknown).
func pending_now() -> int:
	return state.pending_at(clock.call()) if state != null else 0


## Collects all income. Returns the amount paid (0 on nothing/failure). A request that
## never reached the server keeps its idempotency key, so a retry cannot pay twice.
func collect() -> int:
	if api == null or collecting:
		return 0
	collecting = true
	if _collect_key.is_empty():
		_collect_key = ApiClient.new_idempotency_key()
	var res: HttpResult = await api.post_json("/v1/me/collect", {"idempotency_key": _collect_key})
	collecting = false
	if res.status == 0:
		return 0
	_collect_key = ""
	var amount: int = 0
	var d: Variant = res.json()
	if res.ok() and d is Dictionary:
		amount = int((d as Dictionary).get("collected", 0))
		var w: Variant = (d as Dictionary).get("wallet")
		if w is Dictionary and state != null:
			state.balance = int((w as Dictionary).get("balance", state.balance))
		if amount > 0:
			Sfx.play(&"coin")
			collected.emit(amount)
	await refresh()
	return amount
