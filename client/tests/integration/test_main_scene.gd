extends GutTest
## The main scene instantiates with the documented top-level hierarchy.

const MAIN_SCENE: PackedScene = preload("res://scenes/main.tscn")


func test_main_scene_hierarchy() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	for path: String in ["Environment/WorldEnvironment", "Environment/Sun", "World/Ground",
			"CameraRig/Camera3D", "UI/Attribution"]:
		assert_not_null(main.get_node_or_null(path), "missing node: %s" % path)


func test_attribution_visible() -> void:
	var main: Node3D = add_child_autofree(MAIN_SCENE.instantiate())
	var label: Label = main.get_node("UI/Attribution")
	assert_true(label.visible)
	assert_eq(label.text, AppConfig.OSM_ATTRIBUTION)
