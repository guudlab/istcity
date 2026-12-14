class_name IncomeBubbles
extends CanvasLayer
## "+1.240" bubbles over the player's own buildings on the map (architecture §17.4, ROADMAP
## 5.8). A building gets a bubble when its pending income is at least [constant MIN_FILL] of
## its cap; tapping the bubble collects that building only (POST …/collect through
## [BusinessService]). The list comes from GET /v1/me/properties, so the client never computes
## what it owns: the amounts tick locally for display between reloads, capped like the
## server. Anchors are read from resident chunks only (never loads the city). A fixed pool of
## [constant MAX_BUBBLES] buttons, no per-frame allocations; hidden at far zoom.

## Share of the cap from which a bubble shows.
const MIN_FILL: float = 0.10
## Most bubbles on screen at once.
const MAX_BUBBLES: int = 6
## Bubbles only when the view is narrower than this, metres.
const MAX_VIEW_M: float = 900.0
## Seconds between list reloads while the map is shown.
const RELOAD_S: float = 90.0
## Seconds between picking which buildings get a bubble.
const PICK_INTERVAL_S: float = 0.5
const TEAL := Color("1aa39a")

var map_manager: MapManager
var api: ApiClient
var service: BusinessService
var wallet: WalletService
## Clock for local ticking; tests replace it.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

## Rows of /v1/me/properties with "received_at" (local seconds) added.
var rows: Array[Dictionary] = []
## property_id -> anchor (top centre of the building) for rows whose chunk is resident.
var anchors: Dictionary = {}

var _buttons: Array[Button] = []
var _shown_pid: PackedStringArray = PackedStringArray()
var _shown_pos: PackedVector3Array = PackedVector3Array()
var _shown_count: int = 0
var _reload_t: float = 2.0
var _pick_t: float = 0.0
var _busy: bool = false


func _ready() -> void:
	layer = 0
	_shown_pid.resize(MAX_BUBBLES)
	_shown_pos.resize(MAX_BUBBLES)
	for k in MAX_BUBBLES:
		var b := _make_button()
		b.pressed.connect(_on_pressed.bind(k))
		add_child(b)
		_buttons.append(b)
	EventBus.chunk_loaded.connect(func(_c: Vector2i) -> void: _resolve_anchors())
	EventBus.chunk_unloaded.connect(func(_c: Vector2i) -> void: _resolve_anchors())
	if wallet != null:
		wallet.collected.connect(func(_a: int) -> void: reload())


## Pure: pending amount of [param row] at local time [param now], growing from the server's
## value at the row's income and capped at income × cap_hours (the server pays its own number).
static func pending_of(row: Dictionary, now: float) -> int:
	var iph: int = int(row.get("income_per_hour", 0))
	var cap: int = iph * int(row.get("cap_hours", 8))
	var p: int = int(row.get("pending", 0))
	var grown: int = int(floor(float(iph) * maxf(0.0, now - float(row.get("received_at", now))) / 3600.0))
	return mini(p + grown, maxi(p, cap))


## Pure: true when [param row] should show a bubble at [param now].
static func wants_bubble(row: Dictionary, now: float) -> bool:
	var cap: int = int(row.get("income_per_hour", 0)) * int(row.get("cap_hours", 8))
	return cap > 0 and float(pending_of(row, now)) >= MIN_FILL * float(cap)


## Pure: bubble text, "+1.240".
static func bubble_text(amount: int) -> String:
	return "+%s" % PropertyInfo.group_thousands(amount)


