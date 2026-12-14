class_name PropLibrary
extends RefCounted
## Street props (trees, bushes, lamps) from the Kenney CC0 kits, flattened to plain
## triangle arrays with baked vertex colours (TECHNICAL_ARCHITECTURE.md §13.6.2).
##
## Loaded once on the main thread; afterwards read-only, so chunk workers can stamp
## copies into a chunk's merged mesh without touching the scene tree.

## Kit models per prop kind (see client/assets/props/kenney/ and THIRD_PARTY.md).
const MODELS: Dictionary = {
	"tree": [
		"res://assets/props/kenney/tree_default.glb",
		"res://assets/props/kenney/tree_oak.glb",
		"res://assets/props/kenney/tree_fat.glb",
		"res://assets/props/kenney/tree_small.glb",
	],
	"bush": ["res://assets/props/kenney/plant_bush.glb"],
	"lamp": ["res://assets/props/kenney/light-square.glb"],
}
## Size in metres the tallest point of each kind is scaled to (kit units are arbitrary).
const TARGET_HEIGHT: Dictionary = {"tree": 7.0, "bush": 1.2, "lamp": 5.0}
## Kit greens are teal and bark is pale; pull both toward the calmer map palette.
const LEAF_TINT := Color(0.50, 0.70, 0.36)
const LEAF_TINT_WEIGHT: float = 0.7
const BARK_COLOR := Color(0.55, 0.40, 0.30)


## One prop: non-indexed triangles in metres, origin at the base centre.
class PropMesh:
	extends RefCounted
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	## Triangles in this prop.
	func triangle_count() -> int:
		return vertices.size() / 3


## kind -> Array of [PropMesh] variants.
var meshes: Dictionary = {}


## Loads every model in [constant MODELS] that exists. Missing files are skipped,
## so a build without the kit simply shows no props.
static func load_default() -> PropLibrary:
	var lib := PropLibrary.new()
	for kind: String in MODELS:
		var list: Array = []
		for path: String in MODELS[kind]:
			if not ResourceLoader.exists(path):
				continue
			var scene := load(path) as PackedScene
			if scene == null:
				continue
			var pm: PropMesh = from_scene(scene, TARGET_HEIGHT[kind], kind == "tree" or kind == "bush")
			if pm.triangle_count() > 0:
				list.append(pm)
		if not list.is_empty():
			lib.meshes[kind] = list
	return lib


## True when at least one variant of [param kind] is loaded.
func has_kind(kind: String) -> bool:
	return meshes.has(kind)


## Variant of [param kind] picked by [param hash].
func variant(kind: String, hash: int) -> PropMesh:
	var list: Array = meshes[kind]
	return list[absi(hash) % list.size()]


## Flattens every MeshInstance3D under a scene into one [PropMesh], scaled so its
## height is [param height] metres and centred on its base.
static func from_scene(scene: PackedScene, height: float, tint_leaves: bool) -> PropMesh:
	var root: Node = scene.instantiate()
	var pm := PropMesh.new()
	_collect(root, Transform3D.IDENTITY, pm, tint_leaves)
	root.free()
	normalise(pm, height)
	return pm


## Scales [param pm] to [param height] metres and moves its base centre to the origin.
static func normalise(pm: PropMesh, height: float) -> void:
	if pm.vertices.is_empty():
		return
	var lo: Vector3 = pm.vertices[0]
	var hi: Vector3 = lo
	for v in pm.vertices:
		lo = lo.min(v)
		hi = hi.max(v)
	var h: float = hi.y - lo.y
	if h <= 0.0:
		return
	var s: float = height / h
	var base := Vector3((lo.x + hi.x) * 0.5, lo.y, (lo.z + hi.z) * 0.5)
	for i in pm.vertices.size():
		pm.vertices[i] = (pm.vertices[i] - base) * s


static func _collect(node: Node, parent: Transform3D, pm: PropMesh, tint_leaves: bool) -> void:
	var xf: Transform3D = parent
	if node is Node3D:
		xf = parent * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var mat: Material = mi.get_surface_override_material(s)
			if mat == null:
				mat = mesh.surface_get_material(s)
			_append_surface(mesh.surface_get_arrays(s), mat, xf, pm, tint_leaves)
	for child in node.get_children():
		_collect(child, xf, pm, tint_leaves)


static func _append_surface(arrays: Array, mat: Material, xf: Transform3D, pm: PropMesh,
		tint_leaves: bool) -> void:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var albedo := Color(0.6, 0.6, 0.6)
	var image: Image = null
	if mat is BaseMaterial3D:
		var bm := mat as BaseMaterial3D
		albedo = bm.albedo_color
		if bm.albedo_texture != null:
			image = bm.albedo_texture.get_image()
			if image != null and image.is_compressed():
				image.decompress()
	if tint_leaves:
		if albedo.g > albedo.r and albedo.g > albedo.b:
			albedo = albedo.lerp(LEAF_TINT, LEAF_TINT_WEIGHT)
		elif albedo.r > albedo.b:
			albedo = BARK_COLOR
	var basis_n: Basis = xf.basis.inverse().transposed()
	var count: int = idx.size() if not idx.is_empty() else verts.size()
	for k in count:
		var i: int = idx[k] if not idx.is_empty() else k
		pm.vertices.push_back(xf * verts[i])
		pm.normals.push_back((basis_n * norms[i]).normalized() if i < norms.size() else Vector3.UP)
		var c: Color = albedo
		if image != null and i < uvs.size():
			var uv: Vector2 = uvs[i]
			var px := Vector2i(clampi(int(fposmod(uv.x, 1.0) * image.get_width()), 0, image.get_width() - 1),
					clampi(int(fposmod(uv.y, 1.0) * image.get_height()), 0, image.get_height() - 1))
			c = image.get_pixelv(px) * albedo
		c.a = BuildingMeshBuilder.KIND_PLAIN
		pm.colors.push_back(c)
