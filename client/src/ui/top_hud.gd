class_name TopHud
extends Control
## Top bar from Kaan's design (14 Dec 2026): player avatar with initials, Akçe and
## Lale balances, settings; below it the mahalle at the screen centre and the number
## of players online. No invented numbers: the Akçe balance comes from [WalletService]
## (server wallet, §15.7) and shows "—" offline; Lale stays "—" (no premium currency
## yet); the online count comes from the server's /v1/me heartbeat, "—" offline.
## A "Topla" button collects offline income when the player owns buildings.
## Joins [MapInputBlockers] so taps on it never select a building.

## Emitted when the avatar is tapped (opens the account card).
signal avatar_pressed
## Emitted when one of the settings entries is picked: "graphics", "account" or "perf".
signal settings_picked(entry: String)

const NAVY := Color(0.12, 0.23, 0.43)
const TEXT := Color(0.12, 0.16, 0.30)
const HEARTBEAT_S: float = 60.0
const LOCATION_S: float = 0.5
const NO_VALUE: String = "—"

var map_manager: MapManager
var auth: AuthService
var api: ApiClient
var locator: MahalleLocator
var wallet: WalletService
## Entries offered in the settings card, in order: [id, label].
var settings_entries: Array = [["graphics", "Grafik"], ["perf", "Perf testi"]]

var _avatar: Button
var _akce: Label
var _lale: Label
var _location: Label
var _online: Label
var _collect: Button
var _menu: PanelContainer
var _loc_timer: float = 0.0
var _beat_timer: float = 0.0
var _online_count: int = -1


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if auth != null:
		auth.session_changed.connect(func(_s: AuthSession) -> void: _refresh_avatar())
	_refresh_avatar()
	_beat_timer = 1.0  # first heartbeat shortly after start
	if wallet != null:
		wallet.changed.connect(func(_w: WalletState) -> void: _refresh_wallet())
		_collect.pressed.connect(func() -> void: wallet.collect())
	_refresh_wallet()


func _process(delta: float) -> void:
	_loc_timer -= delta
	if _loc_timer <= 0.0:
		_loc_timer = LOCATION_S
		_refresh_location()
		_refresh_collect()
	if api != null:
		_beat_timer -= delta
		if _beat_timer <= 0.0:
			_beat_timer = HEARTBEAT_S
			_heartbeat()


## Opens or closes the settings card.
func toggle_settings() -> void:
	_menu.visible = not _menu.visible


## Initials for the avatar: "M" (misafir) for a guest, else from the email's name part.
static func initials_for(s: AuthSession) -> String:
	if s == null or s.is_anonymous or s.email.is_empty():
		return "M"
	var local: String = s.email.get_slice("@", 0)
	var parts: PackedStringArray = PackedStringArray()
	for p in local.replace("_", ".").replace("-", ".").replace("+", ".").split(".", false):
		if p.length() > 0 and p[0].to_upper() != p[0].to_lower():
			parts.append(p)
	if parts.size() >= 2:
		return (parts[0][0] + parts[1][0]).to_upper()
	if parts.size() == 1:
		return parts[0].left(2).to_upper()
	return "M"


## "1.284" style grouping for counts.
static func group_thousands(n: int) -> String:
	var s: String = str(absi(n))
	var out: String = ""
	while s.length() > 3:
		out = "." + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## Text of the online pill for [param n] players (-1 = unknown).
static func online_text(n: int) -> String:
	return (NO_VALUE if n < 0 else group_thousands(n)) + " çevrimiçi"


## Akçe pill text for a wallet (null = unknown).
static func akce_text(w: WalletState) -> String:
	return NO_VALUE if w == null else group_thousands(w.balance)


## "Topla" button text: the pending amount, "Dolu" when every store is full.
static func collect_text(pending: int, full: bool) -> String:
	return ("Dolu  +" if full else "Topla  +") + group_thousands(pending)


func _refresh_wallet() -> void:
	_akce.text = akce_text(wallet.state if wallet != null else null)
	_refresh_collect()


func _refresh_collect() -> void:
	if _collect == null:
		return
	var w: WalletState = wallet.state if wallet != null else null
	_collect.visible = w != null and w.properties > 0
	if not _collect.visible:
		return
	var now: float = wallet.clock.call()
	var pending: int = w.pending_at(now)
	var text: String = collect_text(pending, w.is_full(now))
	if _collect.text != text:
		_collect.text = text
	_collect.disabled = pending <= 0 or wallet.collecting


func _heartbeat() -> void:
	var res: HttpResult = await api.get_json("/v1/me")
	var d: Variant = res.json()
	if res.ok() and d is Dictionary and (d as Dictionary).has("online"):
		_online_count = int((d as Dictionary)["online"])
	elif res.status == 0:
		_online_count = -1
	_online.text = online_text(_online_count)


func _refresh_location() -> void:
	if map_manager == null or _location == null:
		return
	var fallback: String = str(map_manager.manifest.get("name", ""))
	var text: String = locator.label_at(map_manager.focus_xz(), fallback) if locator != null else fallback
	if _location.text != text:
		_location.text = text


func _refresh_avatar() -> void:
	_avatar.text = initials_for(auth.current() if auth != null else null)


