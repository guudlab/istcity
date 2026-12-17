class_name ShareBar
extends HBoxContainer
## The 10-cell share bar of a building (architecture §21.9): one rounded cell per share, the
## manager's navy, each partner in a token colour. Colours come from [method PartnershipView.bar_cells].

## Cell height in canvas pixels.
const CELL_H: int = 22


func _init() -> void:
	add_theme_constant_override("separation", 6)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Shows [param cells] (one colour per share).
func set_cells(cells: Array[Color]) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	for col: Color in cells:
		var p := Panel.new()
		p.custom_minimum_size = Vector2(0, CELL_H)
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.add_theme_stylebox_override("panel", UiTheme.box(col, 6))
		add_child(p)


## Colours shown now (for tests).
func cell_colors() -> Array[Color]:
	var out: Array[Color] = []
	for c in get_children():
		out.append(((c as Panel).get_theme_stylebox("panel") as StyleBoxFlat).bg_color)
	return out
