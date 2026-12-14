class_name MapManager
extends Node3D
## Streams map chunks around a focus point (TECHNICAL_ARCHITECTURE.md §6.3), plus far
## LOD tiles that fill the rest of the view (§13.4), plus dimmed context tiles of the
## districts around the region (§13.11), which are never selectable.
##
## Worker threads parse chunk files and build mesh arrays; the main thread attaches
## at most [member max_attach_per_frame] chunks (and tiles) per frame. When the focus
## node is a [CameraController], the near radius follows its zoom and a loaded near
## chunk hides its part of the far tile. Knows nothing about ownership or UI.

signal region_loaded(manifest: Dictionary)

@export var region_id: String = "historical_peninsula"
## Node whose global position is the streaming focus (usually the camera rig).
@export var focus_node: Node3D
@export var load_radius_m: float = 900.0
@export var unload_radius_m: float = 1200.0
@export var max_attach_per_frame: int = 1
@export var max_concurrent_loads: int = 2

var manifest: Dictionary = {}
var source: ChunkSource
var streamer := ChunkStreamer.new()
## Far LOD tiles (1 km); [member ChunkStreamer.chunk_size] is the tile edge.
var tile_streamer := ChunkStreamer.new()
## Context tiles around the region (1 km, §13.11); drawn dimmed, never picked.
var context_streamer := ChunkStreamer.new()

var _resident: Dictionary = {}  # Vector2i -> MapChunk
var _pending: Dictionary = {}  # Vector2i -> task id
var _ready_queue: Array = []  # [ChunkContent, MeshData, build_ms], guarded by _mutex
var _mutex := Mutex.new()
var _tiles: Dictionary = {}  # Vector2i -> MeshInstance3D (meta "triangles")
var _tile_pending: Dictionary = {}  # Vector2i -> task id
var _tile_ready: Array = []  # [Vector2i, surface arrays], guarded by _mutex
var _ctx: Dictionary = {}  # Vector2i -> MeshInstance3D (meta "triangles")
var _ctx_pending: Dictionary = {}  # Vector2i -> task id
var _ctx_ready: Array = []  # [Vector2i, surface arrays], guarded by _mutex
var _roof_failures: int = 0
## Street props, loaded once on the main thread and read-only afterwards (§13.6.2).
var props: PropLibrary
## Graphics tier in force (§13.7): props, rooftop details and the near radius cap.
var quality: QualitySettings = QualitySettings.for_tier(QualitySettings.Tier.HIGH)
## Slowest worker-side chunk load+build and main-thread attach since the last
## [method reset_timing_stats], in milliseconds (budgets: §11).
var max_build_ms: float = 0.0
var max_attach_ms: float = 0.0


func _ready() -> void:
	if source == null:
		source = FileChunkSource.new(region_id)
	if props == null:
		props = PropLibrary.load_default()
	manifest = source.load_manifest()
	if manifest.is_empty():
		push_error("MapManager: no manifest for region '%s'" % region_id)
		return
	streamer.chunk_size = float(manifest.get("chunk_size_m", AppConfig.CHUNK_SIZE_M))
	streamer.load_radius_m = load_radius_m
	streamer.unload_radius_m = unload_radius_m
	for c: Dictionary in manifest.get("chunks", []):
		streamer.available[Vector2i(int(c["i"]), int(c["j"]))] = true
	var lod: Dictionary = manifest.get("lod", {})
	tile_streamer.chunk_size = streamer.chunk_size * float(lod.get("tile_chunks", AppConfig.LOD_TILE_CHUNKS))
	tile_streamer.load_radius_m = -1.0
	tile_streamer.unload_radius_m = -1.0
	for t: Dictionary in lod.get("tiles", []):
		tile_streamer.available[Vector2i(int(t["i"]), int(t["j"]))] = true
	var ctx: Dictionary = manifest.get("context", {})
	context_streamer.chunk_size = streamer.chunk_size * float(ctx.get("tile_chunks", AppConfig.LOD_TILE_CHUNKS))
	context_streamer.load_radius_m = -1.0
	context_streamer.unload_radius_m = -1.0
	for t: Dictionary in ctx.get("tiles", []):
		context_streamer.available[Vector2i(int(t["i"]), int(t["j"]))] = true
	region_loaded.emit(manifest)


