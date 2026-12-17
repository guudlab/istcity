class_name UiToast
extends PanelContainer
## Floating feedback banner (Kaan, 17 Dec 2026: a card must not grow and shrink each
## time a line like "Geliştirme alındı!" appears in it). Result, error and hint lines
## that used to sit inside a card now float above the screen below the top bar. The
## banner is top-level, so no container lays it out: showing or hiding it never moves
## or resizes anything. One banner per host ([method of]); a new text replaces the old
## one, and it fades out by itself after [method hold_seconds]. Taps pass through it.

const NODE_NAME: String = "Toast"
## Name of the text label (tests and callers find it as "Message").
const LABEL_NAME: String = "Message"
const MIN_HOLD_S: float = 2.4
const MAX_HOLD_S: float = 6.0
## Extra reading time per character.
const PER_CHAR_S: float = 0.045
## Kind → [background, icon].
const KINDS: Dictionary = {
	"good": [Color("1f8f50"), "checkmark_circle_02"],
	"bad": [Color("d93a4d"), "information_circle"],
	"info": [Color("1e3a6e"), "information_circle"],
}
const SLIDE_PX: float = 18.0
const IN_S: float = 0.22
const OUT_S: float = 0.18

## Current kind: "good", "bad" or "info".
var kind: String = "info"
## Seconds left before the banner hides (only counts while visible).
var time_left: float = 0.0

var _label: Label
var _icon: TextureRect
var _tween: Tween


## The banner of [param host], created on first use.
static func of(host: Node) -> UiToast:
	var t := host.get_node_or_null(NODE_NAME) as UiToast
	if t == null:
		t = UiToast.new()
		t.name = NODE_NAME
		host.add_child(t)
	return t


## How long [param text] stays up: longer texts get more reading time (pure, for tests).
static func hold_seconds(text: String) -> float:
	return clampf(MIN_HOLD_S + PER_CHAR_S * float(text.length()), MIN_HOLD_S, MAX_HOLD_S)


func _init() -> void:
	top_level = true
	visible = false
	z_index = 100
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_S)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(h)
	_icon = TextureRect.new()
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.custom_minimum_size = Vector2(36, 36)
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(_icon)
	_label = Label.new()
	_label.name = LABEL_NAME
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", UiTheme.FONT_BODY)
	_label.add_theme_font_override("font", UiTheme.bold_font())
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(_label)
	set_process(false)
	# Nothing lays a top-level control out: shrink back to the text after it rewraps.
	minimum_size_changed.connect(_fit)


## Shown text ("" when hidden).
func message() -> String:
	return _label.text


## Shows [param t] as a [param k] banner ("good", "bad", "info"); "" hides it.
func say(t: String, k: String = "info") -> void:
	if t.is_empty():
		dismiss()
		return
	kind = k if KINDS.has(k) else "info"
	var spec: Array = KINDS[kind]
	var sb := UiTheme.with_shadow(UiTheme.box(spec[0] as Color, UiTheme.RADIUS_M), 18, 0.22)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_L
	sb.content_margin_top = UiTheme.SPACE_S
	sb.content_margin_bottom = UiTheme.SPACE_S
	add_theme_stylebox_override("panel", sb)
	_icon.texture = UiKit.icon(str(spec[1]))
	var same: bool = visible and t == _label.text
	_label.text = t
	time_left = hold_seconds(t)
	set_process(true)
	_place()
	if same:
		return
	if _tween != null:
		_tween.kill()
	visible = true
	if UiFx.reduce_motion or not is_inside_tree():
		modulate.a = 1.0
		return
	var y: float = position.y
	modulate.a = 0.0
	position.y = y - SLIDE_PX
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0, IN_S)
	_tween.tween_property(self, "position:y", y, IN_S)


## Hides the banner (fades out unless reduce-motion is on) and clears its text.
func dismiss() -> void:
	_label.text = ""
	time_left = 0.0
	set_process(false)
	if not visible:
		return
	if _tween != null:
		_tween.kill()
	if UiFx.reduce_motion or not is_inside_tree():
		visible = false
		return
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(self, "modulate:a", 0.0, OUT_S)
	_tween.tween_callback(hide)


func _process(delta: float) -> void:
	time_left -= delta
	if time_left <= 0.0:
		dismiss()


## Below the top bar, as wide as a card, inside the safe area.
func _place() -> void:
	if not is_inside_tree():
		return
	var vp: Vector2 = get_viewport_rect().size
	var side: float = UiTheme.card_side_margin(vp.x)
	var ins: Vector4 = UiTheme.current_insets(self)
	var w: float = vp.x - 2.0 * side
	custom_minimum_size = Vector2(w, 0)
	_fit()
	position = Vector2(side, ins.y + UiTheme.CARD_TOP)


func _fit() -> void:
	size = Vector2(custom_minimum_size.x, 0.0)
