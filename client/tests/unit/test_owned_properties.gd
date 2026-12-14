extends GutTest
## Phase 4 ownership on the map and the "Mülklerim" card (architecture §15.7).


func _rec(id: String) -> BuildingRecord:
	var r := BuildingRecord.new()
	r.id = id
	r.height = 9.0
	r.form = "block"
	r.outer = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	return r


func test_sets_of_splits_for_sale_mine_and_others() -> void:
	var sets: Dictionary = BackendPropertyLookup.sets_of({
		"w1": {"listing": "for_sale"},
		"w2": {"listing": "owned", "mine": true},
		"w3": {"listing": "owned", "mine": false},
		"w4": {"listing": "landmark"},
		"w5": "garbage",
	})
	assert_eq((sets["for_sale"] as Dictionary).keys(), ["w1"])
	assert_eq((sets["mine"] as Dictionary).keys(), ["w2"])
	assert_eq((sets["others"] as Dictionary).keys(), ["w3"])


func test_marker_mesh_has_one_surface_per_colour_present() -> void:
	var recs: Array[BuildingRecord] = [_rec("w1"), _rec("w2"), _rec("w3")]
	var all := ForSaleMarkers.build_marker_mesh(recs, {"for_sale": {"w1": true}, "mine": {"w2": true}, "others": {"w3": true}})
	assert_eq(all.get_surface_count(), 3)
	assert_eq((all.surface_get_material(1) as StandardMaterial3D).albedo_color, ForSaleMarkers.MINE_COLOR)
	assert_eq((all.surface_get_material(2) as StandardMaterial3D).albedo_color, ForSaleMarkers.OTHERS_COLOR)
	var mine_only := ForSaleMarkers.build_marker_mesh(recs, {"for_sale": {}, "mine": {"w2": true}, "others": {}})
	assert_eq(mine_only.get_surface_count(), 1)
	assert_eq((mine_only.surface_get_material(0) as StandardMaterial3D).albedo_color, ForSaleMarkers.MINE_COLOR)
	assert_null(ForSaleMarkers.build_marker_mesh(recs, {"for_sale": {}, "mine": {}, "others": {}}))
	assert_null(ForSaleMarkers.build_marker_mesh(recs, {"mine": {"w9": true}}), "ids not in the chunk draw nothing")


func test_sheet_texts() -> void:
	assert_eq(OwnedPropertiesSheet.summary_text([]), "Henüz binan yok. Haritada sarı çerçeveli bir binaya dokun.")
	var list: Array = [{"building_id": "w1", "income_per_hour": 102, "pending": 340}, {"building_id": "w2", "income_per_hour": 1938, "pending": 0}]
	assert_eq(OwnedPropertiesSheet.summary_text(list), "2 bina · saatte 2.040 Akçe")
	assert_eq(OwnedPropertiesSheet.row_text(list[0]), "w1 · saatte 102 · birikmiş 340 Akçe")
	assert_eq(OwnedPropertiesSheet.row_text({"building_id": null, "income_per_hour": 5, "pending": 1234}), "bina · saatte 5 · birikmiş 1.234 Akçe")


func test_sheet_shows_rows_offline_message_and_blocks_map_input() -> void:
	var sheet := OwnedPropertiesSheet.new()
	add_child_autofree(sheet)
	var card: Control = sheet.find_child("OwnedCard", true, false)
	assert_false(card.visible)
	assert_true(card.is_in_group(MapInputBlockers.GROUP))
	sheet.toggle()  # no api: offline text
	assert_true(sheet.is_open())
	assert_eq(sheet.items, [])
	sheet.show_items([{"building_id": "w1", "income_per_hour": 10, "pending": 0, "chunk": [0, -1]}])
	await wait_process_frames(1)
	assert_eq(sheet.items.size(), 1)
	assert_eq(sheet.focus_box({"building_id": "w1", "chunk": [0, -1]}), AABB(), "no map: nothing to focus")
