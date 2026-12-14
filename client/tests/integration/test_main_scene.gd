extends GutTest
## The main scene instantiates with the documented top-level hierarchy.

const MAIN_SCENE: PackedScene = preload("res://scenes/main.tscn")


func test_main_scene_hierarchy() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	for path: String in ["Environment/WorldEnvironment", "Environment/Sun", "World/Ground",
			"CameraRig/Yaw/Pitch/Camera3D", "UI/Attribution", "UI/BuildInfo",
			"Input/DesktopCameraInput", "Input/TouchCameraInput", "World/MapManager"]:
		assert_not_null(main.get_node_or_null(path), "missing node: %s" % path)


func test_attribution_visible() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var label: Label = main.get_node("UI/Attribution")
	assert_true(label.visible)
	assert_string_contains(label.text, AppConfig.OSM_ATTRIBUTION)


func test_default_camera_is_isometric() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var yaw: Node3D = main.get_node("CameraRig/Yaw")
	var pitch: Node3D = main.get_node("CameraRig/Yaw/Pitch")
	var cam: Camera3D = main.get_node("CameraRig/Yaw/Pitch/Camera3D")
	assert_eq(cam.projection, Camera3D.PROJECTION_ORTHOGONAL)
	assert_almost_eq(rad_to_deg(yaw.rotation.y), AppConfig.CAMERA_DEFAULT_YAW_DEG, 0.01)
	assert_almost_eq(rad_to_deg(-pitch.rotation.x), AppConfig.CAMERA_DEFAULT_PITCH_DEG, 0.01)
	assert_almost_eq(cam.size, AppConfig.CAMERA_DEFAULT_WIDTH_M, 0.01)
	assert_eq(cam.keep_aspect, Camera3D.KEEP_WIDTH, "portrait: zoom is visible width")
	assert_almost_eq(cam.position.z, AppConfig.CAMERA_DISTANCE_M, 0.01)
	# Camera looks down at the ground, toward the rig origin.
	var fwd: Vector3 = -cam.global_transform.basis.z
	assert_lt(fwd.y, -0.4)
	assert_almost_eq(fwd.y, -sin(deg_to_rad(AppConfig.CAMERA_DEFAULT_PITCH_DEG)), 0.001)


func test_labels_are_readable() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	for path: String in ["UI/Attribution", "UI/BuildInfo"]:
		var l: Label = main.get_node(path)
		var c: Color = l.get_theme_color("font_color")
		assert_lt(c.get_luminance(), 0.5, "%s text must be dark on the light map" % path)


func test_portrait_project_settings() -> void:
	var w: int = ProjectSettings.get_setting("display/window/size/viewport_width")
	var h: int = ProjectSettings.get_setting("display/window/size/viewport_height")
	assert_gt(h, w, "portrait viewport")
	assert_eq(ProjectSettings.get_setting("display/window/handheld/orientation"), 1, "portrait orientation")


func test_camera_bounds_follow_region() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var rig: CameraController = main.get_node("CameraRig")
	var mm: MapManager = main.get_node("World/MapManager")
	assert_true(rig.target.bounds.has_area())
	assert_eq(rig.target.bounds, mm.bounds_xz())


func test_far_view_tap_zooms_in_instead_of_selecting() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var rig: CameraController = main.get_node("CameraRig")
	var mm: MapManager = main.get_node("World/MapManager")
	var sel: SelectionService = main.get_node("Input/SelectionService")
	rig.target.zoom_m = 4000.0
	rig.snap()
	var cam: Camera3D = main.get_node("CameraRig/Yaw/Pitch/Camera3D")
	assert_almost_eq(cam.position.z, CameraState.camera_distance_for(4000.0), 0.01, "camera backs off when zoomed out")
	assert_true(mm.is_far_view())
	watch_signals(EventBus)
	assert_null(sel.select_at_screen(Vector2(360, 640)))
	assert_signal_emitted(EventBus, "camera_focus_requested")
	assert_almost_eq(rig.target.zoom_m, AppConfig.CAMERA_DEFAULT_WIDTH_M, 1.0, "framed at the default zoom")
