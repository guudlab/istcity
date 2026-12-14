class_name ChunkStreamer
extends RefCounted
## Decides which chunks should be resident for a focus point (pure, testable).
## Chunks within [member load_radius_m] load; resident chunks unload only beyond
## [member unload_radius_m] (hysteresis avoids thrashing at the edge).

var chunk_size: float = AppConfig.CHUNK_SIZE_M
var load_radius_m: float = 600.0
var unload_radius_m: float = 800.0
## Chunks that exist in the region (from the manifest).
var available: Dictionary = {}  # Vector2i -> true


## Chunks that should be loaded but are not resident, nearest first.
func to_load(focus: Vector2, resident: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in available:
		if not resident.has(c) and ChunkCoord.distance_to(c, focus, chunk_size) <= load_radius_m:
			out.append(c)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return ChunkCoord.distance_to(a, focus, chunk_size) < ChunkCoord.distance_to(b, focus, chunk_size))
	return out


## Resident chunks that are now far enough away to free.
func to_unload(focus: Vector2, resident: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in resident:
		if ChunkCoord.distance_to(c, focus, chunk_size) > unload_radius_m:
			out.append(c)
	return out
