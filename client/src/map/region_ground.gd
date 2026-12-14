class_name RegionGround
extends RefCounted
## Feeds the playable region (bbox and mask) to the ground shader, which dims the ground
## outside it like the context tiles (TECHNICAL_ARCHITECTURE.md §13.11).

## Points the ground shader holds (uniform array size in ground_grid.gdshader).
const MAX_MASK_POINTS: int = 32


## Region mask in world (x, z) from the manifest's [code]mask_m[/code]; empty when the
## region has none or it does not fit the shader.
static func mask_from(manifest: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	var raw: Array = manifest.get("mask_m", [])
	if raw.size() > MAX_MASK_POINTS:
		push_warning("RegionGround: mask has %d points, shader takes %d; ground not dimmed by mask" % [raw.size(), MAX_MASK_POINTS])
		return out
	for p: Array in raw:
		out.append(Vector2(float(p[0]), float(p[1])))
	return out


## Sets the region uniforms on [param mat]; no-op without a material or bounds.
static func apply(mat: ShaderMaterial, bounds: Rect2, mask: PackedVector2Array) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("use_region", bounds.has_area())
	mat.set_shader_parameter("region_rect", Vector4(bounds.position.x, bounds.position.y, bounds.end.x, bounds.end.y))
	var pts := PackedVector2Array(mask)
	pts.resize(MAX_MASK_POINTS)
	mat.set_shader_parameter("mask_pts", pts)
	mat.set_shader_parameter("mask_n", mask.size())
