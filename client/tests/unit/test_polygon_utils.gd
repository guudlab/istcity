extends GutTest

var square := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])


func test_area_and_centroid() -> void:
	assert_eq(PolygonUtils.signed_area(square), 100.0)
	assert_eq(PolygonUtils.centroid(square), Vector2(5, 5))


func test_point_in_polygon_with_hole() -> void:
	var outer := PackedVector2Array([Vector2(0, 0), Vector2(30, 0), Vector2(30, 30), Vector2(0, 30)])
	var hole := PackedVector2Array([Vector2(10, 10), Vector2(10, 20), Vector2(20, 20), Vector2(20, 10)])
	var holes: Array[PackedVector2Array] = [hole]
	assert_true(PolygonUtils.point_in_polygon(Vector2(5, 5), outer, holes))
	assert_false(PolygonUtils.point_in_polygon(Vector2(15, 15), outer, holes))
	assert_false(PolygonUtils.point_in_polygon(Vector2(35, 5), outer, holes))


func test_bridge_holes_triangulates_with_correct_area() -> void:
	var outer := PackedVector2Array([Vector2(0, 0), Vector2(30, 0), Vector2(30, 30), Vector2(0, 30)])
	var hole := PackedVector2Array([Vector2(10, 10), Vector2(10, 20), Vector2(20, 20), Vector2(20, 10)])
	assert_lt(PolygonUtils.signed_area(hole), 0.0, "fixture hole is negative")
	var holes: Array[PackedVector2Array] = [hole]
	var poly: PackedVector2Array = PolygonUtils.bridge_holes(outer, holes)
	assert_eq(poly.size(), 4 + 4 + 2)
	var idx: PackedInt32Array = Geometry2D.triangulate_polygon(poly)
	assert_false(idx.is_empty(), "bridged polygon triangulates")
	var area: float = 0.0
	for t in range(0, idx.size(), 3):
		var a: Vector2 = poly[idx[t]]
		var b: Vector2 = poly[idx[t + 1]]
		var c: Vector2 = poly[idx[t + 2]]
		area += absf((b - a).cross(c - a)) * 0.5
	assert_almost_eq(area, 900.0 - 100.0, 1e-3)


func test_bounds() -> void:
	assert_eq(PolygonUtils.bounds(square), Rect2(0, 0, 10, 10))
