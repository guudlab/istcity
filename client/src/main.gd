extends Node3D
## Composition root: wires services that must know about each other.
## Keep logic out of here; systems stay independent and testable.

@onready var map_manager: MapManager = $World/MapManager
@onready var camera_rig: CameraController = $CameraRig


func _ready() -> void:
	map_manager.region_loaded.connect(_on_region_loaded)
	if not map_manager.manifest.is_empty():
		_on_region_loaded(map_manager.manifest)


func _on_region_loaded(_manifest: Dictionary) -> void:
	camera_rig.set_bounds(map_manager.bounds_xz())