## Pure: rows parsed from a /v1/me/properties answer, stamped with the local time.
static func parse_rows(d: Variant, now: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var list: Variant = (d as Dictionary).get("properties", []) if d is Dictionary else d
	if not (list is Array):
		return out
	for r: Variant in list:
		if r is Dictionary and (r as Dictionary).get("chunk") is Array and (r as Dictionary).get("building_id") != null:
			var row: Dictionary = (r as Dictionary).duplicate()
			row["received_at"] = now
			out.append(row)
	return out


## Reloads the owned list (after collects, purchases and every [constant RELOAD_S]).
func reload() -> void:
	if api == null or _busy:
		return
	_busy = true
	var res: HttpResult = await api.get_json("/v1/me/properties")
	_busy = false
	_reload_t = RELOAD_S
	if not res.ok():
		return
	rows = parse_rows(res.json(), clock.call())
	_resolve_anchors()


func _resolve_anchors() -> void:
	anchors.clear()
	if map_manager == null:
		return
	for r in rows:
		var c: Array = r["chunk"]
		var recs: Variant = map_manager.chunk_records(Vector2i(int(c[0]), int(c[1])))
		if recs == null:
			continue
		var bid: String = str(r["building_id"])
		for rec: BuildingRecord in recs:
			if rec.id == bid and rec.outer.size() >= 3:
				var ctr := Vector2.ZERO
				for p in rec.outer:
					ctr += p
				ctr /= float(rec.outer.size())
				anchors[str(r["property_id"])] = Vector3(ctr.x, BuildingMeshBuilder.top_height(rec) + 4.0, ctr.y)
				break


func _process(delta: float) -> void:
	_reload_t -= delta
	if _reload_t <= 0.0:
		_reload_t = RELOAD_S
		reload()
	var cam: Camera3D = get_viewport().get_camera_3d()
	var show: bool = visible and cam != null and map_manager != null and not anchors.is_empty() \
		and map_manager.view_width_m() < MAX_VIEW_M
	if not show:
		for b in _buttons:
			b.visible = false
		return
	_pick_t -= delta
	if _pick_t <= 0.0:
		_pick_t = PICK_INTERVAL_S
		_pick(cam)
	var vp: Vector2 = get_viewport().get_visible_rect().size
	for k in MAX_BUBBLES:
		var b: Button = _buttons[k]
		if k >= _shown_count or cam.is_position_behind(_shown_pos[k]):
			b.visible = false
			continue
		var p: Vector2 = cam.unproject_position(_shown_pos[k])
		b.position = p - Vector2(b.size.x * 0.5, b.size.y)
		b.visible = p.x > 0.0 and p.y > 0.0 and p.x < vp.x and p.y < vp.y


## Picks the bubbles to show (fixed buffers; the text only changes when the amount does).
func _pick(cam: Camera3D) -> void:
	var now: float = clock.call()
	_shown_count = 0
	for r in rows:
		if _shown_count >= MAX_BUBBLES:
			break
		var pid: String = str(r["property_id"])
		if not anchors.has(pid) or not wants_bubble(r, now):
			continue
		var pos: Vector3 = anchors[pid]
		if cam.is_position_behind(pos):
			continue
		_shown_pid[_shown_count] = pid
		_shown_pos[_shown_count] = pos
		var t: String = bubble_text(pending_of(r, now))
		var b: Button = _buttons[_shown_count]
		if b.text != t:
			b.text = t
		_shown_count += 1


func _on_pressed(k: int) -> void:
	if k >= _shown_count or service == null:
		return
	var pid: String = _shown_pid[k]
	_buttons[k].disabled = true
	UiFx.tick()
	var r: Dictionary = await service.collect_one(pid)
	_buttons[k].disabled = false
	if str(r["result"]) == "ok":
		for row in rows:
			if str(row["property_id"]) == pid:
				row["pending"] = 0
				row["received_at"] = clock.call()
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		_pick_t = 0.0


func _make_button() -> Button:
	var b := Button.new()
	b.name = "Bubble"
	b.visible = false
	b.focus_mode = Control.FOCUS_NONE
	b.add_to_group(MapInputBlockers.GROUP)
	b.add_theme_font_size_override("font_size", 24)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	for s: String in ["normal", "hover", "pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = TEAL.darkened(0.15) if s == "pressed" else TEAL
		sb.set_corner_radius_all(22)
		sb.content_margin_left = 16
		sb.content_margin_right = 16
		sb.content_margin_top = 6
		sb.content_margin_bottom = 6
		sb.border_color = Color.WHITE
		sb.set_border_width_all(3)
		sb.shadow_color = Color(0, 0, 0, 0.25)
		sb.shadow_size = 5
		b.add_theme_stylebox_override(s, sb)
	return b
