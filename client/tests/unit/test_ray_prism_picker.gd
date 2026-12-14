extends GutTest
## RayPrismPicker, GridWalk and BuildingSpatialIndex.raycast (§13.3).


func _box(id: String, x0: float, z0: float, x1: float, z1: float, h: float,
		holes: Array = []) -> BuildingRecord:
	return BuildingRecord.from_dict({"id": id, "h": h,
		"outer": [[x0, z0], [x1, z0], [x1, z1], [x0, z1]], "holes": holes})


func test_vertical_ray_hits_roof() -> void:
	var b := _box("a", 0, 0, 10, 10, 20)
	var t: float = RayPrismPicker.intersect(Vector3(5, 100, 5), Vector3.DOWN, b)
	assert_almost_eq(t, 80.0, 1e-4)


func test_vertical_ray_misses_outside_and_in_hole() -> void:
	var b := _box("a", 0, 0, 30, 30, 10, [[[10, 10], [10, 20], [20, 20], [20, 10]]])
	assert_eq(RayPrismPicker.intersect(Vector3(40, 100, 5), Vector3.DOWN, b), INF)
	assert_eq(RayPrismPicker.intersect(Vector3(15, 100, 15), Vector3.DOWN, b), INF)


func test_slanted_ray_hits_wall_before_roof_footprint() -> void:
	# Ray going +x and down hits the x = 0 wall at height 5 of a 10 m box.
	var b := _box("a", 0, 0, 10, 10, 10)
	var dir := Vector3(1, -1, 0)
	var t: float = RayPrismPicker.intersect(Vector3(-20, 25, 5), dir, b)
	assert_almost_eq(t, 20.0, 1e-4)
	var p: Vector3 = Vector3(-20, 25, 5) + dir * t
	assert_almost_eq(p.x, 0.0, 1e-4)
	assert_almost_eq(p.y, 5.0, 1e-4)


func test_ray_passing_over_low_building() -> void:
	var b := _box("a", 0, 0, 10, 10, 3)
	# At x in [0, 10] this ray is between y = 15 and y = 5: above the 3 m roof.
	assert_eq(RayPrismPicker.intersect(Vector3(-20, 35, 5), Vector3(1, -1, 0), b), INF)


func test_ray_hits_inner_courtyard_wall() -> void:
	var b := _box("a", 0, 0, 30, 30, 10, [[[10, 10], [10, 20], [20, 20], [20, 10]]])
	# Enters the courtyard from above, then hits the far courtyard wall at x = 20.
	var origin := Vector3(12, 10, 15)
	var t: float = RayPrismPicker.intersect(origin, Vector3(1, -0.1, 0), b)
	assert_almost_eq(t, 8.0, 1e-4)


func test_grid_walk_cells() -> void:
	assert_eq(GridWalk.cells(Vector2(1, 1), Vector2(2, 2), 25.0), [Vector2i(0, 0)] as Array[Vector2i])
	var c: Array[Vector2i] = GridWalk.cells(Vector2(5, 5), Vector2(70, 5), 25.0)
	assert_eq(c, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)] as Array[Vector2i])
	var neg: Array[Vector2i] = GridWalk.cells(Vector2(-1, -1), Vector2(-60, -30), 25.0)
	assert_eq(neg[0], Vector2i(-1, -1))
	assert_eq(neg[-1], Vector2i(-3, -2))
	# 4-connected: consecutive cells differ by one step.
	for k in range(1, neg.size()):
		var d: Vector2i = neg[k] - neg[k - 1]
		assert_eq(absi(d.x) + absi(d.y), 1)


func test_index_raycast_picks_tall_building_in_front() -> void:
	# Camera looks along +x and down; a tall building in front hides a short one behind.
	var tall := _box("tall", 0, 0, 10, 10, 60)
	var short := _box("short", 30, 0, 40, 10, 8)
	var idx := BuildingSpatialIndex.new()
	idx.build([short, tall] as Array[BuildingRecord])
	var dir := Vector3(1, -0.5, 0)
	var hit: Dictionary = idx.raycast(Vector3(-50, 55, 5), dir)
	assert_eq(hit["record"].id, "tall")
	# A steeper ray passes 5 m over the tall roof and lands on the short roof at x = 38.5.
	hit = idx.raycast(Vector3(-50, 185, 5), Vector3(1, -2, 0))
	assert_false(hit.is_empty())
	assert_eq(hit["record"].id, "short")
	assert_almost_eq(float(hit["t"]), 88.5, 1e-3)


func test_index_raycast_misses_empty_ground() -> void:
	var idx := BuildingSpatialIndex.new()
	idx.build([_box("a", 0, 0, 10, 10, 10)] as Array[BuildingRecord])
	assert_true(idx.raycast(Vector3(500, 100, 500), Vector3.DOWN).is_empty())
	assert_true(BuildingSpatialIndex.new().raycast(Vector3(5, 100, 5), Vector3.DOWN).is_empty())


func test_index_aabb_covers_heights() -> void:
	var idx := BuildingSpatialIndex.new()
	idx.build([_box("a", 0, 0, 10, 10, 10), _box("b", 50, -20, 60, 0, 35)] as Array[BuildingRecord])
	assert_almost_eq(idx.aabb.position.x, 0.0, 1e-4)
	assert_almost_eq(idx.aabb.position.z, -20.0, 1e-4)
	assert_almost_eq(idx.aabb.end.x, 60.0, 1e-4)
	assert_almost_eq(idx.aabb.end.y, 35.0, 1e-4)
