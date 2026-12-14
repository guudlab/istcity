class_name ForSaleMarkers
extends Node3D
## Yellow outline around buildings the server lists as for sale, and a "Satılık" tag
## over the few nearest the screen centre when zoomed in (ROADMAP 3.10, Kaan's design
## 14 Dec 2026). Phase 4 (§15.7): the player's own buildings get a green outline and
## other players' a slate one. Driven by the chunk overlay from the API, never by the
## chunk files: map data is not game state. One unshaded mesh per resident chunk with
## markers, one surface (draw call) per colour present. Offline or not configured:
## nothing is drawn.

const COLOR := Color(1.0, 0.80, 0.16)
## Outline of the player's own buildings.
const MINE_COLOR := Color(0.16, 0.78, 0.45)
## Outline of buildings other players own.
const OTHERS_COLOR := Color(0.45, 0.52, 0.68)
## Width of the outline ribbons, metres.
const LINE_W: float = 1.6
## Tags are shown only when the view is narrower than this, metres.
const TAG_MAX_VIEW_M: float = 650.0
## Most tags on screen at once.
const MAX_TAGS: int = 4
## Nearest candidates considered before spacing the tags apart.
const CANDIDATES: int = 16
## Minimum distance between two tags on screen, pixels.
const TAG_GAP_PX: float = 150.0
## Seconds between picking which buildings get a tag.
const PICK_INTERVAL_S: float = 0.3

var map_manager: MapManager

var lookup: BackendPropertyLookup

var _meshes: Dictionary = {}  # Vector2i -> MeshInstance3D
var _anchors: Dictionary = {}  # Vector2i -> PackedVector3Array (top centre of each for-sale building)
var _tags: Array[Control] = []
var _tag_pos: PackedVector3Array = PackedVector3Array()
var _tag_count: int = 0
var _pick_timer: float = 0.0
var _best_d: PackedFloat32Array = PackedFloat32Array()
var _cand_pos: PackedVector3Array = PackedVector3Array()
var _cand_px: PackedVector2Array = PackedVector2Array()


func _ready() -> void:
	EventBus.chunk_loaded.connect(_on_chunk_loaded)
	EventBus.chunk_unloaded.connect(_on_chunk_unloaded)
	var layer := CanvasLayer.new()
	layer.name = "ForSaleTags"
	layer.layer = 0
	add_child(layer)
	for k in MAX_TAGS:
		var t := _make_tag()
		layer.add_child(t)
		_tags.append(t)
	_tag_pos.resize(MAX_TAGS)
	_cand_pos.resize(CANDIDATES)
	_cand_px.resize(CANDIDATES)
	_best_d.resize(CANDIDATES)


## Number of chunks that currently show outlines.
func marked_chunks() -> int:
	return _meshes.size()


func _process(delta: float) -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	var show: bool = cam != null and map_manager != null and not _anchors.is_empty() \
		and map_manager.view_width_m() < TAG_MAX_VIEW_M
	if not show:
		for t in _tags:
			t.visible = false
		return
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_pick_timer -= delta
	if _pick_timer <= 0.0:
		_pick_timer = PICK_INTERVAL_S
		_pick(cam, vp)
	for k in MAX_TAGS:
		var t: Control = _tags[k]
		if k >= _tag_count:
			t.visible = false
			continue
		var p: Vector2 = cam.unproject_position(_tag_pos[k])
		t.position = p - Vector2(t.size.x * 0.5, t.size.y)
		t.visible = true


## Picks up to MAX_TAGS anchors near the screen centre, at least TAG_GAP_PX apart
## (fixed-size buffers, no allocations).
func _pick(cam: Camera3D, vp: Vector2) -> void:
	var centre: Vector2 = vp * 0.5
	var n: int = 0
	for k in CANDIDATES:
		_best_d[k] = INF
	for arr: PackedVector3Array in _anchors.values():
		for a in arr:
			var p: Vector2 = cam.unproject_position(a)
			if p.x < 60.0 or p.y < 120.0 or p.x > vp.x - 60.0 or p.y > vp.y:
				continue
			var d: float = p.distance_squared_to(centre)
			if d >= _best_d[CANDIDATES - 1]:
				continue
			var i: int = CANDIDATES - 1
			while i > 0 and _best_d[i - 1] > d:
				_best_d[i] = _best_d[i - 1]
				_cand_pos[i] = _cand_pos[i - 1]
				_cand_px[i] = _cand_px[i - 1]
				i -= 1
			_best_d[i] = d
			_cand_pos[i] = a
			_cand_px[i] = p
			n = mini(n + 1, CANDIDATES)
	_tag_count = 0
	var gap2: float = TAG_GAP_PX * TAG_GAP_PX
	for c in n:
		var ok: bool = true
		for t in _tag_count:
			if cam.unproject_position(_tag_pos[t]).distance_squared_to(_cand_px[c]) < gap2:
				ok = false
				break
		if ok:
			_tag_pos[_tag_count] = _cand_pos[c]
			_tag_count += 1
			if _tag_count == MAX_TAGS:
				return


## Rebuilds the markers of chunk [param coord] from a fresh overlay (after a purchase).
func refresh_chunk(coord: Vector2i) -> void:
	_on_chunk_unloaded(coord)
	await _on_chunk_loaded(coord)


