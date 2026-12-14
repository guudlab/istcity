class_name ChunkSource
extends RefCounted
## Abstract provider of region manifests and chunk contents (§6.3).
## Implementations must be safe to call from a worker thread for [method load_chunk].


## Parsed chunk contents.
class ChunkContent:
	extends RefCounted
	var coord := Vector2i.ZERO
	var buildings: Array[BuildingRecord] = []
	var roads: Array[RoadRecord] = []
	var areas: Array[AreaRecord] = []
	var points: Array[MapPoint] = []


## Returns the region manifest dictionary, or an empty one on failure.
func load_manifest() -> Dictionary:
	return {}


## Returns the content of one chunk, or null if it does not exist.
func load_chunk(_coord: Vector2i) -> ChunkContent:
	return null


## Far LOD tile [param _coord] (§13.4), or null when the source has none.
func load_lod_tile(_coord: Vector2i) -> LodTileReader.LodTile:
	return null


## Context tile [param _coord] around the region (§13.11), or null when the source has none.
func load_context_tile(_coord: Vector2i) -> LodTileReader.LodTile:
	return null
