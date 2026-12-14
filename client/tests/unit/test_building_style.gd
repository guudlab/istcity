extends GutTest
## OrientedBox, BuildingStyle, RoofBuilder and RooftopDetails (§13.6.1).


func _rec(outer: Array, h: float = 9.0, cat: String = "residential", id: String = "w1", holes: Array = []) -> BuildingRecord:
	return BuildingRecord.from_dict({"id": id, "cat": cat, "h": h, "outer": outer, "holes": holes})


func test_oriented_box_of_rotated_rectangle() -> void:
	# 20 × 8 rectangle rotated by 30°.
	var ring := PackedVector2Array()
	var rot := Transform2D(deg_to_rad(30.0), Vector2(100, -50))
	for p in [Vector2(-10, -4), Vector2(10, -4), Vector2(10, 4), Vector2(-10, 4)]:
		ring.append(rot * p)
	var box: OrientedBox = OrientedBox.of(ring)
	assert_almost_eq(box.half_long, 10.0, 1e-3)
	assert_almost_eq(box.half_short, 4.0, 1e-3)
	assert_almost_eq(box.area(), 160.0, 0.05)
	assert_almost_eq(box.center.distance_to(Vector2(100, -50)), 0.0, 1e-3)
	assert_almost_eq(absf(box.axis.dot(Vector2.RIGHT.rotated(deg_to_rad(30.0)))), 1.0, 1e-4)
	for k in 4:
		var c: Vector2 = box.corner(k)
		var nearest: float = INF
		for p in ring:
			nearest = minf(nearest, p.distance_to(c))
		assert_almost_eq(nearest, 0.0, 1e-3, "corner %d matches the rectangle" % k)


func test_oriented_box_of_l_shape_contains_it() -> void:
	var ring := PackedVector2Array([Vector2(0, 0), Vector2(20, 0), Vector2(20, 5), Vector2(5, 5), Vector2(5, 15), Vector2(0, 15)])
	var box: OrientedBox = OrientedBox.of(ring)
	assert_almost_eq(box.area(), 300.0, 1e-3)
	assert_almost_eq(box.half_long, 10.0, 1e-3)


func test_fnv1a_matches_pipeline() -> void:
	# Same values as tools/osm-pipeline/test/classify.test.ts.
	assert_eq(BuildingStyle.fnv1a(""), 0x811c9dc5)
	assert_eq(BuildingStyle.fnv1a("a"), 0xe40c292c)


func test_style_is_deterministic() -> void:
	var r := _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 9.0, "residential", "w123")
	var a: BuildingStyle = BuildingStyle.of(r, OrientedBox.of(r.outer))
	var b: BuildingStyle = BuildingStyle.of(r, OrientedBox.of(r.outer))
	assert_eq(a.facade, b.facade)
	assert_eq(a.roof, b.roof)
	assert_eq(a.roof_kind, b.roof_kind)
	assert_eq(a.rand, b.rand)


func test_palette_spread() -> void:
	var seen := {}
	for k in 200:
		var r := _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 9.0, "other", "w%d" % k)
		seen[BuildingStyle.of(r, OrientedBox.of(r.outer)).facade] = true
	var distinct := {}
	for c in BuildingStyle.FACADE_PALETTE:
		distinct[c] = true
	assert_eq(seen.size(), distinct.size(), "every palette colour is used")


func test_roof_rules() -> void:
	var small := _rec([[0, 0], [12, 0], [12, 8], [0, 8]])
	var box: OrientedBox = OrientedBox.of(small.outer)
	assert_eq(BuildingStyle.roof_for(small, box, 0), BuildingStyle.Roof.FLAT, "hash bucket 0 stays flat")
	assert_eq(BuildingStyle.roof_for(small, box, 1 << 12), BuildingStyle.Roof.GABLE)
	assert_eq(BuildingStyle.roof_for(small, box, 3 << 12), BuildingStyle.Roof.HIP)
	var hips: int = 0
	for k in 8:
		if BuildingStyle.roof_for(small, box, k << 12) == BuildingStyle.Roof.HIP:
			hips += 1
	assert_eq(hips, 5, "hip roofs dominate, like the mockup")
	var tall := _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 25.0)
	assert_eq(BuildingStyle.roof_for(_rec([[0, 0], [12, 0], [12, 8], [0, 8]], 20.0), box, 2 << 12), BuildingStyle.Roof.GABLE, "20 m still tiled")
	assert_eq(BuildingStyle.roof_for(tall, box, 2 << 12), BuildingStyle.Roof.FLAT, "too tall")
	var big := _rec([[0, 0], [40, 0], [40, 30], [0, 30]])
	assert_eq(BuildingStyle.roof_for(big, OrientedBox.of(big.outer), 2 << 12), BuildingStyle.Roof.FLAT, "too large")
	var ell := _rec([[0, 0], [20, 0], [20, 5], [5, 5], [5, 15], [0, 15]])
	assert_eq(BuildingStyle.roof_for(ell, OrientedBox.of(ell.outer), 2 << 12), BuildingStyle.Roof.FLAT, "not rectangular")
	var mosque := _rec([[0, 0], [12, 0], [12, 8], [0, 8]], 9.0, "religious")
	assert_eq(BuildingStyle.roof_for(mosque, box, 2 << 12), BuildingStyle.Roof.FLAT, "category")


