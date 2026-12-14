extends Node3D
## Composition root: wires services that must know about each other.
## Keep logic out of here; systems stay independent and testable.

@onready var map_manager: MapManager = $World/MapManager
@onready var camera_rig: CameraController = $CameraRig
@onready var property_service: PropertyService = $PropertyService
@onready var ground: MeshInstance3D = $World/Ground


func _ready() -> void:
	# Map facts always come from the chunks; the server adds listings when configured (§14.8).
	property_service.source = MapDerivedPropertySource.new(map_manager)
	_connect_backend()
	map_manager.region_loaded.connect(_on_region_loaded)
	if not map_manager.manifest.is_empty():
		_on_region_loaded(map_manager.manifest)


func _on_region_loaded(manifest: Dictionary) -> void:
	var bounds: Rect2 = map_manager.bounds_xz()
	camera_rig.set_bounds(bounds)
	camera_rig.set_view_bounds(map_manager.view_bounds_xz())
	RegionGround.apply(ground.mesh.surface_get_material(0) as ShaderMaterial, bounds, RegionGround.mask_from(manifest))


## Signs in (anonymously on first launch) and lets the property panel ask the server.
## Without res://backend.json the game stays offline, exactly as in Phase 2.
func _connect_backend() -> void:
	var config := BackendConfig.load_from()
	if not config.is_configured():
		return
	var transport := HttpTransport.new()
	transport.name = "HttpTransport"
	add_child(transport)
	var auth := AuthService.new()
	auth.name = "AuthService"
	auth.config = config
	auth.transport = transport
	add_child(auth)
	var lookup := BackendPropertyLookup.new(ApiClient.new(config, auth, transport))
	property_service.backend = lookup
	var markers := ForSaleMarkers.new()
	markers.name = "ForSaleMarkers"
	markers.map_manager = map_manager
	markers.lookup = lookup
	add_child(markers)
	var sheet := AccountSheet.new()
	sheet.name = "AccountSheet"
	sheet.auth = auth
	$UI.add_child(sheet)
	auth.get_session()  # warm up: sign in now, not on the first tap