func _build() -> void:
	var safe_top: float = _safe_top()
	var col := VBoxContainer.new()
	col.name = "TopHudRows"
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	col.offset_left = 20
	col.offset_right = -20
	col.offset_top = safe_top + 16
	col.add_theme_constant_override("separation", 14)
	add_child(col)

	var row1 := HBoxContainer.new()
	row1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row1.add_theme_constant_override("separation", 12)
	col.add_child(row1)
	_avatar = Button.new()
	_avatar.name = "Avatar"
	_avatar.custom_minimum_size = Vector2(88, 88)
	_avatar.focus_mode = Control.FOCUS_NONE
	_avatar.add_theme_font_size_override("font_size", 32)
	for state in ["font_color", "font_hover_color", "font_pressed_color"]:
		_avatar.add_theme_color_override(state, Color.WHITE)
	var av := _style(NAVY, 44)
	av.border_color = Color.WHITE
	av.set_border_width_all(4)
	for st in ["normal", "hover", "pressed", "focus"]:
		_avatar.add_theme_stylebox_override(st, av)
	_avatar.add_to_group(MapInputBlockers.GROUP)
	_avatar.pressed.connect(func() -> void: avatar_pressed.emit())
	row1.add_child(_avatar)
	_akce = _pill(row1, HudIcon.Kind.COIN, NO_VALUE, false)
	_lale = _pill(row1, HudIcon.Kind.TULIP, NO_VALUE, false)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row1.add_child(spacer)
	var gear := Button.new()
	gear.name = "Settings"
	gear.custom_minimum_size = Vector2(88, 88)
	gear.focus_mode = Control.FOCUS_NONE
	var gs := _style(Color.WHITE, 44)
	_shadow(gs)
	for st in ["normal", "hover", "pressed", "focus"]:
		gear.add_theme_stylebox_override(st, gs)
	var gi := HudIcon.new(HudIcon.Kind.SETTINGS, 48)
	gi.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	gi.offset_left = -24
	gi.offset_top = -24
	gi.offset_right = 24
	gi.offset_bottom = 24
	gear.add_child(gi)
	gear.add_to_group(MapInputBlockers.GROUP)
	gear.pressed.connect(toggle_settings)
	row1.add_child(gear)

	var row2 := HBoxContainer.new()
	row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row2.add_theme_constant_override("separation", 12)
	col.add_child(row2)
	_location = _pill(row2, HudIcon.Kind.PIN, "", false)
	_online = _pill(row2, HudIcon.Kind.ONLINE, online_text(-1), false, 26)
	var spacer2 := Control.new()
	spacer2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row2.add_child(spacer2)
	_collect = Button.new()
	_collect.name = "Collect"
	_collect.visible = false
	_collect.focus_mode = Control.FOCUS_NONE
	_collect.custom_minimum_size = Vector2(0, 64)
	_collect.add_theme_font_size_override("font_size", 28)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
		_collect.add_theme_color_override(state, Color.WHITE)
	var cs := _style(Color(0.20, 0.62, 0.36), 32)
	cs.content_margin_left = 24
	cs.content_margin_right = 24
	_shadow(cs)
	var cd := _style(Color(0.55, 0.62, 0.58), 32)
	cd.content_margin_left = 24
	cd.content_margin_right = 24
	for st in ["normal", "hover", "pressed", "focus"]:
		_collect.add_theme_stylebox_override(st, cs)
	_collect.add_theme_stylebox_override("disabled", cd)
	_collect.add_to_group(MapInputBlockers.GROUP)
	row2.add_child(_collect)

	_menu = PanelContainer.new()
	_menu.name = "SettingsCard"
	_menu.visible = false
	_menu.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_menu.offset_left = -340
	_menu.offset_right = -20
	_menu.offset_top = safe_top + 116
	var ms := _style(Color(1, 1, 1, 0.98), 28)
	ms.set_content_margin_all(20)
	_shadow(ms)
	_menu.add_theme_stylebox_override("panel", ms)
	_menu.add_to_group(MapInputBlockers.GROUP)
	add_child(_menu)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 10)
	_menu.add_child(list)
	for e: Array in settings_entries:
		var b := Button.new()
		b.text = str(e[1])
		b.custom_minimum_size = Vector2(0, 76)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 28)
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(state, TEXT)
		var bs := _style(Color(0.94, 0.95, 0.97), 20)
		var bp := _style(Color(0.86, 0.88, 0.92), 20)
		for st in ["normal", "hover", "focus"]:
			b.add_theme_stylebox_override(st, bs)
		b.add_theme_stylebox_override("pressed", bp)
		var id: String = str(e[0])
		b.pressed.connect(func() -> void:
			_menu.visible = false
			settings_picked.emit(id))
		list.add_child(b)


func _pill(parent: Control, icon: HudIcon.Kind, text: String, wide: bool, px: int = 30) -> Label:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := _style(Color(1, 1, 1, 0.97), 40)
	sb.content_margin_left = 14
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	_shadow(sb)
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", 10)
	p.add_child(h)
	var ic := HudIcon.new(icon, 44 if icon != HudIcon.Kind.ONLINE else 26)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", TEXT)
	if wide:
		l.custom_minimum_size = Vector2(130, 0)
	h.add_child(l)
	return l


static func _style(color: Color, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	return sb


static func _shadow(sb: StyleBoxFlat) -> void:
	sb.shadow_color = Color(0, 0, 0, 0.16)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 2)


## Height hidden by the notch / status bar, in viewport pixels.
func _safe_top() -> float:
	var win: Vector2i = DisplayServer.window_get_size()
	if win.y <= 0:
		return 0.0
	var safe: Rect2i = DisplayServer.get_display_safe_area()
	var vp: Vector2 = get_viewport_rect().size
	return maxf(0.0, float(safe.position.y) * vp.y / float(win.y))
