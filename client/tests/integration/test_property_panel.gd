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
