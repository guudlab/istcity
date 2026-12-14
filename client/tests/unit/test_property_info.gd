extends GutTest
## PropertyInfo built from map records: facts only, ownership unavailable.

func _rec() -> BuildingRecord:
	var r := BuildingRecord.new()
	r.id = "w42"
	r.category = "commercial"
	r.height = 17.2
	r.levels = 5
	r.outer = PackedVector2Array([Vector2(0, 0), Vector2(20, 0), Vector2(20, 10), Vector2(0, 10)])
	return r


func test_from_building_copies_facts() -> void:
	var p := PropertyInfo.from_building(_rec())
	assert_eq(p.building_id, "w42")
	assert_eq(p.levels, 5)
	assert_almost_eq(p.footprint_m2, 200.0, 0.01)
	assert_almost_eq(p.height_m, 17.2, 0.001)
	assert_eq(p.bounds.position, Vector3(0, 0, 0))
	assert_eq(p.bounds.size, Vector3(20, 17.2, 10))
	assert_string_contains(p.source_label, "OpenStreetMap")


func test_ownership_is_never_invented() -> void:
	var p := PropertyInfo.from_building(_rec())
	assert_false(p.ownership_available)
	assert_eq(p.property_id, "")


func test_title_prefers_name_then_address_then_category() -> void:
	var r := _rec()
	assert_eq(PropertyInfo.from_building(r).title(), "Ticari bina w42")
	r.address = "Divanyolu Cd. 14"
	assert_eq(PropertyInfo.from_building(r).title(), "Divanyolu Cd. 14")
	r.display_name = "Sur Kahvesi"
	assert_eq(PropertyInfo.from_building(r).title(), "Sur Kahvesi")


func test_subtitle() -> void:
	var r := _rec()
	assert_eq(PropertyInfo.from_building(r).subtitle(), "Ticari bina • 5 kat • 200 m²")
	r.levels = -1
	r.display_name = "Sur Kahvesi"
	r.address = "Divanyolu Cd. 14"
	assert_eq(PropertyInfo.from_building(r).subtitle(), "Ticari bina • 200 m² • Divanyolu Cd. 14")


func test_unknown_category_label() -> void:
	var r := _rec()
	r.category = "spaceport"
	assert_eq(PropertyInfo.from_building(r).category_label(), "Bina")
