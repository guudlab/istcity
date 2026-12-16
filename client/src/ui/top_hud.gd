class_name TopHud
extends Control
## Top bar from Kaan's design (14 Dec 2026): player avatar with initials, Akçe and
## Lale balances, settings; below it the mahalle at the screen centre and the number
## of players online. No invented numbers: the Akçe balance comes from [WalletService]
## (server wallet, §15.7) and shows "—" offline; Lale stays "—" (no premium currency
## yet); the online count comes from the server's /v1/me heartbeat, "—" offline.
## A "Topla" button collects offline income when the player owns buildings.
## Phase 7 (§20.8): a calendar button opens "Günlük" and a bell opens "Bildirimler"; their
## coral dots come from the heartbeat's `claimable` and `unread` counts.
## Joins [MapInputBlockers] so taps on it never select a building.
##
## Responsive (UI/UX pass): the rows sit inside the safe area and are re-laid out when
## the window changes; the location pill hugs its text but never grows past the room
## left by the online pill and "Topla" (long names end in "…"), so the settings and
## Topla buttons can never be pushed off screen. Styles come from [UiTheme].

## Emitted when the avatar is tapped (opens the account card).
signal avatar_pressed
## Emitted when one of the settings entries is picked: "graphics", "account" or "perf".
signal settings_picked(entry: String)
## Emitted when the calendar button is tapped (opens "Günlük", Phase 7).
signal daily_pressed
## Emitted when the bell is tapped (opens "Bildirimler", Phase 7).
signal inbox_pressed
## Emitted after each heartbeat with the server's dots (§20.5): unread notifications and
## rewards waiting to be claimed; -1 when unknown (offline).
signal counts_changed(unread: int, claimable: int)

const NAVY := UiTheme.NAVY
const TEXT := UiTheme.TEXT
## Avatar and settings button size (above the 44 pt touch minimum).
const ROUND_BUTTON: int = 84
const ROW_GAP: int = UiTheme.SPACE_S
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
## False when the bottom tab bar opens the settings card instead of the gear.
var show_settings_button: bool = true

var _avatar: Button
var _akce: Label
var _lale: Label
var _location: Label
var _location_pill: Control
var _online: Label
var _collect: Button
var _menu: PanelContainer
var _rows: VBoxContainer
var _row2: HBoxContainer
var _loc_timer: float = 0.0
var _beat_timer: float = 0.0
var _online_count: int = -1
var _daily_dot: Control
var _inbox_dot: Control
## Last heartbeat dots: unread notifications and claimable rewards (-1 = unknown).
var unread: int = -1
var claimable: int = -1
## The last heartbeat answer (GET /v1/me); phone reminders read streak and next_event_at.
var last_me: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()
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


## Text of the online pill for [param n] players (-1 = unknown); [param compact]
## drops the word when "Topla" needs the room.
static func online_text(n: int, compact: bool = false) -> String:
	var count: String = NO_VALUE if n < 0 else group_thousands(n)
	return count if compact else count + " çevrimiçi"


## Width for the location text: its natural width, but never more than [param room]
## (what the row has left), so the label ellipsises instead of widening the row.
static func location_width(text_w: float, room: float) -> float:
	return clampf(text_w, 0.0, maxf(room, 0.0))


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
	var show: bool = w != null and w.properties > 0
	if _collect.visible != show:
		_collect.visible = show
		_refresh_online()
	if not show:
		return
	var now: float = wallet.clock.call()
	var pending: int = w.pending_at(now)
	var text: String = collect_text(pending, w.is_full(now))
	if _collect.text != text:
		_collect.text = text
		_fit_location.call_deferred()
	_collect.disabled = pending <= 0 or wallet.collecting


func _heartbeat() -> void:
	var res: HttpResult = await api.get_json("/v1/me")
	var d: Variant = res.json()
	if res.ok() and d is Dictionary and (d as Dictionary).has("online"):
		_online_count = int((d as Dictionary)["online"])
		last_me = d
		set_counts(int((d as Dictionary).get("unread", 0)), int((d as Dictionary).get("claimable", 0)))
	elif res.status == 0:
		_online_count = -1
	_refresh_online()


## Shows the dots on the calendar and the bell (also used by tests).
func set_counts(p_unread: int, p_claimable: int) -> void:
	unread = p_unread
	claimable = p_claimable
	_inbox_dot.visible = unread > 0
	_daily_dot.visible = claimable > 0
	counts_changed.emit(unread, claimable)


## Asks the server for fresh dots soon (after a claim or reading the inbox).
func refresh_counts() -> void:
	_beat_timer = minf(_beat_timer, 0.3)


func _refresh_online() -> void:
	_online.text = online_text(_online_count, _collect.visible)
	_fit_location.call_deferred()


func _refresh_location() -> void:
	if map_manager == null or _location == null:
		return
	var fallback: String = str(map_manager.manifest.get("name", ""))
	var text: String = locator.label_at(map_manager.focus_xz(), fallback) if locator != null else fallback
	if _location.text != text:
		_location.text = text
		_location.tooltip_text = text
		_fit_location()


