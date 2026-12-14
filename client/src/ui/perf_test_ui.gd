class_name PerfTestUI
extends Control
## Small "Perf testi" button (top right) that runs [PerfBenchmark], then a
## result card with the budget table and a "Kopyala" button so the tester can
## paste the numbers into chat. Joins [MapInputBlockers] while the card is open.

const NAVY := Color(0.10, 0.16, 0.33)
const OK_COLOR := Color(0.12, 0.55, 0.36)
const BAD_COLOR := Color(0.80, 0.22, 0.25)

@export var benchmark: PerfBenchmark

var report: String = ""

var _button: Button
var _card: PanelContainer
var _button_on: bool = true
var _rows: VBoxContainer
var _countdown: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if benchmark != null:
		benchmark.finished.connect(show_result)


func _process(_delta: float) -> void:
	var running: bool = benchmark != null and benchmark.is_running()
	if running:
		_button.text = "Ölçülüyor…"
	_button.visible = _button_on or running  # progress stays visible while measuring


## Starts the benchmark and hides the card.
func start() -> void:
	if benchmark == null or benchmark.is_running():
		return
	_card.visible = false
	_button.disabled = true
	benchmark.start()


## Fills and shows the result card.
func show_result(stats: PerfStats, text: String) -> void:
	report = text
	_button.disabled = false
	_button.text = "Perf testi"
	for c in _rows.get_children():
		c.queue_free()
	var at: int = text.find(" | kalite ")
	if at >= 0:
		_rows.add_child(_label("Grafik: " + text.substr(at + 10).get_slice("\n", 0), 24, NAVY))
	for r in stats.budget_rows():
		var line := HBoxContainer.new()
		var name_l := _label("%s %s" % ["✓" if r[3] else "✗", r[0]], 24, OK_COLOR if r[3] else BAD_COLOR)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_l)
		line.add_child(_label("%s  (%s)" % [r[1], r[2]], 24, NAVY))
		_rows.add_child(line)
	_card.visible = true


func _copy() -> void:
	DisplayServer.clipboard_set(report)


## Shows or hides this sheet's own top-right button (the top bar's settings card opens it instead).
func set_button_visible(on: bool) -> void:
	_button_on = on
	_button.visible = on


func _build() -> void:
	_button = Button.new()
	_button.name = "PerfButton"
	_button.text = "Perf testi"
	_button.focus_mode = Control.FOCUS_NONE
	_button.add_theme_font_size_override("font_size", 22)
	_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_button.offset_left = -190
	_button.offset_top = 20
	_button.offset_right = -20
	_button.offset_bottom = 76
	_button.add_to_group(MapInputBlockers.GROUP)
	_button.pressed.connect(start)
	add_child(_button)

	_card = PanelContainer.new()
	_card.name = "ResultCard"
	_card.visible = false
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_card.offset_left = -330
	_card.offset_right = 330
	_card.offset_top = 260
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.97)
	sb.set_corner_radius_all(28)
	sb.set_content_margin_all(28)
	sb.shadow_color = Color(0, 0, 0, 0.2)
	sb.shadow_size = 16
	_card.add_theme_stylebox_override("panel", sb)
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	_card.add_child(col)
	col.add_child(_label("Performans sonucu", 32, NAVY))
	_rows = VBoxContainer.new()
	col.add_child(_rows)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	col.add_child(actions)
	for spec in [["Kopyala", _copy], ["Kapat", func() -> void: _card.visible = false]]:
		var b := Button.new()
		b.text = spec[0]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, 80)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 26)
		b.pressed.connect(spec[1])
		actions.add_child(b)


func _label(text: String, px: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
