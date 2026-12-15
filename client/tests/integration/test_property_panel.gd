extends GutTest
## PropertyService + PropertyPanel react to EventBus selection signals.

class FakeSource:
	extends PropertySource
	var known: Dictionary = {}

	func get_property(id: String) -> PropertyInfo:
		return known.get(id)


var _svc: PropertyService
var _panel: PropertyPanel
var _attr: Label
var _src: FakeSource


func before_each() -> void:
	UiFx.reduce_motion = true
	_src = FakeSource.new()
	var r := BuildingRecord.new()
	r.id = "w7"
	r.category = "historic"
	r.height = 12.0
	r.display_name = "Sıbyan Mektebi"
	r.outer = PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	_src.known["w7"] = PropertyInfo.from_building(r)
	_svc = PropertyService.new()
	_svc.source = _src
	add_child_autofree(_svc)
	var ui := Control.new()
	ui.size = Vector2(720, 1280)
	add_child_autofree(ui)
	_attr = Label.new()
	_attr.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	ui.add_child(_attr)
	_panel = PropertyPanel.new()
	_panel.property_service = _svc
	_panel.attribution = _attr
	ui.add_child(_panel)


func after_each() -> void:
	UiFx.reduce_motion = false


func test_loading_shows_skeleton_not_text() -> void:
	var p: PropertyInfo = _src.known["w7"]
	p.server_state = "loading"
	_panel.show_info(p)
	assert_false(_panel._ownership.visible, "no 'sunucudan alınıyor' text")
	assert_false(_panel._price.visible)
	assert_false(_panel._income.visible)
	assert_true(_panel._price_bone.visible)
	assert_true(_panel._income_bone.visible)
	assert_true(_panel._sale_bone.visible)
	assert_true(_panel._tourist.visible, "map-derived value needs no server")
	p.apply_server({"property_id": "x", "listing": "for_sale", "price": 1000, "income_per_hour": 5})
	_panel.show_info(p)
	assert_true(_panel._price.visible)
	assert_false(_panel._price_bone.visible)
	assert_false(_panel._sale_bone.visible)


func test_hidden_until_selection() -> void:
	assert_false(_panel.visible)


func test_shows_on_select_and_hides_on_clear() -> void:
	EventBus.building_selected.emit("w7")
	await wait_process_frames(2)
	assert_true(_panel.visible)
	assert_eq(_panel.info.building_id, "w7")
	assert_eq(_panel._title.text, "Sıbyan Mektebi")
	assert_true(_panel._buy.disabled, "buying needs the backend")
	assert_string_contains(_panel._ownership.text, "sunucu")
	assert_lt(_attr.offset_bottom, 0.0 - 100.0, "attribution lifted above the sheet")
	EventBus.selection_cleared.emit()
	await wait_process_frames(1)
	assert_false(_panel.visible)
	assert_eq(_svc.current_id(), "")


func test_unknown_building_clears() -> void:
	watch_signals(_svc)
	EventBus.building_selected.emit("nope")
	await wait_process_frames(2)
	assert_signal_emitted(_svc, "property_cleared")
	assert_false(_panel.visible)


func test_panel_blocks_map_input_where_it_is() -> void:
	EventBus.building_selected.emit("w7")
	await wait_process_frames(2)
	var r: Rect2 = _panel.get_global_rect()
	assert_true(MapInputBlockers.blocks(get_tree(), r.get_center()))
	assert_false(MapInputBlockers.blocks(get_tree(), Vector2(r.get_center().x, r.position.y - 50.0)))


func test_sheet_slides_away_when_cleared() -> void:
	UiFx.reduce_motion = false
	EventBus.building_selected.emit("w7")
	await wait_seconds(0.5)
	var rest: float = _panel.offset_bottom
	EventBus.selection_cleared.emit()
	await wait_process_frames(2)
	assert_true(_panel.visible, "slides down first")
	assert_gt(_panel.offset_bottom, rest)
	await wait_seconds(0.4)
	assert_false(_panel.visible)
	assert_almost_eq(_panel.offset_bottom, rest, 0.5, "back at rest for the next open")


func test_drag_to_compact_and_back() -> void:
	EventBus.building_selected.emit("w7")
	await wait_process_frames(2)
	var full_h: float = _panel.size.y
	_panel._to_compact()
	await wait_process_frames(2)
	assert_true(_panel.compact)
	assert_false(_panel._cards.visible or _panel._buy.get_parent().visible, "compact shows name and meta only")
	assert_lt(_panel.size.y, full_h)
	assert_true(_panel._subtitle.visible)
	_panel.toggle_detent()
	assert_false(_panel.compact)
	assert_true(_panel._buy.get_parent().visible)


func test_release_targets() -> void:
	assert_eq(PropertyPanel.release_target(false, 10.0, 600.0, 0.0), "full", "small nudge snaps back")
	assert_eq(PropertyPanel.release_target(false, 150.0, 600.0, 0.0), "compact")
	assert_eq(PropertyPanel.release_target(false, 400.0, 600.0, 0.0), "dismiss")
	assert_eq(PropertyPanel.release_target(false, 40.0, 600.0, 2000.0), "dismiss", "fast fling down")
	assert_eq(PropertyPanel.release_target(true, -40.0, 200.0, 0.0), "full")
	assert_eq(PropertyPanel.release_target(true, 5.0, 200.0, -800.0), "full", "flick up")
	assert_eq(PropertyPanel.release_target(true, 100.0, 200.0, 0.0), "dismiss")
	assert_eq(PropertyPanel.release_target(true, 10.0, 200.0, 0.0), "compact")


func test_rubber_band() -> void:
	assert_eq(PropertyPanel.rubber_band(50.0), 50.0)
	var a: float = PropertyPanel.rubber_band(-100.0)
	var b: float = PropertyPanel.rubber_band(-400.0)
	assert_lt(a, 0.0)
	assert_gt(a, -100.0, "moves less than the finger")
	assert_lt(b, a)
	assert_gt(b, -120.0, "never past the limit")
