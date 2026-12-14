extends Label
## Debug stats (FPS, draw calls, chunks, triangles). Updates 4x per second.

@export var map_manager: MapManager

var _accum: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	_accum += delta
	if _accum < 0.25:
		return
	_accum = 0.0
	var chunks: String = "-"
	var tris: String = "-"
	if map_manager != null:
		chunks = "%d (+%d) tiles %d" % [map_manager.resident_count(), map_manager.pending_count(),
				map_manager.tile_count()]
		tris = "%dk + %dk far + %dk ctx" % [map_manager.resident_triangles() / 1000, map_manager.tile_triangles() / 1000, map_manager.context_triangles() / 1000]
	text = "FPS %d | draw %d | chunks %s | tris %s" % [
		Engine.get_frames_per_second(),
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		chunks, tris]
