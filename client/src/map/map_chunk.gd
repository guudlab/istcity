class_name MapChunk
extends Node3D
## One resident chunk: merged mesh and the spatial index used for picking.
## No physics collision: selection rays are tested analytically (§13.3).
## Built on the main thread from data prepared by a worker (see MapManager).

var coord := Vector2i.ZERO
var spatial_index := BuildingSpatialIndex.new()
var triangle_count: int = 0


## Creates child nodes from prepared content and mesh data. [param index] may be
## prebuilt on the worker; when null it is built here.
func setup(content: ChunkSource.ChunkContent, md: BuildingMeshBuilder.MeshData,
		index: BuildingSpatialIndex = null) -> void:
	coord = content.coord
	name = "Chunk_%s" % ChunkCoord.key(coord)
	if index != null:
		spatial_index = index
	else:
		spatial_index.build(content.buildings)
	triangle_count = md.triangle_count() + md.road_vertices.size() / 3

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = BuildingMeshBuilder.to_array_mesh(md, MapMaterials.buildings())
	add_child(mi)


## Turns shadow casting of the chunk mesh on or off (quality tier, §13.7).
func set_cast_shadows(on: bool) -> void:
	var mi := get_node_or_null("Mesh") as MeshInstance3D
	if mi != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
