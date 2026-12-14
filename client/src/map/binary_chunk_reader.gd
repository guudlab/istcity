class_name BinaryChunkReader
extends RefCounted
## Decodes the binary chunk format ("ICK2", schema 4, TECHNICAL_ARCHITECTURE.md §13.2) into records.
## Pure and thread-safe: no file or scene access. Writer: tools/osm-pipeline/src/binary.ts.

const MAGIC: String = "ICK2"
const SCHEMA: int = 5

var _buf: PackedByteArray
var _o: int = 0
var _ok: bool = true


## Decodes [param bytes]; returns null (with a warning) if the data is not a valid v2 chunk.
static func decode(bytes: PackedByteArray) -> ChunkSource.ChunkContent:
	var r := BinaryChunkReader.new()
	return r._decode(bytes)


func _decode(bytes: PackedByteArray) -> ChunkSource.ChunkContent:
	_buf = bytes
	_o = 0
	_ok = true
	if bytes.size() < 12 or bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		push_warning("BinaryChunkReader: not an ICK2 chunk")
		return null
	_o = 4
	var schema: int = _u16()
	if schema != SCHEMA:
		push_warning("BinaryChunkReader: unsupported schema %d" % schema)
		return null
	var c := ChunkSource.ChunkContent.new()
	c.coord = Vector2i(_i16(), _i16())
	var size: float = float(_u16())
	var centre := Vector2((c.coord.x + 0.5) * size, (c.coord.y + 0.5) * size)

	var strings := PackedStringArray()
	var n_strings: int = _u32()
	for k in n_strings:
		var length: int = _u16()
		if not _need(length):
			return null
		strings.append(_buf.slice(_o, _o + length).get_string_from_utf8())
		_o += length
	if not _ok:
		return null

	var n_buildings: int = _u32()
	for k in n_buildings:
		var b := BuildingRecord.new()
		b.id = _str(strings)
		b.category = _str(strings)
		b.height = _u16() / 10.0
		var lv: int = _u8()
		b.levels = lv if lv > 0 else -1
		b.display_name = _str(strings)
		b.address = _str(strings)
		b.form = _str(strings)
		b.landmark = _str(strings)
		b.use = _str(strings)
		b.frontage_m = _u16() / 10.0
		var ld: int = _u16()
		b.landmark_dist_m = -1.0 if ld == 65535 else float(ld)
		b.eligible = (_u8() & 1) == 1
		var rings: int = _u8()
		for ring_index in rings:
			var ring: PackedVector2Array = _points(centre)
			if ring_index == 0:
				b.outer = ring
			elif ring.size() >= 3:
				b.holes.append(ring)
		if not _ok:
			return null
		if b.outer.size() >= 3:
			c.buildings.append(b)

	var n_roads: int = _u32()
	for k in n_roads:
		var r := RoadRecord.new()
		r.id = _str(strings)
		r.road_class = _str(strings)
		r.width = _u16() / 100.0
		_str(strings)  # name: not used by the client yet
		r.points = _points(centre)
		if not _ok:
			return null
		if r.points.size() >= 2:
			c.roads.append(r)

	var n_areas: int = _u32()
	for k in n_areas:
		var a := AreaRecord.new()
		a.id = _str(strings)
		a.kind = _str(strings)
		a.ring = _points(centre)
		if not _ok:
			return null
		if a.ring.size() >= 3:
			c.areas.append(a)

	var n_points: int = _u32()
	for k in n_points:
		var p := MapPoint.new()
		p.kind = _str(strings)
		var x: int = _i16()
		var z: int = _i16()
		p.pos = Vector2(centre.x + x / 100.0, centre.y + z / 100.0)
		p.angle = _u16() / 1000.0
		p.width = _u8() / 10.0
		if not _ok:
			return null
		c.points.append(p)

	if not _ok or _o != _buf.size():
		push_warning("BinaryChunkReader: truncated or trailing data in chunk %s" % c.coord)
		return null
	return c


func _points(centre: Vector2) -> PackedVector2Array:
	var n: int = _u16()
	var out := PackedVector2Array()
	if not _need(n * 4):
		return out
	out.resize(n)
	for k in n:
		var x: int = _buf.decode_s16(_o)
		var z: int = _buf.decode_s16(_o + 2)
		_o += 4
		out[k] = Vector2(centre.x + x / 100.0, centre.y + z / 100.0)
	return out


func _str(strings: PackedStringArray) -> String:
	var i: int = _u32()
	if i < 0 or i >= strings.size():
		_ok = false
		return ""
	return strings[i]


func _need(n: int) -> bool:
	if _o + n > _buf.size():
		_ok = false
	return _ok


func _u8() -> int:
	if not _need(1):
		return 0
	_o += 1
	return _buf.decode_u8(_o - 1)


func _u16() -> int:
	if not _need(2):
		return 0
	_o += 2
	return _buf.decode_u16(_o - 2)


func _i16() -> int:
	if not _need(2):
		return 0
	_o += 2
	return _buf.decode_s16(_o - 2)


func _u32() -> int:
	if not _need(4):
		return 0
	_o += 4
	return _buf.decode_u32(_o - 4)
