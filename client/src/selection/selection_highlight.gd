class_name SelectionHighlight
extends MeshInstance3D
## Draws a translucent gold shell around the selected building.
##
## The shell is the building's footprint grown by [member grow_m] and extruded
## slightly taller, so it never z-fights with the building itself. It listens to
## the injected [SelectionService] and rebuilds only when the selection changes.

const COLOR := Color(1.0, 0.84, 0.18, 0.72)

@export var selection: SelectionService
## Outward growth of the footprint, metres.
@export var grow_m: float = 0.6
## Extra height above the roof, metres.
@export var lift_m: float = 0.6


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false
	if selection != null:
		selection.selection_changed.connect(show_record)


## Shows the highlight for [param rec], or hides it when null.
func show_record(rec: BuildingRecord) -> void:
	if rec == null:
		visible = false
		mesh = null
		return
	mesh = build_mesh(rec, grow_m, lift_m)
	visible = mesh != null


## Builds the shell mesh for [param rec]. Pure apart from resource creation.
static func build_mesh(rec: BuildingRecord, grow: float, lift: float) -> ArrayMesh:
	var shell := BuildingRecord.new()
	shell.id = rec.id
	shell.category = rec.category
	shell.height = BuildingMeshBuilder.top_height(rec) + lift
	shell.outer = grown_ring(rec.outer, grow)
	if shell.outer.size() < 3:
		return null
	var md := BuildingMeshBuilder.MeshData.new()
	BuildingMeshBuilder.add_prism(md, shell, shell.height)
	if md.vertices.is_empty():
		return null
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = md.vertices
	arrays[Mesh.ARRAY_NORMAL] = md.normals
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(0, _material())
	return am


## Returns [param ring] grown outward by [param grow] metres, keeping the
## pipeline's positive-area winding. Falls back to the input on failure.
static func grown_ring(ring: PackedVector2Array, grow: float) -> PackedVector2Array:
	if grow <= 0.0:
		return ring
	var res: Array[PackedVector2Array] = Geometry2D.offset_polygon(ring, grow, Geometry2D.JOIN_MITER)
	if res.is_empty():
		return ring
	var best: PackedVector2Array = res[0]
	for r in res:
		if absf(PolygonUtils.signed_area(r)) > absf(PolygonUtils.signed_area(best)):
			best = r
	if (PolygonUtils.signed_area(best) > 0.0) != (PolygonUtils.signed_area(ring) > 0.0):
		best.reverse()
	return best


static var _mat: StandardMaterial3D


static func _material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.albedo_color = COLOR
		_mat.cull_mode = BaseMaterial3D.CULL_BACK
		_mat.no_depth_test = false
	return _mat
