class_name LoadingScreen
extends Control
## Branded start-up screen shown while the first map chunks around the camera load
## (UI/UX pass, architecture §16). It continues the boot splash: same background
## colour and the same icon + wordmark image at the same on-screen size, so the
## hand-over from the engine's splash is invisible. Below it a real progress bar
## (resident near chunks / chunks needed for the first view, never faked), a status
## line, rotating tips and the OpenStreetMap credit. Fades out when the first view
## is ready, or after [constant TIMEOUT_S] whatever happens. Blocks map input while shown.

## Emitted once, when the screen starts fading out.
signal finished

const SPLASH := preload("res://assets/brand/splash.png")
## Give up waiting after this long and show the map anyway.
const TIMEOUT_S: float = 20.0
## Never flash: stay at least this long once shown.
const MIN_SHOW_S: float = 0.6
const FADE_S: float = 0.35
const POLL_S: float = 0.1
const BAR_W: float = 360.0
const BAR_H: float = 10.0
const TIP_S: float = 3.2
const TIPS: Array[String] = [
	"Sarı çerçeveli binalar satılık.",
	"Bir binaya dokun, bilgilerini gör.",
	"Mülklerin her saat Akçe kazandırır, \"Topla\" ile al.",
	"İki parmakla yakınlaş, döndür.",
]

var map_manager: MapManager

var _logo: TextureRect
var _bar_fill: Panel
var _block: VBoxContainer
var _status: Label
var _tip: Label
var _elapsed: float = 0.0
var _poll: float = 0.0
var _tip_timer: float = TIP_S
var _tip_index: int = 0
var _shown: float = 0.0
var _target: float = 0.0
var _done: bool = false


## Fraction of the first view that is ready: resident / (resident + still to load).
static func progress(resident: int, remaining: int) -> float:
	var total: int = resident + remaining
	if total <= 0:
		return 0.0
	return clampf(float(resident) / float(total), 0.0, 1.0)


## True when the loading screen may go: nothing left to load and nothing in flight,
## at least one chunk shown (or the region has no chunks), or the timeout passed.
static func is_ready(resident: int, remaining: int, pending: int, elapsed: float) -> bool:
	if elapsed >= TIMEOUT_S:
		return true
	return remaining == 0 and pending == 0 and (resident > 0 or elapsed > 1.0)


## Status line for a progress fraction.
static func status_text(p: float) -> String:
	return "Harita hazırlanıyor…  %%%d" % roundi(p * 100.0)


## Logo size in canvas pixels so it matches the boot splash (drawn unscaled, in
## window pixels): texture size × canvas pixels per window pixel.
static func logo_size(tex_size: Vector2, viewport_size: Vector2, window_size: Vector2i) -> Vector2:
	return tex_size * UiTheme.canvas_per_window_px(viewport_size, window_size)


func _ready() -> void:
	name = "LoadingScreen"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	_build()
	get_viewport().size_changed.connect(_place_logo)
	_place_logo()


func _process(delta: float) -> void:
	if _done:
		return
	_elapsed += delta
	_shown += delta
	_tip_timer -= delta
	if _tip_timer <= 0.0:
		_tip_timer = TIP_S
		_tip_index = (_tip_index + 1) % TIPS.size()
		_tip.text = TIPS[_tip_index]
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL_S
		_check()
	# Ease the bar towards the real value (never ahead of it).
	var w: float = lerpf(_bar_fill.size.x, BAR_W * _target, minf(1.0, delta * 10.0))
	_bar_fill.size.x = maxf(w, BAR_H)


func _check() -> void:
	var resident: int = 0
	var remaining: int = 0
	var pending: int = 0
	if map_manager != null and not map_manager.manifest.is_empty():
		resident = map_manager.resident_count()
		pending = map_manager.pending_count()
		remaining = map_manager.streamer.to_load(map_manager.focus_xz(), map_manager._resident).size()
	elif map_manager != null:
		remaining = 0  # no region: nothing will ever load
	_target = progress(resident, remaining)
	_status.text = status_text(_target)
	if _shown >= MIN_SHOW_S and is_ready(resident, remaining, pending, _elapsed):
		dismiss()


## Fades the screen out and frees it.
func dismiss() -> void:
	if _done:
		return
	_done = true
	_target = 1.0
	_bar_fill.size.x = BAR_W
	_status.text = status_text(1.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	remove_from_group(MapInputBlockers.GROUP)
	finished.emit()
	if UiFx.reduce_motion or not is_inside_tree():
		queue_free()
		return
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(self, "modulate:a", 0.0, FADE_S)
	tw.tween_callback(queue_free)


func _place_logo() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var win: Vector2i = DisplayServer.window_get_size()
	var s: Vector2 = logo_size(Vector2(SPLASH.get_size()), vp, win)
	if s.x > vp.x * 0.9 or s.x <= 0.0:  # odd windows (editor, tests): keep it sensible
		s = Vector2(SPLASH.get_size()) * (vp.x * 0.5 / float(SPLASH.get_width()))
	# Tablets and short screens: never let the logo crowd out the progress block.
	var cap: float = minf(vp.x * 0.6, vp.y * 0.34)
	if s.x > cap:
		s *= cap / s.x
	_logo.custom_minimum_size = s
	_logo.size = s
	_logo.position = (vp - s) * 0.5
	# Progress sits under the logo, whatever the logo's size.
	_block.offset_top = _logo.position.y + s.y + UiTheme.SPACE_XL
	_block.offset_bottom = _block.offset_top


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UiTheme.BACKGROUND
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	_logo = TextureRect.new()
	_logo.name = "Logo"
	_logo.texture = SPLASH
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_logo)

	# Progress block under the logo (placed in _place_logo).
	var block := VBoxContainer.new()
	_block = block
	block.name = "Progress"
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.anchor_left = 0.5
	block.anchor_right = 0.5
	block.offset_left = -BAR_W * 0.5 - 80.0
	block.offset_right = BAR_W * 0.5 + 80.0
	block.add_theme_constant_override("separation", UiTheme.SPACE_M)
	add_child(block)

	var track := Panel.new()
	track.name = "Track"
	track.custom_minimum_size = Vector2(BAR_W, BAR_H)
	track.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", UiTheme.box(Color(0.12, 0.16, 0.27, 0.10), int(BAR_H * 0.5)))
	block.add_child(track)
	_bar_fill = Panel.new()
	_bar_fill.name = "Fill"
	_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_fill.size = Vector2(BAR_H, BAR_H)
	_bar_fill.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.TEAL, int(BAR_H * 0.5)))
	track.add_child(_bar_fill)

	_status = Label.new()
	_status.name = "Status"
	_status.text = status_text(0.0)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", UiTheme.FONT_BODY)
	_status.add_theme_font_override("font", UiTheme.bold_font())
	_status.add_theme_color_override("font_color", UiTheme.NAVY)
	block.add_child(_status)

	_tip = UiTheme.caption_label(TIPS[0], UiTheme.FONT_BODY - 2)
	_tip.name = "Tip"
	_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	block.add_child(_tip)

	var credit := Label.new()
	credit.name = "Credit"
	credit.text = AppConfig.OSM_ATTRIBUTION
	credit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	credit.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	credit.offset_top = -64
	credit.offset_bottom = -32
	credit.add_theme_font_size_override("font_size", 16)
	credit.add_theme_color_override("font_color", UiTheme.SUBTLE)
	credit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(credit)
