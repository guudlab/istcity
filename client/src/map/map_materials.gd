class_name MapMaterials
extends RefCounted
## Shared materials for map geometry (one material for all chunks keeps batching cheap).

const BUILDINGS_SHADER: Shader = preload("res://src/map/shaders/buildings.gdshader")

static var _buildings: ShaderMaterial


## Stylised building + road material (§13.6.1): vertex colours, facade windows,
## awning stripes and solar panels drawn in the shader, no textures.
static func buildings() -> ShaderMaterial:
	if _buildings == null:
		_buildings = ShaderMaterial.new()
		_buildings.shader = BUILDINGS_SHADER
		# Palette colours are multiplied down so lit roofs match the ground's brightness
		# under the scene's sun + ambient (see docs/RENDERING_NOTES.md).
		_buildings.set_shader_parameter("albedo_scale", 0.5)
	return _buildings
