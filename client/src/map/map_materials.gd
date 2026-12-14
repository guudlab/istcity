class_name MapMaterials
extends RefCounted
## Shared materials for map geometry (one material for all chunks keeps batching cheap).

static var _buildings: StandardMaterial3D


## Vertex-coloured, matte material used for buildings and roads.
static func buildings() -> StandardMaterial3D:
	if _buildings == null:
		_buildings = StandardMaterial3D.new()
		_buildings.vertex_color_use_as_albedo = true
		_buildings.roughness = 0.95
		# Palette colours are multiplied down so lit roofs match the ground's brightness
		# under the scene's sun + ambient (tuned from renders; see docs/RENDERING_NOTES.md).
		_buildings.albedo_color = Color(0.5, 0.5, 0.5)
		_buildings.metallic_specular = 0.2
	return _buildings