func _process(_delta: float) -> void:
	if manifest.is_empty():
		return
	var focus: Vector2 = focus_xz()
	_apply_zoom_policy()
	_attach_ready()
	_attach_tiles()
	_attach_context()
	for c in streamer.to_unload(focus, _resident):
		_unload(c)
	for t in tile_streamer.to_unload(focus, _tiles):
		_unload_tile(t)
	for t in context_streamer.to_unload(focus, _ctx):
		_unload_context(t)
	var busy: Dictionary = _resident.merged(_pending)
	for c in streamer.to_load(focus, busy):
		if _pending.size() + _tile_pending.size() >= max_concurrent_loads:
			break
		_pending[c] = WorkerThreadPool.add_task(_load_job.bind(c), false, "chunk %s" % ChunkCoord.key(c))
	# Tiles only after the near chunks around the focus are on their way.
	if _pending.is_empty():
		for t in tile_streamer.to_load(focus, _tiles.merged(_tile_pending)):
			if _tile_pending.size() >= max_concurrent_loads:
				break
			_tile_pending[t] = WorkerThreadPool.add_task(_tile_job.bind(t), false, "tile %s" % ChunkCoord.key(t))
	# Context last: it is the least important layer.
	if _pending.is_empty() and _tile_pending.is_empty():
		for t in context_streamer.to_load(focus, _ctx.merged(_ctx_pending)):
			if _ctx_pending.size() >= max_concurrent_loads:
				break
			_ctx_pending[t] = WorkerThreadPool.add_task(_context_job.bind(t), false, "context %s" % ChunkCoord.key(t))


## Visible ground width of the focus camera, or -1 when the focus is not a camera rig.
func view_width_m() -> float:
	var rig := focus_node as CameraController
	return rig.current.zoom_m if rig != null else -1.0


## True when the view is so wide that only far tiles are drawn: taps should zoom in
## rather than select (§13.4).
func is_far_view() -> bool:
	return view_width_m() > AppConfig.NEAR_MAX_WIDTH_M


## Number of resident far tiles.
func tile_count() -> int:
	return _tiles.size()


## Triangles in resident far tiles, hidden parts included.
func tile_triangles() -> int:
	var t: int = 0
	for mi: MeshInstance3D in _tiles.values():
		t += int(mi.get_meta("triangles", 0))
	return t


## Number of resident context tiles.
func context_count() -> int:
	return _ctx.size()


## Triangles in resident context tiles.
func context_triangles() -> int:
	var t: int = 0
	for mi: MeshInstance3D in _ctx.values():
		t += int(mi.get_meta("triangles", 0))
	return t


## Hide mask of tile [param t]: bit k is set when its sub-chunk k is resident (§13.4).
func tile_hide_mask(t: Vector2i) -> int:
	var n: int = int(round(tile_streamer.chunk_size / streamer.chunk_size))
	var mask: int = 0
	for dj in n:
		for di in n:
			if _resident.has(Vector2i(t.x * n + di, t.y * n + dj)):
				mask |= 1 << (dj * n + di)
	return mask


## Switches to [param q]. When props or rooftop details change, resident chunks are
## dropped so the streamer rebuilds them with the new settings.
func apply_quality(q: QualitySettings) -> void:
	var rebuild: bool = q.props != quality.props or q.rooftop_details != quality.rooftop_details
	if not q.context_tiles:
		for t: Vector2i in _ctx.keys():
			_unload_context(t)
	var shadows_changed: bool = q.shadows != quality.shadows
	quality = q
	if shadows_changed:
		for chunk: MapChunk in _resident.values():
			chunk.set_cast_shadows(q.shadows)
		for mi: MeshInstance3D in _tiles.values():
			mi.cast_shadow = _shadow_casting()
	if rebuild:
		for c: Vector2i in _resident.keys():
			_unload(c)


