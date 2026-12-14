class_name LodTileReader
extends RefCounted
## Decodes a far LOD tile ("ICL1", schema 1, TECHNICAL_ARCHITECTURE.md §13.4).
## Pure and thread-safe. Writer: tools/osm-pipeline/src/lod.ts.

const MAGIC: String = "ICL1"
const SCHEMA: int = 1


## One simplified building of a tile.
class LodBuilding:
	extends RefCounted
	## FNV-1a hash of the building id (drives colours like [BuildingStyle]).
	var hash: int = 0
	var category: String = "other"
	## Index 0..15 of the near chunk inside the tile that owns this building.
	var sub: int = 0
	var height: float = 9.0
	var has_holes: bool = false
	## Convex outline, ≤ 8 vertices, world metres (x, z).
	var ring := PackedVector2Array()


## One green or water area piece of a tile.
class LodArea:
	extends RefCounted
	var kind: String = ""
	var sub: int = 0
	var ring := PackedVector2Array()


## Decoded tile.
class LodTile:
	extends RefCounted
	var coord := Vector2i.ZERO
	var chunk_size: float = 250.0
	var tile_chunks: int = 4
	var buildings: Array[LodBuilding] = []
	var areas: Array[LodArea] = []


var _buf: PackedByteArray
var _o: int = 0


## Decodes [param bytes]; returns null (with a warning) when they are not a valid tile.
static func decode(bytes: PackedByteArray) -> LodTile:
	var r := LodTileReader.new()
	return r._decode(bytes)


func _decode(bytes: PackedByteArray) -> LodTile:
	_buf = bytes
	_o = 0
	if bytes.size() < 13 or bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		push_warning("LodTileReader: not an ICL1 tile")
		return null
	_o = 4
	if _u16() != SCHEMA:
		push_warning("LodTileReader: unsupported schema")
		return null
	var t := LodTile.new()
	t.coord = Vector2i(_i16(), _i16())
	t.chunk_size = float(_u16())
	t.tile_chunks = _u8()
	var strings := PackedStringArray()
	for k in _u16():
		var n: int = _u8()
		strings.push_back(_buf.slice(_o, _o + n).get_string_from_utf8())
		_o += n
	var span: float = t.chunk_size * t.tile_chunks
	var centre := Vector2((t.coord.x + 0.5) * span, (t.coord.y + 0.5) * span)
	var nb: int = _u32()
	for k in nb:
		var b := LodBuilding.new()
		b.hash = _u32()
		b.category = strings[_u8()]
		b.sub = _u8()
		b.height = _u16() / 10.0
		b.has_holes = _u8() == 1
		b.ring = _ring(_u8(), centre)
		t.buildings.append(b)
	var na: int = _u32()
	for k in na:
		var a := LodArea.new()
		a.kind = strings[_u8()]
		a.sub = _u8()
		a.ring = _ring(_u16(), centre)
		t.areas.append(a)
	if _o > _buf.size():
		push_warning("LodTileReader: truncated tile")
		return null
	return t


func _ring(n: int, centre: Vector2) -> PackedVector2Array:
	var r := PackedVector2Array()
	r.resize(n)
	for k in n:
		r[k] = Vector2(_i16() / 10.0 + centre.x, _i16() / 10.0 + centre.y)
	return r


func _u8() -> int:
	var v: int = _buf.decode_u8(_o) if _o < _buf.size() else 0
	_o += 1
	return v


func _u16() -> int:
	var v: int = _buf.decode_u16(_o) if _o + 2 <= _buf.size() else 0
	_o += 2
	return v


func _i16() -> int:
	var v: int = _buf.decode_s16(_o) if _o + 2 <= _buf.size() else 0
	_o += 2
	return v


func _u32() -> int:
	var v: int = _buf.decode_u32(_o) if _o + 4 <= _buf.size() else 0
	_o += 4
	return v
