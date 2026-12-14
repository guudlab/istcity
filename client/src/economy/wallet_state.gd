class_name WalletState
extends RefCounted
## The player's wallet as the server last reported it (GET /v1/me/wallet, architecture
## §15.6), plus display-only ticking of pending income between refreshes. Pure: the
## caller passes the local monotonic time; the device's wall clock is never used.

var balance: int = 0
var pending: int = 0
var income_per_hour: int = 0
var cap_hours: float = 8.0
var properties: int = 0
## Unix seconds when every store is full (0 = no properties).
var full_at: int = 0
## Server clock (unix seconds) when the answer was made.
var server_time: int = 0
## Local monotonic seconds when the answer arrived.
var received_at: float = 0.0


## Parses the wallet JSON; null when it is not a wallet.
static func from_json(d: Variant, local_now: float) -> WalletState:
	if not (d is Dictionary) or not (d as Dictionary).has("balance"):
		return null
	var w := WalletState.new()
	var j: Dictionary = d
	w.balance = int(j.get("balance", 0))
	w.pending = int(j.get("pending", 0))
	w.income_per_hour = int(j.get("income_per_hour", 0))
	w.cap_hours = float(j.get("cap_hours", 8.0))
	w.properties = int(j.get("properties", 0))
	w.full_at = unix_from_iso(j.get("full_at"))
	w.server_time = unix_from_iso(j.get("server_time"))
	w.received_at = local_now
	return w


## Unix seconds from an ISO 8601 UTC string ("2026-12-14T14:00:00.000Z"); 0 when missing.
static func unix_from_iso(v: Variant) -> int:
	if not (v is String) or (v as String).length() < 19:
		return 0
	return Time.get_unix_time_from_datetime_string((v as String).left(19))


## Server time now, estimated from the answer's time and the local time since.
func server_now(local_now: float) -> int:
	return server_time + int(maxf(0.0, local_now - received_at))


## Pending income to show at [param local_now]: what the server said plus what accrued
## since, never above the total cap. Display only; "Topla" asks the server.
func pending_at(local_now: float) -> int:
	if properties <= 0:
		return 0
	var cap_total: int = int(income_per_hour * cap_hours)
	if full_at > 0 and server_now(local_now) >= full_at:
		return maxi(pending, cap_total)
	var grown: int = int(floor(float(income_per_hour) * maxf(0.0, local_now - received_at) / 3600.0))
	return mini(pending + grown, maxi(pending, cap_total))


## True when every property's store is full ("Dolu").
func is_full(local_now: float) -> bool:
	return properties > 0 and full_at > 0 and server_now(local_now) >= full_at
