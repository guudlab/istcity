class_name WelcomeCity
extends Control
## Living mini city for the welcome screen (Kaan, 14 Dec 2026: "canlı, eğlenceli").
## Drawn in 2D with _draw: an isometric 6×6 block of grass and streets where pastel
## buildings rise one after another with a bounce, cars drive the two streets,
## trees sway, clouds drift, a red location pin hops between roofs and a tap pops
## a building with a burst of Akçe coins. No textures, no physics; a few dozen
## polygons per frame, only while the screen is shown. Purely decorative: it never
## touches game or map state. [member UiFx.reduce_motion] shows the finished city
## without motion.

## Emitted when the player taps a building (for a haptic tick).
signal building_tapped

const N: int = 6
## Street row (cars run along x) and column (cars run along y).
const STREET_ROW: int = 2
const STREET_COL: int = 3
const GRASS := Color("8fd694")
const GRASS_DARK := Color("7cc884")
const ROAD := Color("8a93a6")
const ROAD_LINE := Color(1, 1, 1, 0.75)
const ROOF := Color("e2725b")
const WINDOW := Color(0.42, 0.6, 0.82, 0.85)
const FACADES: Array[Color] = [Color("f6d6a8"), Color("f4b9a8"), Color("cfe3f5"), Color("f9e7b0"), Color("d9f0d9"), Color("eac8f0"), Color("ffd6e0")]
const CAR_COLORS: Array[Color] = [Color("e8455b"), Color("2f86d6"), Color("ffc93c"), Color("22a35a")]
const COIN := Color("ffc93c")
const COIN_EDGE := Color("e0a21b")
const PIN := Color("e8455b")

## Seconds since the city started.
var t: float = 0.0

# Buildings: Dictionary {gx, gy, levels, facade, flat, born, pop}.
var _buildings: Array[Dictionary] = []
# Trees: Vector2i grid cells.
var _trees: Array[Vector2i] = []
var _cars: Array[Dictionary] = []
var _coins: Array[Dictionary] = []
var _tile: float = 64.0
var _origin: Vector2 = Vector2.ZERO
var _pin_from: int = 0
var _pin_to: int = 0
var _pin_t0: float = 2.4


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_make_city()
	resized.connect(_fit)
	_fit()
	if UiFx.reduce_motion:
		t = 30.0
		set_process(false)


## Isometric point for grid position ([param gx], [param gy]) at height [param z]
## (all in tiles) with tile width [param tile] (pure, for tests).
static func iso(gx: float, gy: float, z: float, tile: float, origin: Vector2) -> Vector2:
	return origin + Vector2((gx - gy) * tile * 0.5, (gx + gy) * tile * 0.25 - z * tile * 0.5)


## Overshooting ease for things that pop into place (0 → 1, peaks ~1.1).
static func back_out(x: float) -> float:
	if x <= 0.0:
		return 0.0
	if x >= 1.0:
		return 1.0
	var c: float = 1.9
	var u: float = x - 1.0
	return 1.0 + (c + 1.0) * u * u * u + c * u * u


## Index of the building at grid cell [param cell], or -1.
func building_at(cell: Vector2i) -> int:
	for i in _buildings.size():
		if int(_buildings[i]["gx"]) == cell.x and int(_buildings[i]["gy"]) == cell.y:
			return i
	return -1


## Number of buildings (for tests).
func building_count() -> int:
	return _buildings.size()


func _process(delta: float) -> void:
	t += delta
	for c: Dictionary in _cars:
		c["p"] = fmod(float(c["p"]) + delta * float(c["speed"]), float(N) + 2.0)
	var i: int = _coins.size() - 1
	while i >= 0:
		var k: Dictionary = _coins[i]
		k["v"] = (k["v"] as Vector2) + Vector2(0, 900.0) * delta
		k["pos"] = (k["pos"] as Vector2) + (k["v"] as Vector2) * delta
		k["life"] = float(k["life"]) - delta
		if float(k["life"]) <= 0.0:
			_coins.remove_at(i)
		i -= 1
	if t - _pin_t0 > 3.2 and not _buildings.is_empty():
		_pin_from = _pin_to
		_pin_to = (_pin_to + 3) % _buildings.size()
		_pin_t0 = t
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	# Hit the front-most building whose footprint or body is under the finger.
	var best: int = -1
	var best_depth: float = -1.0
	for i in _buildings.size():
		var b: Dictionary = _buildings[i]
		var gx: float = float(b["gx"])
		var gy: float = float(b["gy"])
		var top: Vector2 = iso(gx + 0.5, gy + 0.5, _height(b), _tile, _origin)
		var base: Vector2 = iso(gx + 0.5, gy + 0.5, 0.0, _tile, _origin)
		var r := Rect2(Vector2(base.x - _tile * 0.4, top.y - _tile * 0.15), Vector2(_tile * 0.8, base.y - top.y + _tile * 0.3))
		if r.has_point(mb.position) and gx + gy > best_depth:
			best = i
			best_depth = gx + gy
	if best < 0:
		return
	accept_event()
	_buildings[best]["pop"] = t
	building_tapped.emit()
	var at: Vector2 = iso(float(_buildings[best]["gx"]) + 0.5, float(_buildings[best]["gy"]) + 0.5, _height(_buildings[best]), _tile, _origin)
	for k in 9:
		var a: float = -PI * 0.5 + randf_range(-0.9, 0.9)
		_coins.append({"pos": at, "v": Vector2(cos(a), sin(a)) * randf_range(320.0, 560.0), "life": 1.1, "spin": randf()})


