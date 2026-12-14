class_name EventRun
extends RefCounted
## The mini-game of a business event (architecture §17.3, §17.7): a few order cards the player
## taps to prepare, inside a time window. Pure timing and order logic; the server checks the
## timing again and decides the reward. Times are local monotonic seconds.

## Seconds one order takes to prepare after its tap.
const PREPARE_S: float = 4.2

var tasks: int = 3
var window_s: float = 120.0
## Minimum seconds the server wants before "Bitir".
var min_s: float = 12.0
var started_at: float = 0.0
## Local time each order was tapped (-1 = not yet).
var tapped_at: PackedFloat32Array = []


## A run of [param p_tasks] orders started at [param now].
static func start(p_tasks: int, p_window_s: float, p_min_s: float, now: float) -> EventRun:
	var r := EventRun.new()
	r.tasks = maxi(1, p_tasks)
	r.window_s = p_window_s
	r.min_s = p_min_s
	r.started_at = now
	r.tapped_at.resize(r.tasks)
	r.tapped_at.fill(-1.0)
	return r


## Taps order [param i]; false when out of time, already tapped or another order is still preparing.
func tap(i: int, now: float) -> bool:
	if i < 0 or i >= tasks or tapped_at[i] >= 0.0 or time_left(now) <= 0.0 or busy(now):
		return false
	tapped_at[i] = now
	return true


## True while an order is being prepared (one at a time, like a real counter).
func busy(now: float) -> bool:
	for t: float in tapped_at:
		if t >= 0.0 and now - t < PREPARE_S:
			return true
	return false


## Preparation progress of order [param i], 0..1.
func progress(i: int, now: float) -> float:
	if i < 0 or i >= tasks or tapped_at[i] < 0.0:
		return 0.0
	return clampf((now - tapped_at[i]) / PREPARE_S, 0.0, 1.0)


## Orders fully prepared.
func done_count(now: float) -> int:
	var n: int = 0
	for i: int in tasks:
		if progress(i, now) >= 1.0:
			n += 1
	return n


## Seconds left in the window (never negative).
func time_left(now: float) -> float:
	return maxf(0.0, window_s - (now - started_at))


## True when every order is ready and the server's minimum time has passed.
func can_finish(now: float) -> bool:
	return done_count(now) == tasks and now - started_at >= min_s and time_left(now) > 0.0


## True when the window closed before every order was ready.
func failed(now: float) -> bool:
	return time_left(now) <= 0.0 and done_count(now) < tasks
