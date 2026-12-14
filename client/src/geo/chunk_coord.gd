class_name ChunkCoord
extends RefCounted
## Chunk grid math (TECHNICAL_ARCHITECTURE.md §4.2). Mirrors tools/osm-pipeline/src/chunking.ts.


## Chunk containing a world point (x, z), flooring toward negative infinity.
static func of_point(xz: Vector2, size: float) -> Vector2i:
	return Vector2i(floori(xz.x / size), floori(xz.y / size))


## File key used by the pipeline, e.g. "-1_2".
static func key(c: Vector2i) -> String:
	return "%d_%d" % [c.x, c.y]


## World-space centre (x, z) of a chunk.
static func center(c: Vector2i, size: float) -> Vector2:
	return Vector2((c.x + 0.5) * size, (c.y + 0.5) * size)


## Shortest distance from a point to a chunk's square (0 if inside).
static func distance_to(c: Vector2i, xz: Vector2, size: float) -> float:
	var min_x: float = c.x * size
	var min_z: float = c.y * size
	var dx: float = maxf(maxf(min_x - xz.x, 0.0), xz.x - (min_x + size))
	var dz: float = maxf(maxf(min_z - xz.y, 0.0), xz.y - (min_z + size))
	return sqrt(dx * dx + dz * dz)
