class_name MapMaterials
extends RefCounted
## Shared materials for map geometry (one material for all chunks keeps batching cheap).

const BUILDINGS_SHADER: Shader = preload("res://src/map/shaders/buildings.gdshader")
const LOD_SHADER: Shader = preload("res://src/map/shaders/lod_tiles.gdshader")

static var _buildings: ShaderMaterial
static var _context: ShaderMaterial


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


## New material for one far LOD tile (§13.4). One per tile because each tile has its
## own [code]hide_mask[/code] (≤ 40 tiles, so this costs no extra draw calls).
static func lod_tile() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LOD_SHADER
	m.set_shader_parameter("albedo_scale", 0.5)
	return m


## Shared material for context tiles (§13.11): the far-tile shader, greyed and darkened so
## the districts around the region read as "not playable yet". Context tiles hide nothing,
## so one material serves them all.
static func context_tile() -> ShaderMaterial:
	if _context == null:
		_context = ShaderMaterial.new()
		_context.shader = LOD_SHADER
		_context.set_shader_parameter("albedo_scale", 0.5)
		_context.set_shader_parameter("dim", 1.0)
	return _context
