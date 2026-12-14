extends Node3D
## Composition root: wires services that must know about each other.
## Keep logic out of here; systems stay independent and testable.

@onready var map_manager: MapManager = $World/MapManager
@onready var camera_rig: CameraController = $CameraRig
@onready var property_service: PropertyService = $PropertyService
@onready var ground: MeshInstance3D = $World/Ground


func _ready() -> void:
	# Phase 1: read-only facts from map data. A backend source replaces this later.
	property_service.source = MapDerivedPropertySource.new(map_manager)
	map_manager.region_loaded.connect(_on_region_loaded)
	if not map_manager.manifest.is_empty():
		_on_region_loaded(map_manager.manifest)


func _on_region_loaded(manifest: Dictionary) -> void:
	var bounds: Rect2 = map_manager.bounds_xz()
	camera_rig.set_bounds(bounds)
	camera_rig.set_view_bounds(map_manager.view_bounds_xz())
	RegionGround.apply(ground.mesh.surface_get_material(0) as ShaderMaterial, bounds, RegionGround.mask_from(manifest))
