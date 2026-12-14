extends GutTest
## Smoke tests: the project loads, autoloads exist, and config is sane.


func test_event_bus_autoload_exists() -> void:
	assert_not_null(get_tree().root.get_node_or_null("EventBus"), "EventBus autoload missing")


func test_chunk_size_positive() -> void:
	assert_gt(AppConfig.CHUNK_SIZE_M, 0.0)


func test_origin_is_in_istanbul() -> void:
	assert_between(AppConfig.WORLD_ORIGIN_LAT, 40.8, 41.3)
	assert_between(AppConfig.WORLD_ORIGIN_LON, 28.5, 29.5)


func test_attribution_text() -> void:
	assert_string_contains(AppConfig.OSM_ATTRIBUTION, "OpenStreetMap")


func test_attribution_text_keeps_osm() -> void:
	assert_eq(AttributionLabel.text_for({}), AppConfig.OSM_ATTRIBUTION)
	assert_eq(AttributionLabel.text_for({"attribution": "İBB Açık Veri"}), AppConfig.OSM_ATTRIBUTION, "never drops OSM")
	assert_eq(AttributionLabel.text_for({"attribution": "© OpenStreetMap contributors · İBB Açık Veri"}),
			"© OpenStreetMap contributors · İBB Açık Veri")