func _refresh_avatar() -> void:
	_avatar.text = initials_for(auth.current() if auth != null else null)


## Keeps the rows and the settings card inside the safe area (notch, rounded corners).
func _apply_insets() -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = UiTheme.page_side(get_viewport_rect().size.x)
	_rows.offset_left = maxf(side, ins.x + UiTheme.SPACE_M)
	_rows.offset_right = -maxf(side, ins.z + UiTheme.SPACE_M)
	_rows.offset_top = ins.y + UiTheme.SPACE_M
	_fit_location.call_deferred()


## Gives the location label the width it needs, capped by what row 2 has left.
func _fit_location() -> void:
	if _row2 == null:
		return
	# The row's slot, not its current size: an overflowing row is already too wide.
	var slot: float = size.x + _rows.offset_right - _rows.offset_left
	if slot <= 0.0:
		return
	var used: float = 0.0
	var visible_children: int = 0
	for c: Node in _row2.get_children():
		var ctl := c as Control
		if ctl == null or not ctl.visible:
			continue
		visible_children += 1
		if ctl != _location_pill:
			used += ctl.get_combined_minimum_size().x
	used += float(ROW_GAP * maxi(visible_children - 1, 0))
	var chrome: float = _location_pill.get_combined_minimum_size().x - _location.custom_minimum_size.x
	var font: Font = _location.get_theme_font("font")
	var px: int = _location.get_theme_font_size("font_size")
	var text_w: float = ceilf(font.get_string_size(_location.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x) + 2.0
	var w: float = location_width(text_w, slot - used - chrome)
	if not is_equal_approx(_location.custom_minimum_size.x, w):
		_location.custom_minimum_size.x = w


func _build() -> void:
	_rows = VBoxContainer.new()
	_rows.name = "TopHudRows"
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_rows.add_theme_constant_override("separation", UiTheme.SPACE_S)
	add_child(_rows)

	var row1 := HBoxContainer.new()
	row1.name = "Row1"
	row1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row1.add_theme_constant_override("separation", ROW_GAP)
	_rows.add_child(row1)
	_avatar = Button.new()
	_avatar.name = "Avatar"
	_avatar.custom_minimum_size = Vector2(ROUND_BUTTON, ROUND_BUTTON)
	_avatar.focus_mode = Control.FOCUS_NONE
	_avatar.add_theme_font_size_override("font_size", 30)
	_avatar.add_theme_font_override("font", UiTheme.bold_font())
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		_avatar.add_theme_color_override(state, Color.WHITE)
	var av := UiTheme.with_shadow(UiTheme.box(NAVY, ROUND_BUTTON / 2), 8, 0.18)
	av.border_color = Color.WHITE
	av.set_border_width_all(4)
	var avp := av.duplicate() as StyleBoxFlat
	avp.bg_color = NAVY.darkened(0.15)
	for st in ["normal", "hover", "focus"]:
		_avatar.add_theme_stylebox_override(st, av)
	_avatar.add_theme_stylebox_override("pressed", avp)
	_avatar.add_to_group(MapInputBlockers.GROUP)
	_avatar.pressed.connect(func() -> void: avatar_pressed.emit())
	UiFx.attach_press(_avatar)
	row1.add_child(_avatar)
	_akce = _pill(row1, HudIcon.Kind.COIN, NO_VALUE).get_meta("label")
	_akce.name = "Akce"
	_lale = _pill(row1, HudIcon.Kind.TULIP, NO_VALUE).get_meta("label")
	_lale.name = "Lale"
	row1.add_child(_spacer())
	var daily := _round_button("Daily", "calendar_03", "Günlük")
	daily.pressed.connect(func() -> void: daily_pressed.emit())
	_daily_dot = daily.get_meta("dot")
	row1.add_child(daily)
	var inbox := _round_button("Inbox", "notification_01", "Bildirimler")
	inbox.pressed.connect(func() -> void: inbox_pressed.emit())
	_inbox_dot = inbox.get_meta("dot")
	row1.add_child(inbox)
	var gear := Button.new()
	gear.name = "Settings"
	gear.custom_minimum_size = Vector2(ROUND_BUTTON, ROUND_BUTTON)
	gear.focus_mode = Control.FOCUS_NONE
	var gs := UiTheme.with_shadow(UiTheme.box(UiTheme.SURFACE, ROUND_BUTTON / 2), 8, 0.14)
	var gp := gs.duplicate() as StyleBoxFlat
	gp.bg_color = UiTheme.FILL_PRESSED
	for st in ["normal", "hover", "focus"]:
		gear.add_theme_stylebox_override(st, gs)
	gear.add_theme_stylebox_override("pressed", gp)
	var gi := HudIcon.new(HudIcon.Kind.SETTINGS, 44)
	gi.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	gi.offset_left = -22
	gi.offset_top = -22
	gi.offset_right = 22
	gi.offset_bottom = 22
	gear.add_child(gi)
	gear.add_to_group(MapInputBlockers.GROUP)
	gear.pressed.connect(toggle_settings)
	gear.visible = show_settings_button
	UiFx.attach_press(gear)
	row1.add_child(gear)

	_row2 = HBoxContainer.new()
	_row2.name = "Row2"
	_row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row2.add_theme_constant_override("separation", ROW_GAP)
	_row2.resized.connect(_fit_location)
	_rows.add_child(_row2)
	_location_pill = _pill(_row2, HudIcon.Kind.PIN, "")
	_location_pill.name = "LocationPill"
	_location = _location_pill.get_meta("label")
	_location.name = "Location"
	_location.clip_text = true
	_location.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_location.custom_minimum_size = Vector2(0, 0)
	var online_pill: Control = _pill(_row2, HudIcon.Kind.ONLINE, online_text(-1), UiTheme.FONT_BODY)
	online_pill.name = "OnlinePill"
	_online = online_pill.get_meta("label")
	_online.name = "Online"
	_row2.add_child(_spacer())
	_collect = Button.new()
	_collect.name = "Collect"
	_collect.visible = false
	UiTheme.style_button(_collect, "success", UiTheme.FONT_CALLOUT - 2)
	_collect.add_theme_font_override("font", UiTheme.bold_font())
	for st in ["normal", "hover", "focus", "pressed", "disabled"]:
		var sb := (_collect.get_theme_stylebox(st) as StyleBoxFlat).duplicate() as StyleBoxFlat
		sb.set_corner_radius_all(UiTheme.TOUCH_MIN / 2)
		if st != "disabled":
			UiTheme.with_shadow(sb, 8, 0.16)
		_collect.add_theme_stylebox_override(st, sb)
	_collect.add_to_group(MapInputBlockers.GROUP)
	UiFx.attach_press(_collect)
	_row2.add_child(_collect)

	_menu = PanelContainer.new()
	_menu.name = "SettingsCard"
	_menu.visible = false
	_menu.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu.add_to_group(MapInputBlockers.GROUP)
	add_child(_menu)
	UiTheme.frame_card(_menu)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	_menu.add_child(list)
	list.add_child(UiTheme.title_label("Ayarlar"))
	for e: Array in settings_entries:
		var b := Button.new()
		b.name = "Entry_" + str(e[0])
		b.text = str(e[1])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		UiTheme.style_button(b, "secondary", UiTheme.FONT_CALLOUT)
		var plain := UiTheme.box(Color(1, 1, 1, 0.0), UiTheme.RADIUS_S)
		plain.content_margin_left = UiTheme.SPACE_M
		plain.content_margin_right = UiTheme.SPACE_M
		var hl := plain.duplicate() as StyleBoxFlat
		hl.bg_color = UiTheme.FILL
		for st in ["normal", "hover", "focus"]:
			b.add_theme_stylebox_override(st, plain)
		b.add_theme_stylebox_override("pressed", hl)
		b.add_theme_color_override("font_color", TEXT)
		var id: String = str(e[0])
		b.pressed.connect(func() -> void:
			UiFx.tick()
			_menu.visible = false
			settings_picked.emit(id))
		list.add_child(b)


## A round white button with a Hugeicons icon and a coral dot (meta "dot", hidden).
func _round_button(node_name: String, icon_name: String, tip: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.tooltip_text = tip
	b.custom_minimum_size = Vector2(ROUND_BUTTON, ROUND_BUTTON)
	b.focus_mode = Control.FOCUS_NONE
	var st := UiTheme.with_shadow(UiTheme.box(UiTheme.SURFACE, ROUND_BUTTON / 2), 8, 0.14)
	var sp := st.duplicate() as StyleBoxFlat
	sp.bg_color = UiTheme.FILL_PRESSED
	for k in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(k, st)
	b.add_theme_stylebox_override("pressed", sp)
	var ic := TextureRect.new()
	ic.texture = UiKit.icon(icon_name)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.modulate = NAVY
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	ic.offset_left = -22
	ic.offset_top = -22
	ic.offset_right = 22
	ic.offset_bottom = 22
	b.add_child(ic)
	var dot := Panel.new()
	dot.name = "Dot"
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ds := UiTheme.box(UiTheme.CORAL, 11)
	ds.border_color = Color.WHITE
	ds.set_border_width_all(3)
	dot.add_theme_stylebox_override("panel", ds)
	dot.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	dot.offset_left = -26
	dot.offset_top = 4
	dot.offset_right = -4
	dot.offset_bottom = 26
	dot.visible = false
	b.add_child(dot)
	b.set_meta("dot", dot)
	b.add_to_group(MapInputBlockers.GROUP)
	UiFx.attach_press(b)
	return b


func _spacer() -> Control:
	var s := Control.new()
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return s


## A frosted pill with an icon and a label; the label is stored as meta "label".
func _pill(parent: Control, icon: HudIcon.Kind, text: String, px: int = UiTheme.FONT_CALLOUT) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := UiTheme.pill()
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", UiTheme.SPACE_XS)
	p.add_child(h)
	var ic := HudIcon.new(icon, 40 if icon != HudIcon.Kind.ONLINE else 22)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", TEXT)
	h.add_child(l)
	p.set_meta("label", l)
	return p


## The settings card (lets the tab bar follow whether it is open).
func settings_card() -> Control:
	return _menu