func _make_city() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1453
	var order: Array[Vector2i] = []
	for gy in N:
		for gx in N:
			if gy == STREET_ROW or gx == STREET_COL:
				continue
			order.append(Vector2i(gx, gy))
	# Rise from the middle outwards.
	var mid := Vector2(N * 0.5 - 0.5, N * 0.5 - 0.5)
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return Vector2(a).distance_to(mid) < Vector2(b).distance_to(mid))
	var k: int = 0
	for cell in order:
		if rng.randf() < 0.22:
			_trees.append(cell)
			continue
		_buildings.append({"gx": cell.x, "gy": cell.y, "levels": rng.randi_range(2, 6),
			"facade": FACADES[rng.randi() % FACADES.size()], "flat": rng.randf() < 0.35,
			"born": 0.25 + 0.09 * float(k), "pop": -10.0})
		k += 1
	for i in 3:
		_cars.append({"row": i % 2 == 0, "p": float(i) * 2.6, "speed": rng.randf_range(0.9, 1.5),
			"color": CAR_COLORS[i % CAR_COLORS.size()], "lane": 0.3 if i % 2 == 0 else 0.7})
	_pin_to = 0


func _fit() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	# Grid is N tiles wide and N/2 tiles tall, plus room for the tallest roofs.
	_tile = minf(size.x * 0.94 / float(N), size.y / (float(N) * 0.5 + 2.2))
	var grid_h: float = float(N) * _tile * 0.5
	_origin = Vector2(size.x * 0.5, size.y - grid_h - _tile * 0.15)


func _height(b: Dictionary) -> float:
	var grow: float = back_out(clampf((t - float(b["born"])) / 0.55, 0.0, 1.0))
	var pop: float = t - float(b["pop"])
	var bounce: float = 0.0
	if pop >= 0.0 and pop < 0.5:
		bounce = sin(pop / 0.5 * PI) * 0.35
	return (0.25 + float(b["levels"]) * 0.32) * grow + bounce


func _draw() -> void:
	var appear: float = clampf(t / 0.4, 0.0, 1.0)
	_draw_shadow(appear)
	_draw_ground(appear)
	# Painter's order: everything sorted by depth (gx + gy).
	var items: Array = []
	for i in _buildings.size():
		var b: Dictionary = _buildings[i]
		items.append([float(b["gx"]) + float(b["gy"]) + 1.0, 0, i])
	for i in _trees.size():
		items.append([float(_trees[i].x) + float(_trees[i].y) + 1.0, 1, i])
	for i in _cars.size():
		var c: Dictionary = _cars[i]
		var p: float = float(c["p"]) - 1.0
		var d: float = (p + float(STREET_ROW) + float(c["lane"])) if bool(c["row"]) else (float(STREET_COL) + float(c["lane"]) + p)
		items.append([d + 0.2, 2, i])
	items.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for it: Array in items:
		match int(it[1]):
			0:
				_draw_building(_buildings[int(it[2])])
			1:
				_draw_tree(_trees[int(it[2])], int(it[2]))
			2:
				_draw_car(_cars[int(it[2])])
	_draw_pin()
	_draw_coins()


func _draw_shadow(a: float) -> void:
	var c: Vector2 = iso(float(N) * 0.5, float(N) * 0.5, 0.0, _tile, _origin) + Vector2(0, _tile * 0.35)
	var pts := PackedVector2Array()
	for i in 24:
		var ang: float = TAU * float(i) / 24.0
		pts.append(c + Vector2(cos(ang) * float(N) * _tile * 0.56, sin(ang) * float(N) * _tile * 0.29))
	draw_colored_polygon(pts, Color(0.02, 0.2, 0.25, 0.18 * a))


