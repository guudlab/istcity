extends GutTest
## SelectionHighlight pure helpers: grown footprint and shell mesh.

func _square(s: float) -> PackedVector2Array:
	# Positive shoelace area in (x, z), matching the pipeline's outer rings.
	return PackedVector2Array([Vector2(0, 0), Vector2(s, 0), Vector2(s, s), Vector2(0, s)])


func test_grown_ring_is_larger_and_keeps_winding() -> void:
	var ring := _square(10.0)
	var g: PackedVector2Array = SelectionHighlight.grown_ring(ring, 1.0)
	assert_almost_eq(PolygonUtils.signed_area(g), 144.0, 0.5)
	assert_eq(signf(PolygonUtils.signed_area(g)), signf(PolygonUtils.signed_area(ring)))
	assert_true(PolygonUtils.point_in_ring(Vector2(-0.5, 5), g))


func test_grown_ring_zero_returns_input() -> void:
	var ring := _square(5.0)
	assert_eq(SelectionHighlight.grown_ring(ring, 0.0), ring)


func test_build_mesh_is_taller_than_building() -> void:
	var rec := BuildingRecord.new()
	rec.id = "w1"
	rec.height = 12.0
	rec.outer = _square(10.0)
	var m: ArrayMesh = SelectionHighlight.build_mesh(rec, 0.5, 0.6)
	assert_not_null(m)
	var aabb: AABB = m.get_aabb()
	# Covers the roof (ridge or parapet) plus the 0.6 m lift.
	assert_almost_eq(aabb.end.y, BuildingMeshBuilder.top_height(rec) + 0.6, 0.01)
	assert_gt(aabb.end.y, 12.6)
	assert_lt(aabb.position.x, -0.4)


func test_build_mesh_rejects_degenerate() -> void:
	var rec := BuildingRecord.new()
	rec.outer = PackedVector2Array([Vector2.ZERO, Vector2(1, 0)])
	assert_null(SelectionHighlight.build_mesh(rec, 0.0, 0.5))