func test_gable_and_hip_geometry() -> void:
	var r := _rec([[0, 0], [12, 0], [12, 8], [0, 8]])
	var box: OrientedBox = OrientedBox.of(r.outer)
	var ridge: float = RoofBuilder.ridge_height(box)
	assert_almost_eq(ridge, 2.4, 1e-4, "60 % of the 4 m half width")
	for hip: bool in [false, true]:
		var md := BuildingMeshBuilder.MeshData.new()
		RoofBuilder.add_pitched(md, box, 9.0, ridge, hip, Color.RED, Color.WHITE)
		assert_eq(md.triangle_count(), 6)
		var top: float = 0.0
		for v in md.vertices:
			top = maxf(top, v.y)
			assert_between(v.y, 9.0 - 1e-4, 9.0 + ridge + 1e-4)
		assert_almost_eq(top, 9.0 + ridge, 1e-4)
		for i in range(0, md.vertices.size(), 3):
			var a: Vector3 = md.vertices[i]
			var g: Vector3 = (md.vertices[i + 1] - a).cross(md.vertices[i + 2] - a)
			assert_lt(g.dot(md.normals[i]), 0.0, "front face")
			if hip:
				assert_gt(md.normals[i].y, 0.0, "hip faces all slope up")


func test_ridge_height_clamped() -> void:
	var tiny := OrientedBox.new()
	tiny.half_short = 0.5
	tiny.half_long = 2.0
	assert_eq(RoofBuilder.ridge_height(tiny), BuildingMeshBuilder.RIDGE_MIN)
	var wide := OrientedBox.new()
	wide.half_short = 20.0
	wide.half_long = 30.0
	assert_eq(RoofBuilder.ridge_height(wide), BuildingMeshBuilder.RIDGE_MAX)


func test_flat_roof_props_stay_inside_and_are_deterministic() -> void:
	var r := _rec([[0, 0], [30, 0], [30, 20], [0, 20]], 15.0, "office", "w77")
	var box: OrientedBox = OrientedBox.of(r.outer)
	var style: BuildingStyle = BuildingStyle.of(r, box)
	var md := BuildingMeshBuilder.MeshData.new()
	RooftopDetails.add_flat(md, r, box, 15.0, style)
	assert_gt(md.triangle_count(), 0)
	for v in md.vertices:
		assert_true(PolygonUtils.point_in_ring(Vector2(v.x, v.z), r.outer), "prop vertex inside the footprint")
		assert_between(v.y, 14.7, 16.5)
	var again := BuildingMeshBuilder.MeshData.new()
	RooftopDetails.add_flat(again, r, box, 15.0, style)
	assert_eq(again.vertices, md.vertices)


func test_props_scale_with_roof_area() -> void:
	var small := _rec([[0, 0], [12, 0], [12, 12], [0, 12]], 15.0, "office")
	var md := BuildingMeshBuilder.MeshData.new()
	RooftopDetails.add_flat(md, small, OrientedBox.of(small.outer), 15.0, BuildingStyle.of(small, null))
	assert_eq(md.triangle_count(), 0, "under 150 m²: no props")


func test_chimney_on_pitched_roof() -> void:
	var r := _rec([[0, 0], [12, 0], [12, 8], [0, 8]])
	var box: OrientedBox = OrientedBox.of(r.outer)
	var md := BuildingMeshBuilder.MeshData.new()
	RooftopDetails.add_pitched(md, box, 9.0, 2.4, BuildingStyle.of(r, box))
	assert_eq(md.triangle_count(), 10, "box without bottom")
	var top: float = 0.0
	for v in md.vertices:
		top = maxf(top, v.y)
		assert_true(PolygonUtils.point_in_ring(Vector2(v.x, v.z), r.outer))
	assert_gt(top, 9.0 + 0.8)