func _draw_ground(a: float) -> void:
	# Raised base slab.
	var d: float = 0.35
	var l := PackedVector2Array([iso(0, N, 0, _tile, _origin), iso(N, N, 0, _tile, _origin), iso(N, N, -d, _tile, _origin), iso(0, N, -d, _tile, _origin)])
	var r := PackedVector2Array([iso(N, 0, 0, _tile, _origin), iso(N, N, 0, _tile, _origin), iso(N, N, -d, _tile, _origin), iso(N, 0, -d, _tile, _origin)])
	draw_colored_polygon(l, Color("b98b5e", a))
	draw_colored_polygon(r, Color("a07548", a))
	for gy in N:
		for gx in N:
			var road: bool = gy == STREET_ROW or gx == STREET_COL
			var col: Color = ROAD if road else (GRASS if (gx + gy) % 2 == 0 else GRASS_DARK)
			col.a = a
			draw_colored_polygon(PackedVector2Array([iso(gx, gy, 0, _tile, _origin), iso(gx + 1, gy, 0, _tile, _origin),
				iso(gx + 1, gy + 1, 0, _tile, _origin), iso(gx, gy + 1, 0, _tile, _origin)]), col)
	# Dashed centre lines.
	for i in N:
		if i != STREET_COL:
			draw_line(iso(i + 0.3, STREET_ROW + 0.5, 0, _tile, _origin), iso(i + 0.7, STREET_ROW + 0.5, 0, _tile, _origin), Color(ROAD_LINE, a * 0.75), 2.0)
		if i != STREET_ROW:
			draw_line(iso(STREET_COL + 0.5, i + 0.3, 0, _tile, _origin), iso(STREET_COL + 0.5, i + 0.7, 0, _tile, _origin), Color(ROAD_LINE, a * 0.75), 2.0)


func _draw_building(b: Dictionary) -> void:
	var h: float = _height(b)
	if h <= 0.01:
		return
	var x0: float = float(b["gx"]) + 0.12
	var y0: float = float(b["gy"]) + 0.12
	var x1: float = x0 + 0.76
	var y1: float = y0 + 0.76
	var f: Color = b["facade"]
	var left := PackedVector2Array([iso(x0, y1, 0, _tile, _origin), iso(x1, y1, 0, _tile, _origin), iso(x1, y1, h, _tile, _origin), iso(x0, y1, h, _tile, _origin)])
	var right := PackedVector2Array([iso(x1, y0, 0, _tile, _origin), iso(x1, y1, 0, _tile, _origin), iso(x1, y1, h, _tile, _origin), iso(x1, y0, h, _tile, _origin)])
	draw_colored_polygon(left, f)
	draw_colored_polygon(right, f.darkened(0.14))
	# Windows: one row per level on both visible faces.
	var levels: int = int(b["levels"])
	for lv in levels:
		var z: float = 0.25 + float(lv) * 0.32 + 0.08
		if z + 0.14 > h:
			break
		for k in 2:
			var u: float = 0.18 + float(k) * 0.38
			_window(Vector2(x0 + u * 0.76, y1), Vector2(x0 + (u + 0.2) * 0.76, y1), z)
			_window(Vector2(x1, y0 + u * 0.76), Vector2(x1, y0 + (u + 0.2) * 0.76), z)
	if bool(b["flat"]):
		draw_colored_polygon(PackedVector2Array([iso(x0, y0, h, _tile, _origin), iso(x1, y0, h, _tile, _origin), iso(x1, y1, h, _tile, _origin), iso(x0, y1, h, _tile, _origin)]), f.lightened(0.35))
	else:
		# Hip roof: four faces to a ridge point.
		var apex: Vector2 = iso((x0 + x1) * 0.5, (y0 + y1) * 0.5, h + 0.42, _tile, _origin)
		draw_colored_polygon(PackedVector2Array([iso(x0, y0, h, _tile, _origin), iso(x1, y0, h, _tile, _origin), apex]), ROOF.lightened(0.1))
		draw_colored_polygon(PackedVector2Array([iso(x0, y0, h, _tile, _origin), iso(x0, y1, h, _tile, _origin), apex]), ROOF.lightened(0.18))
		draw_colored_polygon(PackedVector2Array([iso(x1, y0, h, _tile, _origin), iso(x1, y1, h, _tile, _origin), apex]), ROOF.darkened(0.12))
		draw_colored_polygon(PackedVector2Array([iso(x0, y1, h, _tile, _origin), iso(x1, y1, h, _tile, _origin), apex]), ROOF)


