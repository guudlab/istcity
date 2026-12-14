class_name ForSaleMarkers
extends Node3D
## Light green tint on the roofs of buildings the server lists as for sale
## (ROADMAP 3.10, Kaan's choice 14 Dec 2026). Driven by the chunk overlay from the
## API, never by the chunk files: map data is not game state. One translucent
## mesh per resident chunk that has for-sale buildings (one extra draw call there).
## Offline or not configured: nothing is drawn.

const COLOR := Color(0.32, 0.86, 0.46, 0.42)
## Height of the tint above the building's top, metres (no z-fighting with flat roofs).
const LIFT_M: float = 0.2

var map_manager: MapManager
var lookup: BackendPropertyLookup

var _meshes: Dictionary = {}  # Vector2i -> MeshInstance3D


func _ready() -> void:
	EventBus.chunk_loaded.connect(_on_chunk_loaded)
	EventBus.chunk_unloaded.connect(_on_chunk_unloaded)


## Number of chunks that currently show markers.
func marked_chunks() -> int:
	return _meshes.size()


func _on_chunk_loaded(coord: Vector2i) -> void:
	if map_manager == null or lookup == null:
		return
	var ids: Variant = await lookup.for_sale_ids(map_manager.region_id, coord)
	if ids == null or (ids as Dictionary).is_empty():
		return
	var records: Variant = map_manager.chunk_records(coord)  # may have unloaded meanwhile
	if records == null or _meshes.has(coord):
		return
	var mesh := build_mesh(records as Array[BuildingRecord], ids as Dictionary)
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.name = "ForSale_%d_%d" % [coord.x, coord.y]
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_meshes[coord] = mi


func _on_chunk_unloaded(coord: Vector2i) -> void:
	var mi: MeshInstance3D = _meshes.get(coord)
	if mi != null:
		mi.queue_free()
		_meshes.erase(coord)


## Flat caps just above the top of every building in [param records] whose id is in
## [param ids]; null when none. Pure apart from resource creation.
static func build_mesh(records: Array[BuildingRecord], ids: Dictionary) -> ArrayMesh:
	var verts := PackedVector3Array()
	for rec in records:
		if not ids.has(rec.id) or rec.outer.size() < 3:
			continue
		var tris: PackedInt32Array = Geometry2D.triangulate_polygon(rec.outer)
		var y: float = BuildingMeshBuilder.top_height(rec) + LIFT_M
		for k in tris:
			var p: Vector2 = rec.outer[k]
			verts.append(Vector3(p.x, y, p.y))
	if verts.is_empty():
		return null
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(0, _material())
	return am


static var _mat: StandardMaterial3D


static func _material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.albedo_color = COLOR
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _mat