func _shadow_casting() -> GeometryInstance3D.ShadowCastingSetting:
	return GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality.shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _apply_zoom_policy() -> void:
	var zoom: float = view_width_m()
	if zoom < 0.0:
		streamer.load_radius_m = load_radius_m
		streamer.unload_radius_m = unload_radius_m
		return
	var near: float = minf(minf(load_radius_m, quality.near_radius_max_m), ChunkStreamer.near_radius_for(zoom))
	# -1 (not 0) disables loading: distance 0 would still load the focus chunk.
	streamer.load_radius_m = near if near > 0.0 else -1.0
	streamer.unload_radius_m = near + 100.0 if near > 0.0 else -1.0
	var far: float = ChunkStreamer.far_radius_for(zoom)
	tile_streamer.load_radius_m = far
	tile_streamer.unload_radius_m = far + 1000.0
	var ctx: float = context_radius_for(zoom, quality)
	context_streamer.load_radius_m = ctx
	context_streamer.unload_radius_m = ctx + 1000.0 if ctx > 0.0 else -1.0


## Load radius of context tiles (§13.11) at view width [param zoom_m]: the far radius,
## but never under [constant AppConfig.CONTEXT_MIN_RADIUS_M] so the edge of the region
## shows its neighbours in close-up too; -1 (off) when the tier has no context.
static func context_radius_for(zoom_m: float, q: QualitySettings) -> float:
	if not q.context_tiles:
		return -1.0
	return maxf(ChunkStreamer.far_radius_for(zoom_m), AppConfig.CONTEXT_MIN_RADIUS_M)


func _tile_job(t: Vector2i) -> void:
	var tile: LodTileReader.LodTile = source.load_lod_tile(t)
	var arrays: Array = LodMeshBuilder.build(tile) if tile != null else []
	_mutex.lock()
	_tile_ready.append([t, arrays])
	_mutex.unlock()


