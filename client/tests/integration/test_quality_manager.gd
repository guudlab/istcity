extends GutTest
## QualityManager (§13.7): applies a tier to the sun, viewport and map; saves choices.

const PATH := "user://test_quality_settings.cfg"

var _qm: QualityManager
var _sun: DirectionalLight3D
var _mm: MapManager


func before_each() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	add_child_autofree(_sun)
	_mm = MapManager.new()
	_mm.region_id = "historical_peninsula_poc"
	add_child_autofree(_mm)
	_qm = QualityManager.new()
	_qm.settings_path = PATH
	_qm.sun = _sun
	_qm.map_manager = _mm


func after_each() -> void:
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	get_viewport().scaling_3d_scale = 1.0
	MapMaterials.buildings().set_shader_parameter("facade_detail", true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func test_first_launch_starts_high_and_measures() -> void:
	add_child_autofree(_qm)
	assert_eq(_qm.mode, "auto")
	assert_eq(_qm.settings.tier, QualitySettings.Tier.HIGH)
	assert_true(_qm.is_measuring())


func test_manual_low_applies_everywhere_and_is_saved() -> void:
	add_child_autofree(_qm)
	_qm.choose("low")
	assert_true(_sun.shadow_enabled, "the sun keeps shadows on; casters are dropped instead")
	assert_eq(get_viewport().msaa_3d, Viewport.MSAA_DISABLED)
	assert_almost_eq(get_viewport().scaling_3d_scale, QualityManager.render_scale_for(_qm.settings), 0.001)
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		assert_almost_eq(get_viewport().scaling_3d_scale, 0.75, 0.001)
	assert_false(_mm.quality.props)
	assert_false(MapMaterials.buildings().get_shader_parameter("facade_detail"))
	assert_string_contains(_qm.describe(), "Düşük")
	var again := QualityManager.new()
	again.settings_path = PATH
	add_child_autofree(again)
	assert_eq(again.mode, "low")
	assert_eq(again.settings.tier, QualitySettings.Tier.LOW)
	assert_false(again.is_measuring())


func test_auto_uses_the_stored_measurement() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value(QualityManager.SECTION, "auto_tier", "medium")
	cfg.save(PATH)
	add_child_autofree(_qm)
	assert_eq(_qm.settings.tier, QualitySettings.Tier.MEDIUM)
	assert_false(_qm.is_measuring())
	assert_string_contains(_qm.describe(), "otomatik")


func test_props_change_drops_resident_chunks_for_rebuild() -> void:
	add_child_autofree(_qm)
	_mm.load_radius_m = 100000.0
	_mm.load_all_blocking()
	assert_gt(_mm.resident_count(), 0)
	_qm.choose("medium")
	assert_gt(_mm.resident_count(), 0, "medium keeps props: nothing to rebuild")
	for c: Node in _mm.get_children():
		if c is MapChunk:
			assert_eq((c.get_node("Mesh") as MeshInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
			break
	_qm.choose("low")
	assert_eq(_mm.resident_count(), 0, "low drops props: chunks rebuild")
	_mm.load_all_blocking()
	for c: Node in _mm.get_children():
		if c is MapChunk:
			assert_eq((c.get_node("Mesh") as MeshInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "low: no shadow casters")