func _window(a: Vector2, b: Vector2, z: float) -> void:
	draw_colored_polygon(PackedVector2Array([iso(a.x, a.y, z, _tile, _origin), iso(b.x, b.y, z, _tile, _origin),
		iso(b.x, b.y, z + 0.14, _tile, _origin), iso(a.x, a.y, z + 0.14, _tile, _origin)]), WINDOW)


func _draw_tree(cell: Vector2i, i: int) -> void:
	var grow: float = back_out(clampf((t - 0.6 - 0.05 * float(i)) / 0.5, 0.0, 1.0))
	if grow <= 0.0:
		return
	var sway: float = sin(t * 1.6 + float(i)) * 0.04
	var base: Vector2 = iso(float(cell.x) + 0.5, float(cell.y) + 0.5, 0.0, _tile, _origin)
	var top: Vector2 = iso(float(cell.x) + 0.5 + sway, float(cell.y) + 0.5, 0.9 * grow, _tile, _origin)
	draw_line(base, base.lerp(top, 0.45), Color("8b5a3c"), maxf(3.0, _tile * 0.06))
	var r: float = _tile * 0.22 * grow
	draw_circle(top + Vector2(0, r * 0.4), r * 1.05, Color("3fae5c"))
	draw_circle(top + Vector2(-r * 0.25, r * 0.1), r * 0.7, Color("58c374"))


func _draw_car(c: Dictionary) -> void:
	if t < 1.2:
		return
	var p: float = float(c["p"]) - 1.0
	var lane: float = float(c["lane"])
	var cx: float
	var cy: float
	if bool(c["row"]):
		cx = p
		cy = float(STREET_ROW) + lane
	else:
		cx = float(STREET_COL) + lane
		cy = p
	if cx < -0.4 or cy < -0.4 or cx > float(N) + 0.4 or cy > float(N) + 0.4:
		return
	var hx: float = 0.22 if bool(c["row"]) else 0.12
	var hy: float = 0.12 if bool(c["row"]) else 0.22
	var col: Color = c["color"]
	var h: float = 0.22
	draw_colored_polygon(PackedVector2Array([iso(cx - hx, cy + hy, 0, _tile, _origin), iso(cx + hx, cy + hy, 0, _tile, _origin), iso(cx + hx, cy + hy, h, _tile, _origin), iso(cx - hx, cy + hy, h, _tile, _origin)]), col)
	draw_colored_polygon(PackedVector2Array([iso(cx + hx, cy - hy, 0, _tile, _origin), iso(cx + hx, cy + hy, 0, _tile, _origin), iso(cx + hx, cy + hy, h, _tile, _origin), iso(cx + hx, cy - hy, h, _tile, _origin)]), col.darkened(0.2))
	draw_colored_polygon(PackedVector2Array([iso(cx - hx, cy - hy, h, _tile, _origin), iso(cx + hx, cy - hy, h, _tile, _origin), iso(cx + hx, cy + hy, h, _tile, _origin), iso(cx - hx, cy + hy, h, _tile, _origin)]), col.lightened(0.3))


func _draw_pin() -> void:
	if _buildings.is_empty() or t < 2.0:
		return
	var k: float = clampf((t - _pin_t0) / 0.6, 0.0, 1.0)
	var a: Dictionary = _buildings[_pin_from]
	var b: Dictionary = _buildings[_pin_to]
	var pa: Vector2 = iso(float(a["gx"]) + 0.5, float(a["gy"]) + 0.5, _height(a) + 0.9, _tile, _origin)
	var pb: Vector2 = iso(float(b["gx"]) + 0.5, float(b["gy"]) + 0.5, _height(b) + 0.9, _tile, _origin)
	var p: Vector2 = pa.lerp(pb, k) - Vector2(0, sin(k * PI) * _tile * 0.9)
	p.y += sin(t * 3.0) * _tile * 0.05
	var r: float = _tile * 0.2
	draw_colored_polygon(PackedVector2Array([p + Vector2(-r * 0.75, r * 0.4), p + Vector2(r * 0.75, r * 0.4), p + Vector2(0, r * 1.9)]), PIN)
	draw_circle(p, r, PIN)
	draw_circle(p, r * 0.42, Color.WHITE)


func _draw_coins() -> void:
	for k: Dictionary in _coins:
		var life: float = float(k["life"])
		var a: float = clampf(life / 0.4, 0.0, 1.0)
		var r: float = _tile * 0.13
		var squash: float = absf(cos(t * 9.0 + float(k["spin"]) * TAU))
		var pos: Vector2 = k["pos"]
		draw_set_transform(pos, 0.0, Vector2(maxf(0.25, squash), 1.0))
		draw_circle(Vector2.ZERO, r, Color(COIN_EDGE, a))
		draw_circle(Vector2.ZERO, r * 0.74, Color(COIN, a))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
