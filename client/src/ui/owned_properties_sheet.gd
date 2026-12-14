class_name OwnedPropertiesSheet
extends Control
## "Mülklerim" card (architecture §15.7): the player's buildings from
## GET /v1/me/properties with hourly income and what has piled up, plus "Odakla" to
## fly the camera there. Opened from the top bar's settings card. Read-only: the list
## is the server's; offline it says so instead of showing old numbers.
## Joins [MapInputBlockers] so taps on it never select a building.

const NAVY := Color(0.10, 0.16, 0.33)
const GREY := Color(0.42, 0.44, 0.50)
## Rows shown at most (the server limit is 20 properties per player).
const MAX_ROWS: int = 20

var api: ApiClient
var map_manager: MapManager

var _card: PanelContainer
var _status: Label
var _rows: VBoxContainer
## Last list from the server (Array of Dictionary).
var items: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


## Opens (and reloads) or closes the card.
func toggle() -> void:
	_card.visible = not _card.visible
	if _card.visible:
		reload()


## True while the card is open.
func is_open() -> bool:
	return _card.visible


## Fetches the list from the server and redraws it.
func reload() -> void:
	if api == null:
		show_items(null)
		return
	_status.text = "Yükleniyor…"
	var res: HttpResult = await api.get_json("/v1/me/properties")
	var d: Variant = res.json()
	if res.ok() and d is Dictionary and (d as Dictionary).get("properties") is Array:
		show_items((d as Dictionary)["properties"])
	else:
		show_items(null)


## Draws [param list] (null = server unreachable).
func show_items(list: Variant) -> void:
	for c in _rows.get_children():
		c.queue_free()
	if list == null:
		items = []
		_status.text = "Sunucuya ulaşılamadı."
		return
	items = list
	_status.text = summary_text(items)
	for k in mini(items.size(), MAX_ROWS):
		_rows.add_child(_row(items[k] as Dictionary))


## "3 bina · saatte 410 Akçe" or "Henüz binan yok…".
static func summary_text(list: Array) -> String:
	if list.is_empty():
		return "Henüz binan yok. Haritada sarı çerçeveli bir binaya dokun."
	var iph: int = 0
	for it: Variant in list:
		iph += int((it as Dictionary).get("income_per_hour", 0))
	return "%d bina · saatte %s Akçe" % [list.size(), PropertyInfo.group_thousands(iph)]


## "w123 · saatte 102 · birikmiş 340 Akçe" for one row.
static func row_text(it: Dictionary) -> String:
	return "%s · saatte %s · birikmiş %s Akçe" % [
		str(it.get("building_id", "?")) if it.get("building_id") != null else "bina",
		PropertyInfo.group_thousands(int(it.get("income_per_hour", 0))),
		PropertyInfo.group_thousands(int(it.get("pending", 0)))]


## Camera box for a row: the building when its chunk is resident, else its chunk.
func focus_box(it: Dictionary) -> AABB:
	var id: String = str(it.get("building_id", ""))
	if map_manager != null and not id.is_empty():
		var rec: BuildingRecord = map_manager.building_by_id(id)
		if rec != null:
			var r: Rect2 = PolygonUtils.bounds(rec.outer)
			return AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, rec.height, r.size.y))
	var ch: Variant = it.get("chunk")
	if ch is Array and (ch as Array).size() == 2 and map_manager != null:
		var size: float = map_manager.streamer.chunk_size
		var c: Vector2 = ChunkCoord.center(Vector2i(int(ch[0]), int(ch[1])), size)
		return AABB(Vector3(c.x - size * 0.25, 0.0, c.y - size * 0.25), Vector3(size * 0.5, 20.0, size * 0.5))
	return AABB()


func _row(it: Dictionary) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var l := Label.new()
	l.text = row_text(it)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 24)
	l.add_theme_color_override("font_color", NAVY)
	h.add_child(l)
	var b := Button.new()
	b.text = "Odakla"
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(150, 68)
	b.add_theme_font_size_override("font_size", 24)
	b.pressed.connect(func() -> void:
		var box: AABB = focus_box(it)
		if box.size != Vector3.ZERO:
			_card.visible = false
			EventBus.camera_focus_requested.emit(box))
	h.add_child(b)
	return h


func _build() -> void:
	_card = PanelContainer.new()
	_card.name = "OwnedCard"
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
	col.add_theme_constant_override("separation", 14)
	_card.add_child(col)
	var title := Label.new()
	title.text = "Mülklerim"
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", NAVY)
	col.add_child(title)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", GREY)
	col.add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 420)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 10)
	scroll.add_child(_rows)
	var close := Button.new()
	close.text = "Kapat"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(0, 76)
	close.add_theme_font_size_override("font_size", 26)
	close.pressed.connect(func() -> void: _card.visible = false)
	col.add_child(close)
