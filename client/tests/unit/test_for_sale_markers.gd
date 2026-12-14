extends GutTest
## For-sale roof tint (ROADMAP 3.10): overlay filtering and mesh building.


func _rec(id: String, h: float) -> BuildingRecord:
	var r := BuildingRecord.new()
	r.id = id
	r.height = h
	r.form = "block"  # top height = height, no roof maths
	r.outer = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	return r


func test_for_sale_of_keeps_only_for_sale() -> void:
	var items := {
		"w1": {"property_id": "a", "listing": "for_sale"},
		"w2": {"property_id": "b", "listing": "landmark"},
		"w3": {"property_id": "c", "listing": "zone_closed"},
		"w4": "garbage",
	}
	var ids: Dictionary = BackendPropertyLookup.for_sale_of(items)
	assert_eq(ids.keys(), ["w1"])


func test_build_mesh_caps_only_listed_buildings_above_their_top() -> void:
	var recs: Array[BuildingRecord] = [_rec("w1", 12.0), _rec("w2", 20.0)]
	var mesh: ArrayMesh = ForSaleMarkers.build_mesh(recs, {"w1": true})
	assert_not_null(mesh)
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_eq(verts.size(), 6, "one quad = two triangles")
	for v in verts:
		assert_almost_eq(v.y, 12.0 + ForSaleMarkers.LIFT_M, 0.001)


func test_build_mesh_null_when_nothing_for_sale() -> void:
	var recs: Array[BuildingRecord] = [_rec("w1", 12.0)]
	assert_null(ForSaleMarkers.build_mesh(recs, {}))


func test_without_backend_draws_nothing() -> void:
	var m := ForSaleMarkers.new()
	add_child_autofree(m)
	EventBus.chunk_loaded.emit(Vector2i(1, 1))
	assert_eq(m.marked_chunks(), 0)
