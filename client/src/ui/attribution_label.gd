extends Label
## Always-visible OpenStreetMap attribution (ODbL requirement).


func _ready() -> void:
	text = AppConfig.OSM_ATTRIBUTION
	mouse_filter = Control.MOUSE_FILTER_IGNORE
