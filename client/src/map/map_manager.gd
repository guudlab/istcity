class_name MapManager
extends Node3D
## Streams map chunks around a focus point (TECHNICAL_ARCHITECTURE.md §6.3).
##
## Worker threads parse chunk files and build mesh arrays; the main thread attaches
## at most [member max_attach_per_frame] chunks per frame. Knows nothing about
## ownership or UI.

signal region_loaded(manifest: Dictionary)

@export var region_id: String = "historical_peninsula_poc"
## Node whose global position is the streaming focus (usually the camera rig).
@export var focus_node: Node3D
@export var load_radius_m: float = 900.0
@export var unload_radius_m: float = 1200.0
@export var max_attach_per_frame: int = 1
@export var max_concurrent_loads: int = 2

var manifest: Dictionary = {}
var source: ChunkSource
var streamer := ChunkStreamer.new()

var _resident: Dictionary = {}  # Vector2i -> MapChunk
var _pending: Dictionary = {}  # Vector2i -> task id
var _ready_queue: Array = []  # [ChunkContent, MeshData, build_ms], guarded by _mutex
var _mutex := Mutex.new()
var _roof_failures: int = 0
## Street props, loaded once on the main thread and read-only afterwards (§13.6.2).
var props: PropLibrary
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
	region_loaded.emit(manifest)


func _process(_delta: float) -> void:
	if manifest.is_empty():
		return
	var focus: Vector2 = focus_xz()
	_attach_ready()
	for c in streamer.to_unload(focus, _resident):
		_unload(c)
	var busy: Dictionary = _resident.merged(_pending)
	for c in streamer.to_load(focus, busy):
		if _pending.size() >= max_concurrent_loads:
			break
		_pending[c] = WorkerThreadPool.add_task(_load_job.bind(c), false, "chunk %s" % ChunkCoord.key(c))


func _exit_tree() -> void:
	for c: Vector2i in _pending:
		WorkerThreadPool.wait_for_task_completion(_pending[c])
	_pending.clear()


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


## Blocks until all wanted chunks are resident (tests/tools only).
func load_all_blocking() -> void:
	var focus: Vector2 = focus_xz()
	var busy: Dictionary = _resident.merged(_pending)
	for c in streamer.to_load(focus, busy):
		_pending[c] = WorkerThreadPool.add_task(_load_job.bind(c))
	for c: Vector2i in _pending.keys():
		WorkerThreadPool.wait_for_task_completion(_pending[c])
		_pending.erase(c)
	while not _ready_queue.is_empty():
		_attach_ready(1 << 30)


func _load_job(c: Vector2i) -> void:
	var t0: int = Time.get_ticks_usec()
	var content: ChunkSource.ChunkContent = source.load_chunk(c)
	if content == null:
		content = ChunkSource.ChunkContent.new()
		content.coord = c
	var md: BuildingMeshBuilder.MeshData = BuildingMeshBuilder.build(content.buildings, content.roads, content.areas, content.points, props)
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
		_roof_failures += md.roof_failures
		add_child(chunk)
		_resident[content.coord] = chunk
		max_attach_ms = maxf(max_attach_ms, (Time.get_ticks_usec() - t0) / 1000.0)
		EventBus.chunk_loaded.emit(content.coord)
		n -= 1


func _unload(c: Vector2i) -> void:
	var chunk: MapChunk = _resident.get(c)
	if chunk == null:
		return
	_resident.erase(c)
	chunk.queue_free()
	EventBus.chunk_unloaded.emit(c)
