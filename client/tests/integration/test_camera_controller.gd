extends GutTest
## CameraController drives the rig nodes from its state.

const MAIN_SCENE: PackedScene = preload("res://scenes/main.tscn")


func test_rig_follows_state() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var rig: CameraController = main.get_node("CameraRig")
	rig.target.focus = Vector2(150, -40)
	rig.target.yaw_deg = 90.0
	rig.target.zoom_m = 200.0
	rig.snap()
	assert_almost_eq(rig.global_position.x, 150.0, 1e-3)
	assert_almost_eq(rig.global_position.z, -40.0, 1e-3)
	assert_almost_eq(rig.camera().size, 200.0, 1e-3)
	assert_almost_eq(rad_to_deg((main.get_node("CameraRig/Yaw") as Node3D).rotation.y), 90.0, 1e-3)


func test_focus_on_aabb_and_recenter() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var rig: CameraController = main.get_node("CameraRig")
	EventBus.camera_focus_requested.emit(AABB(Vector3(140, 0, -60), Vector3(20, 15, 30)))
	assert_almost_eq(rig.target.focus.x, 150.0, 1e-3)
	assert_almost_eq(rig.target.focus.y, -45.0, 1e-3)
	assert_lt(rig.target.zoom_m, AppConfig.CAMERA_DEFAULT_WIDTH_M)
	rig.recenter()
	assert_eq(rig.target.zoom_m, AppConfig.CAMERA_DEFAULT_WIDTH_M)
