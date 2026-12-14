class_name AttributionLabel
extends Label
## Always-visible data attribution: OpenStreetMap (ODbL requirement), plus İBB Açık
## Veri when the region's heights use İBB statistics (§13.9). The text comes from
## the region manifest and always keeps the OpenStreetMap credit.

## Map whose manifest names the data sources. Optional: without it only OSM is shown.
@export var map_manager: MapManager


func _ready() -> void:
	text = AppConfig.OSM_ATTRIBUTION
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if map_manager != null:
		map_manager.region_loaded.connect(func(m: Dictionary) -> void: text = text_for(m))
		if not map_manager.manifest.is_empty():
			text = text_for(map_manager.manifest)


## Attribution for [param manifest]: its "attribution" string when it credits
## OpenStreetMap, else the plain OSM credit.
static func text_for(manifest: Dictionary) -> String:
	var t: String = str(manifest.get("attribution", ""))
	return t if t.contains("OpenStreetMap") else AppConfig.OSM_ATTRIBUTION
