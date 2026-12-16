class_name ButtonSpinner
extends TextureRect
## Busy state for a button (Kaan, 16 Dec 2026: no "Bekle…" text, the button spins).
## [method start] hides the button's label and centres a Hugeicons Loading03 spinner
## on it, tinted with the button's text colour, keeping the button's normal look; [method stop] puts the label back.
## The spinner steps round 45° at a time like the iOS activity indicator; with
## reduce-motion it stays still. No allocation per frame.

const ICON := preload("res://assets/icons/hugeicons/loading_03.svg")
## Spinner size relative to the button height.
const SIZE_RATIO: float = 0.6
## Seconds per 45° step (one full turn ≈ 0.8 s).
const STEP_S: float = 0.1
const NODE_NAME: String = "Spinner"
const TEXT_META: StringName = &"_spinner_text"
const STYLE_META: StringName = &"_spinner_disabled_style"

var _acc: float = 0.0


## True while [param b] shows a spinner.
static func is_spinning(b: Button) -> bool:
	return b.has_meta(TEXT_META)


## Disables [param b], hides its label and shows a spinner on it. Safe to call twice.
static func start(b: Button) -> void:
	b.disabled = true
	if is_spinning(b):
		return
	b.set_meta(TEXT_META, b.text)
	b.text = ""
	# Keep the button's own colour while it spins (the disabled style is grey).
	b.set_meta(STYLE_META, b.get_theme_stylebox("disabled") if b.has_theme_stylebox_override("disabled") else null)
	b.add_theme_stylebox_override("disabled", b.get_theme_stylebox("normal"))
	var s := ButtonSpinner.new()
	s.name = NODE_NAME
	s.modulate = b.get_theme_color("font_color")
	b.add_child(s)


## Removes the spinner from [param b], restores its label and enables it again.
static func stop(b: Button) -> void:
	b.disabled = false
	if not is_spinning(b):
		return
	b.text = str(b.get_meta(TEXT_META))
	b.remove_meta(TEXT_META)
	var old: StyleBox = b.get_meta(STYLE_META) as StyleBox
	b.remove_meta(STYLE_META)
	if old != null:
		b.add_theme_stylebox_override("disabled", old)
	else:
		b.remove_theme_stylebox_override("disabled")
	var s := b.get_node_or_null(NODE_NAME)
	if s != null:
		b.remove_child(s)
		s.free()


func _ready() -> void:
	texture = ICON
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var parent := get_parent() as Control
	if parent != null:
		parent.resized.connect(_fit)
	_fit()


func _process(delta: float) -> void:
	if UiFx.reduce_motion:
		return
	_acc += delta
	if _acc >= STEP_S:
		_acc = fmod(_acc, STEP_S)
		rotation += PI / 4.0
		if rotation >= TAU:
			rotation -= TAU


func _fit() -> void:
	var parent := get_parent() as Control
	if parent == null:
		return
	var px: float = maxf(24.0, parent.size.y * SIZE_RATIO)
	size = Vector2(px, px)
	position = (parent.size - size) * 0.5
	pivot_offset = size * 0.5