func _attach_tiles(limit: int = -1) -> void:
	var n: int = max_attach_per_frame if limit < 0 else limit
	while n > 0:
		_mutex.lock()
		var item: Variant = _tile_ready.pop_front() if not _tile_ready.is_empty() else null
		_mutex.unlock()
		if item == null:
			return
		var t: Vector2i = item[0]
		if _tile_pending.has(t):
			WorkerThreadPool.wait_for_task_completion(_tile_pending[t])
			_tile_pending.erase(t)
		var arrays: Array = item[1]
		var mi := MeshInstance3D.new()
		mi.name = "Tile_%s" % ChunkCoord.key(t)
		if not arrays.is_empty():
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(0, MapMaterials.lod_tile())
			mi.mesh = mesh
			mi.set_meta("triangles", (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
		mi.cast_shadow = _shadow_casting()
		add_child(mi)
		_tiles[t] = mi
		_update_tile_mask(t)
		n -= 1


func _context_job(t: Vector2i) -> void:
	var tile: LodTileReader.LodTile = source.load_context_tile(t)
	var arrays: Array = LodMeshBuilder.build(tile) if tile != null else []
	_mutex.lock()
	_ctx_ready.append([t, arrays])
	_mutex.unlock()


func _attach_context(limit: int = -1) -> void:
	var n: int = max_attach_per_frame if limit < 0 else limit
	while n > 0:
		_mutex.lock()
		var item: Variant = _ctx_ready.pop_front() if not _ctx_ready.is_empty() else null
		_mutex.unlock()
		if item == null:
			return
		var t: Vector2i = item[0]
		if _ctx_pending.has(t):
			WorkerThreadPool.wait_for_task_completion(_ctx_pending[t])
			_ctx_pending.erase(t)
		var arrays: Array = item[1]
		var mi := MeshInstance3D.new()
		mi.name = "Context_%s" % ChunkCoord.key(t)
		if not arrays.is_empty():
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(0, MapMaterials.context_tile())
			mi.mesh = mesh
			mi.set_meta("triangles", (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
		# Context never casts shadows: it is background and costs nothing extra that way.
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_ctx[t] = mi
		n -= 1


func _unload_context(t: Vector2i) -> void:
	var mi: MeshInstance3D = _ctx.get(t)
	if mi == null:
		return
	_ctx.erase(t)
	mi.queue_free()


func _unload_tile(t: Vector2i) -> void:
	var mi: MeshInstance3D = _tiles.get(t)
	if mi == null:
		return
	_tiles.erase(t)
	mi.queue_free()


func _tile_of(c: Vector2i) -> Vector2i:
	var n: int = int(round(tile_streamer.chunk_size / streamer.chunk_size))
	return Vector2i(floori(float(c.x) / n), floori(float(c.y) / n))


func _update_tile_mask(t: Vector2i) -> void:
	var mi: MeshInstance3D = _tiles.get(t)
	if mi == null or mi.mesh == null:
		return
	var mat := mi.mesh.surface_get_material(0) as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("hide_mask", tile_hide_mask(t))


func _exit_tree() -> void:
	for c: Vector2i in _pending:
		WorkerThreadPool.wait_for_task_completion(_pending[c])
	_pending.clear()
	for t: Vector2i in _tile_pending:
		WorkerThreadPool.wait_for_task_completion(_tile_pending[t])
	_tile_pending.clear()
	for t: Vector2i in _ctx_pending:
		WorkerThreadPool.wait_for_task_completion(_ctx_pending[t])
	_ctx_pending.clear()


## Current focus in world (x, z).
func focus_xz() -> Vector2:
	if focus_node == null:
		return Vector2.ZERO
	return Vector2(focus_node.global_position.x, focus_node.global_position.z)


## Building at a world position, searching the resident chunk that contains it
## and its neighbours (footprints may overhang chunk borders).
func building_at(world_pos: Vector3) -> BuildingRecord:
	var xz := Vector2(world_pos.x, world_pos.z)
	var c: Vector2i = ChunkCoord.of_point(xz, streamer.chunk_size)
	for dx in [0, -1, 1]:
		for dz in [0, -1, 1]:
			var chunk: MapChunk = _resident.get(c + Vector2i(dx, dz))
			if chunk != null:
				var rec: BuildingRecord = chunk.spatial_index.building_at(xz)
				if rec != null:
					return rec
	return null


## First building hit by the world-space ray [param origin] + t·[param dir] among
## resident chunks (analytic prism test, §13.3), or null.
func raycast_building(origin: Vector3, dir: Vector3) -> BuildingRecord:
	var best: float = INF
	var best_rec: BuildingRecord = null
	for chunk: MapChunk in _resident.values():
		var hit: Dictionary = chunk.spatial_index.raycast(origin, dir)
		if not hit.is_empty() and float(hit["t"]) < best:
			best = hit["t"]
			best_rec = hit["record"]
	return best_rec


## Building with map id [param id] among resident chunks, or null.
func building_by_id(id: String) -> BuildingRecord:
	for chunk: MapChunk in _resident.values():
		var rec: BuildingRecord = chunk.spatial_index.find(id)
		if rec != null:
			return rec
	return null


## Buildings of the resident chunk at [param coord], or null when it is not resident.
func chunk_records(coord: Vector2i) -> Variant:
	var chunk: MapChunk = _resident.get(coord)
	return chunk.spatial_index.records() if chunk != null else null


## Chunk that holds building [param id] (the server's chunk overlay key, §14.7);
## false in the first element when the building is not resident.
func chunk_of_building(id: String) -> Array:
	for chunk: MapChunk in _resident.values():
		if chunk.spatial_index.find(id) != null:
			return [true, chunk.coord]
	return [false, Vector2i.ZERO]


## Clears [member max_build_ms] and [member max_attach_ms].
func reset_timing_stats() -> void:
	max_build_ms = 0.0
	max_attach_ms = 0.0


func resident_count() -> int:
	return _resident.size()


func pending_count() -> int:
	return _pending.size()


func resident_triangles() -> int:
	var t: int = 0
	for c: MapChunk in _resident.values():
		t += c.triangle_count
	return t


func roof_failures() -> int:
	return _roof_failures


## Region bounds in world (x, z) from the manifest.
func bounds_xz() -> Rect2:
	var b: Dictionary = manifest.get("bounds_m", {})
	if b.is_empty():
		return Rect2()
	return Rect2(Vector2(b["min_x"], b["min_z"]), Vector2(b["max_x"] - b["min_x"], b["max_z"] - b["min_z"]))


## Edge of the drawn map in world (x, z): the context bounds when the region has
## context districts (§13.11), otherwise the region bounds. The camera never shows past it.
func view_bounds_xz() -> Rect2:
	var b: Dictionary = (manifest.get("context", {}) as Dictionary).get("bounds_m", {})
	if b.is_empty():
		return bounds_xz()
	return Rect2(Vector2(b["min_x"], b["min_z"]), Vector2(b["max_x"] - b["min_x"], b["max_z"] - b["min_z"]))


## Blocks until all wanted chunks and far tiles are resident (tests/tools only).
func load_all_blocking() -> void:
	var focus: Vector2 = focus_xz()
	_apply_zoom_policy()
	for t in tile_streamer.to_load(focus, _tiles.merged(_tile_pending)):
		_tile_pending[t] = WorkerThreadPool.add_task(_tile_job.bind(t))
	for t: Vector2i in _tile_pending.keys():
		WorkerThreadPool.wait_for_task_completion(_tile_pending[t])
		_tile_pending.erase(t)
	for t in context_streamer.to_load(focus, _ctx.merged(_ctx_pending)):
		_ctx_pending[t] = WorkerThreadPool.add_task(_context_job.bind(t))
	for t: Vector2i in _ctx_pending.keys():
		WorkerThreadPool.wait_for_task_completion(_ctx_pending[t])
		_ctx_pending.erase(t)
	var busy: Dictionary = _resident.merged(_pending)
	for c in streamer.to_load(focus, busy):
		_pending[c] = WorkerThreadPool.add_task(_load_job.bind(c))
	for c: Vector2i in _pending.keys():
		WorkerThreadPool.wait_for_task_completion(_pending[c])
		_pending.erase(c)
	while not _ready_queue.is_empty():
		_attach_ready(1 << 30)
	while not _tile_ready.is_empty():
		_attach_tiles(1 << 30)
	while not _ctx_ready.is_empty():
		_attach_context(1 << 30)


func _load_job(c: Vector2i) -> void:
	var t0: int = Time.get_ticks_usec()
	var content: ChunkSource.ChunkContent = source.load_chunk(c)
	if content == null:
		content = ChunkSource.ChunkContent.new()
		content.coord = c
	var q: QualitySettings = quality
	var md: BuildingMeshBuilder.MeshData = BuildingMeshBuilder.build(content.buildings, content.roads, content.areas,
			content.points, props if q.props else null, q.rooftop_details)
	BuildingMeshBuilder.prepare_arrays(md)
	var index := BuildingSpatialIndex.new()
	index.build(content.buildings)
	_mutex.lock()
	_ready_queue.append([content, md, (Time.get_ticks_usec() - t0) / 1000.0, index])
	_mutex.unlock()


func _attach_ready(limit: int = -1) -> void:
	var n: int = max_attach_per_frame if limit < 0 else limit
	while n > 0:
		_mutex.lock()
		var item: Variant = _ready_queue.pop_front() if not _ready_queue.is_empty() else null
		_mutex.unlock()
		if item == null:
			return
		var content: ChunkSource.ChunkContent = item[0]
		var md: BuildingMeshBuilder.MeshData = item[1]
		max_build_ms = maxf(max_build_ms, item[2])
		var t0: int = Time.get_ticks_usec()
		if _pending.has(content.coord):
			WorkerThreadPool.wait_for_task_completion(_pending[content.coord])
			_pending.erase(content.coord)
		var chunk := MapChunk.new()
		chunk.setup(content, md, item[3])
		chunk.set_cast_shadows(quality.shadows)
		_roof_failures += md.roof_failures
		add_child(chunk)
		_resident[content.coord] = chunk
		_update_tile_mask(_tile_of(content.coord))
		max_attach_ms = maxf(max_attach_ms, (Time.get_ticks_usec() - t0) / 1000.0)
		EventBus.chunk_loaded.emit(content.coord)
		n -= 1


func _unload(c: Vector2i) -> void:
	var chunk: MapChunk = _resident.get(c)
	if chunk == null:
		return
	_resident.erase(c)
	chunk.queue_free()
	_update_tile_mask(_tile_of(c))
	EventBus.chunk_unloaded.emit(c)
