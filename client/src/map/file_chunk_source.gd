class_name FileChunkSource
extends ChunkSource
## Reads pipeline output from res://data/map/<region>/: manifest.json + binary chunks/<i>_<j>.bin (§13.2).

var _root: String


func _init(region_id: String, base_dir: String = "res://data/map") -> void:
	_root = base_dir.path_join(region_id)


func load_manifest() -> Dictionary:
	var d: Variant = _read_json(_root.path_join("manifest.json"))
	return d if d is Dictionary else {}


func load_chunk(coord: Vector2i) -> ChunkContent:
	var path: String = _root.path_join("chunks").path_join(ChunkCoord.key(coord) + ".bin")
	if not FileAccess.file_exists(path):
		return null
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	var c: ChunkContent = BinaryChunkReader.decode(bytes)
	if c != null and c.coord != coord:
		push_warning("FileChunkSource: %s holds chunk %s" % [path, c.coord])
		return null
	return c


## Reads lod/<I>_<J>.bin (§13.4); null when the tile file is missing or invalid.
func load_lod_tile(coord: Vector2i) -> LodTileReader.LodTile:
	return _load_tile("lod", coord)


## Reads context/<I>_<J>.bin (§13.11); null when the tile file is missing or invalid.
func load_context_tile(coord: Vector2i) -> LodTileReader.LodTile:
	return _load_tile("context", coord)


func _load_tile(dir: String, coord: Vector2i) -> LodTileReader.LodTile:
	var path: String = _root.path_join(dir).path_join(ChunkCoord.key(coord) + ".bin")
	if not FileAccess.file_exists(path):
		return null
	var t: LodTileReader.LodTile = LodTileReader.decode(FileAccess.get_file_as_bytes(path))
	if t != null and t.coord != coord:
		push_warning("FileChunkSource: %s holds tile %s" % [path, t.coord])
		return null
	return t


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		push_warning("Invalid JSON: %s" % path)
		return null
	return json.data
