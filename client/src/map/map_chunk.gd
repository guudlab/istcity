class_name MapChunk
extends Node3D
## One resident chunk: merged mesh, collision for selection rays, spatial index.
## Built on the main thread from data prepared by a worker (see MapManager).

var coord := Vector2i.ZERO
var spatial_index := BuildingSpatialIndex.new()
var triangle_count: int = 0


## Creates child nodes from prepared content and mesh data.
func setup(content: ChunkSource.ChunkContent, md: BuildingMeshBuilder.MeshData) -> void:
	coord = content.coord
	name = "Chunk_%s" % ChunkCoord.key(coord)
	spatial_index.build(content.buildings)
	triangle_count = md.triangle_count() + md.road_vertices.size() / 3

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = BuildingMeshBuilder.to_array_mesh(md, MapMaterials.buildings())
	add_child(mi)

	if not md.vertices.is_empty():
		var body := StaticBody3D.new()
		body.name = "Collision"
		body.collision_layer = AppConfig.PHYSICS_LAYER_MAP_BUILDINGS
		body.collision_mask = 0
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(md.vertices)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		add_child(body)