func _on_chunk_loaded(coord: Vector2i) -> void:
	if map_manager == null or lookup == null:
		return
	var sets: Variant = await lookup.marker_sets(map_manager.region_id, coord)
	if sets == null:
		return
	var ids: Dictionary = (sets as Dictionary)["for_sale"]
	var records: Variant = map_manager.chunk_records(coord)  # may have unloaded meanwhile
	if records == null or _meshes.has(coord):
		return
	var mesh := build_marker_mesh(records as Array[BuildingRecord], sets as Dictionary)
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.name = "ForSale_%d_%d" % [coord.x, coord.y]
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_meshes[coord] = mi
	_anchors[coord] = tag_anchors(records as Array[BuildingRecord], ids as Dictionary)


func _on_chunk_unloaded(coord: Vector2i) -> void:
	var mi: MeshInstance3D = _meshes.get(coord)
	if mi != null:
		mi.queue_free()
		_meshes.erase(coord)
	_anchors.erase(coord)


## Wall-top height of [param rec] (the eaves on pitched roofs), metres.
static func outline_height(rec: BuildingRecord) -> float:
	return maxf(rec.height, 1.0) + 0.15


## Point above each listed building where its tag points to.
static func tag_anchors(records: Array[BuildingRecord], ids: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for rec in records:
		if not ids.has(rec.id) or rec.outer.size() < 3:
			continue
		var c := Vector2.ZERO
		for p in rec.outer:
			c += p
		c /= float(rec.outer.size())
		out.append(Vector3(c.x, BuildingMeshBuilder.top_height(rec) + 1.5, c.y))
	return out


## One mesh with a surface per non-empty set of [param sets] ("for_sale" yellow,
## "mine" green, "others" slate); null when every set is empty.
static func build_marker_mesh(records: Array[BuildingRecord], sets: Dictionary) -> ArrayMesh:
	var am: ArrayMesh = null
	for key: String in ["for_sale", "mine", "others"]:
		var ids: Dictionary = sets.get(key, {})
		if ids.is_empty():
			continue
		var verts := outline_vertices(records, ids)
		if verts.is_empty():
			continue
		if am == null:
			am = ArrayMesh.new()
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		am.surface_set_material(am.get_surface_count() - 1, _material_for(key))
	return am


## Yellow ribbons along the ground ring, the wall-top ring and every corner of each
## building in [param records] whose id is in [param ids]; null when none.
## Pure apart from resource creation.
static func build_mesh(records: Array[BuildingRecord], ids: Dictionary) -> ArrayMesh:
	return build_marker_mesh(records, {"for_sale": ids})


## Outline triangles for the buildings of [param records] whose id is in [param ids].
static func outline_vertices(records: Array[BuildingRecord], ids: Dictionary) -> PackedVector3Array:
	var verts := PackedVector3Array()
	for rec in records:
		if not ids.has(rec.id) or rec.outer.size() < 3:
			continue
		var top: float = outline_height(rec)
		var ring: PackedVector2Array = rec.outer
		var n: int = ring.size()
		for i in n:
			var a: Vector2 = ring[i]
			var b: Vector2 = ring[(i + 1) % n]
			_flat_ribbon(verts, a, b, 0.12)
			_flat_ribbon(verts, a, b, top)
			_corner(verts, a, 0.0, top)
	return verts


## Horizontal strip of width LINE_W centred on edge a-b at height y.
static func _flat_ribbon(v: PackedVector3Array, a: Vector2, b: Vector2, y: float) -> void:
	var d: Vector2 = b - a
	if d.length_squared() < 0.0001:
		return
	var o: Vector2 = d.normalized().orthogonal() * (LINE_W * 0.5)
	var ex: Vector2 = d.normalized() * (LINE_W * 0.5)  # overlap at corners
	var p0 := a - ex - o
	var p1 := b + ex - o
	var p2 := b + ex + o
	var p3 := a - ex + o
	v.append_array([Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y), Vector3(p2.x, y, p2.y),
		Vector3(p0.x, y, p0.y), Vector3(p2.x, y, p2.y), Vector3(p3.x, y, p3.y)])


## Two crossed vertical strips at corner [param p], visible from every side.
static func _corner(v: PackedVector3Array, p: Vector2, y0: float, y1: float) -> void:
	var h: float = LINE_W * 0.5
	for o: Vector2 in [Vector2(h, 0), Vector2(0, h)]:
		var a := p - o
		var b := p + o
		v.append_array([Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y),
			Vector3(a.x, y0, a.y), Vector3(b.x, y1, b.y), Vector3(a.x, y1, a.y)])


static func _make_tag() -> Control:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	box.visible = false
	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 0.80, 0.16)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	sb.shadow_color = Color(0, 0, 0, 0.25)
	sb.shadow_size = 4
	pill.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = "Satılık"
	l.add_theme_font_size_override("font_size", 22)
	l.add_theme_color_override("font_color", Color(0.12, 0.16, 0.30))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(l)
	box.add_child(pill)
	var stick := ColorRect.new()
	stick.color = Color(1.0, 0.80, 0.16)
	stick.custom_minimum_size = Vector2(3, 22)
	stick.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	stick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(stick)
	return box


static var _mats: Dictionary = {}


static func _material() -> StandardMaterial3D:
	return _material_for("for_sale")


## Shared unshaded material per marker set.
static func _material_for(key: String) -> StandardMaterial3D:
	var m: StandardMaterial3D = _mats.get(key)
	if m == null:
		m = StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = MINE_COLOR if key == "mine" else (OTHERS_COLOR if key == "others" else COLOR)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mats[key] = m
	return m
