extends GutTest
## Quality tiers (§13.7): tier → settings, auto-pick thresholds, low-tier geometry.


func test_tiers_step_down_from_high_to_low() -> void:
	var hi := QualitySettings.for_tier(QualitySettings.Tier.HIGH)
	var mid := QualitySettings.for_tier(QualitySettings.Tier.MEDIUM)
	var lo := QualitySettings.for_tier(QualitySettings.Tier.LOW)
	assert_true(hi.shadows and mid.shadows)
	assert_false(lo.shadows)
	assert_gt(hi.shadow_max_distance, mid.shadow_max_distance)
	assert_eq(hi.msaa, Viewport.MSAA_4X)
	assert_eq(mid.msaa, Viewport.MSAA_2X)
	assert_eq(lo.msaa, Viewport.MSAA_DISABLED)
	assert_eq(hi.render_scale, 1.0)
	assert_lt(lo.render_scale, mid.render_scale)
	assert_true(mid.props and mid.rooftop_details and mid.facade_detail)
	assert_false(lo.props or lo.rooftop_details or lo.facade_detail, "props and details go first")
	assert_true(hi.context_tiles and mid.context_tiles)
	assert_false(lo.context_tiles, "context districts (§13.11) are off on low")
	assert_lt(lo.near_radius_max_m, hi.near_radius_max_m)
	assert_eq(hi.near_radius_max_m, AppConfig.NEAR_RADIUS_MAX_M)


func _samples(ms: float, n: int = 60) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	for k in n:
		a.append(ms)
	return a


func test_auto_pick_thresholds() -> void:
	assert_eq(QualitySettings.auto_pick(_samples(4.0)), QualitySettings.Tier.HIGH)
	assert_eq(QualitySettings.auto_pick(_samples(QualitySettings.HIGH_MAX_MS)), QualitySettings.Tier.HIGH)
	assert_eq(QualitySettings.auto_pick(_samples(10.0)), QualitySettings.Tier.MEDIUM)
	assert_eq(QualitySettings.auto_pick(_samples(QualitySettings.MEDIUM_MAX_MS)), QualitySettings.Tier.MEDIUM)
	assert_eq(QualitySettings.auto_pick(_samples(20.0)), QualitySettings.Tier.LOW)
	assert_eq(QualitySettings.auto_pick(_samples(4.0, 5)), QualitySettings.Tier.MEDIUM, "too few samples")


func test_auto_pick_uses_the_median_so_hitches_do_not_count() -> void:
	var a := _samples(5.0, 50)
	for k in 10:
		a.append(80.0)
	assert_eq(QualitySettings.auto_pick(a), QualitySettings.Tier.HIGH)


func test_keys_and_labels() -> void:
	for t: int in [QualitySettings.Tier.LOW, QualitySettings.Tier.MEDIUM, QualitySettings.Tier.HIGH]:
		assert_eq(QualitySettings.tier_from_key(QualitySettings.tier_key(t)), t)
	assert_eq(QualitySettings.tier_from_key("auto"), -1)
	assert_eq(QualitySettings.tier_label(QualitySettings.Tier.HIGH), "Yüksek")


func test_low_tier_geometry_has_no_rooftop_details_or_awnings() -> void:
	var shop := BuildingRecord.from_dict({"id": "w7", "cat": "retail", "h": 12,
		"outer": [[0, 0], [20, 0], [20, 15], [0, 15]]})
	var full := BuildingMeshBuilder.build([shop] as Array[BuildingRecord], [] as Array[RoadRecord])
	var bare := BuildingMeshBuilder.build([shop] as Array[BuildingRecord], [] as Array[RoadRecord],
			[] as Array[AreaRecord], [] as Array[MapPoint], null, false)
	assert_lt(bare.triangle_count(), full.triangle_count())
	for i in range(0, bare.vertices.size(), 3):
		assert_false(is_equal_approx(bare.colors[i].a, BuildingMeshBuilder.KIND_AWNING), "no awnings")
