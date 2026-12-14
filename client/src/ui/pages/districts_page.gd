class_name DistrictsPage
extends UiPage
## "İstanbul" (all-screens mockup): the city opens district by district (GDD §3).
## Fatih (the Historical Peninsula, the only region with data) is open; the next
## districts are listed as "Yakında" without invented unlock levels.

var wallet: WalletService

## Upcoming districts: [name, neighbourhoods].
const UPCOMING: Array = [
	["Beyoğlu", "Galata, Karaköy, İstiklal"],
	["Beşiktaş", "Ortaköy, Bebek kıyısı"],
	["Kadıköy", "Moda, çarşı, iskele"],
	["Üsküdar", "Kuzguncuk, kıyı şeridi"],
]

var _open_sub: Label


func _init() -> void:
	page_id = "districts"
	title = "İstanbul"
	has_back = true


## "Açık · 3 mülkün var" for the open district.
static func open_line(properties: int) -> String:
	return "Açık · henüz mülkün yok" if properties <= 0 else "Açık · %d mülkün var" % properties


func build() -> void:
	body.add_child(UiTheme.caption_label("Şehir ilçe ilçe açılıyor. Açık ilçelerde herkes aynı haritayı paylaşır.", UiTheme.FONT_BODY))
	var open := PanelContainer.new()
	open.name = "Fatih"
	var sb := UiTheme.box(Color.WHITE, UiTheme.RADIUS_M)
	sb.border_color = UiTheme.TEAL
	sb.set_border_width_all(4)
	sb.set_content_margin_all(UiTheme.SPACE_M)
	open.add_theme_stylebox_override("panel", sb)
	body.add_child(open)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UiTheme.SPACE_M)
	open.add_child(h)
	h.add_child(UiKit.icon_tile("mosque_01", UiTheme.TEAL, Color("e3f6f4"), 96))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	v.add_child(UiKit.text("Fatih", UiTheme.FONT_TITLE - 4, UiTheme.NAVY, true))
	var d := UiKit.text("Tarihi Yarımada · Sultanahmet, Eminönü, Balat", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(d)
	_open_sub = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUCCESS, true)
	v.add_child(_open_sub)
	var go := Button.new()
	go.name = "Go"
	go.text = "Git"
	UiTheme.style_button(go, "primary", UiTheme.FONT_BODY)
	go.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	go.pressed.connect(func() -> void: navigate.emit("map"))
	UiFx.attach_press(go)
	h.add_child(go)
	var rows: Array = []
	for u: Array in UPCOMING:
		var r := UiKit.row(str(u[0]), "%s · Yakında açılacak" % str(u[1]), "", "lock", false)
		r.disabled = true
		rows.append(r)
	body.add_child(UiKit.fill_group(UiKit.group_card(), rows))


func refresh() -> void:
	var w: WalletState = wallet.state if wallet != null else null
	_open_sub.text = open_line(w.properties if w != null else 0)
