extends Node3D
## Composition root: wires services that must know about each other.
## Keep logic out of here; systems stay independent and testable.

@onready var map_manager: MapManager = $World/MapManager
@onready var camera_rig: CameraController = $CameraRig
@onready var property_service: PropertyService = $PropertyService
@onready var ground: MeshInstance3D = $World/Ground
@onready var perf_test: PerfTestUI = $UI/PerfTest
@onready var quality_sheet: QualitySheet = $UI/QualitySheet

var _auth: AuthService
var _api: ApiClient
var _account: AccountSheet
var _wallet: WalletService
var _owned: OwnedPropertiesSheet
var _hud: TopHud
var _nav: BottomNav


func _ready() -> void:
	# Map facts always come from the chunks; the server adds listings when configured (§14.8).
	property_service.source = MapDerivedPropertySource.new(map_manager)
	_connect_backend()
	_build_top_hud()
	_build_bottom_nav()
	_apply_theme()
	_show_loading_screen()
	map_manager.region_loaded.connect(_on_region_loaded)
	if not map_manager.manifest.is_empty():
		_on_region_loaded(map_manager.manifest)


func _on_region_loaded(manifest: Dictionary) -> void:
	var bounds: Rect2 = map_manager.bounds_xz()
	camera_rig.set_bounds(bounds)
	camera_rig.set_view_bounds(map_manager.view_bounds_xz())
	RegionGround.apply(ground.mesh.surface_get_material(0) as ShaderMaterial, bounds, RegionGround.mask_from(manifest))


## Signs in (anonymously on first launch) and lets the property panel ask the server.
## Without res://backend.json the game stays offline, exactly as in Phase 2.
func _connect_backend() -> void:
	var config := BackendConfig.load_from()
	if not config.is_configured():
		return
	var transport := HttpTransport.new()
	transport.name = "HttpTransport"
	add_child(transport)
	var auth := AuthService.new()
	auth.name = "AuthService"
	auth.config = config
	auth.transport = transport
	add_child(auth)
	_auth = auth
	_api = ApiClient.new(config, auth, transport)
	var lookup := BackendPropertyLookup.new(_api)
	property_service.backend = lookup
	var markers := ForSaleMarkers.new()
	markers.name = "ForSaleMarkers"
	markers.map_manager = map_manager
	markers.lookup = lookup
	add_child(markers)
	var sheet := AccountSheet.new()
	sheet.name = "AccountSheet"
	sheet.auth = auth
	$UI.add_child(sheet)
	_account = sheet
	var wallet := WalletService.new()
	wallet.name = "WalletService"
	wallet.api = _api
	add_child(wallet)
	_wallet = wallet
	var panel: PropertyPanel = $UI/PropertyPanel
	panel.purchases = PurchaseService.new(_api)
	panel.wallet = wallet
	panel.lookup = lookup
	panel.bought.connect(func(p: PropertyInfo) -> void:
		if p.has_chunk:
			markers.refresh_chunk(p.chunk))
	var owned := OwnedPropertiesSheet.new()
	owned.name = "OwnedPropertiesSheet"
	owned.api = _api
	owned.map_manager = map_manager
	$UI.add_child(owned)
	_owned = owned
	auth.get_session()  # warm up: sign in now, not on the first tap


## Top bar (avatar, balances, settings, location, online). Its settings card replaces
## the separate "Perf testi", "Grafik" and "Hesap" buttons.
func _build_top_hud() -> void:
	var hud := TopHud.new()
	hud.name = "TopHud"
	hud.map_manager = map_manager
	hud.auth = _auth
	hud.api = _api
	hud.wallet = _wallet
	hud.locator = MahalleLocator.load_region(map_manager.region_id)
	# Mülklerim and Profil live in the bottom tab bar; the settings card keeps the rest.
	hud.show_settings_button = false
	$UI.add_child(hud)
	$UI.move_child(hud, 0)  # under the cards and the property panel
	perf_test.set_button_visible(false)
	quality_sheet.set_button_visible(false)
	if _account != null:
		_account.set_button_visible(false)
		hud.avatar_pressed.connect(_account.toggle)
	hud.settings_picked.connect(_on_settings_picked)
	_hud = hud


## Bottom tab bar (Harita, Mülklerim, Profil, Ayarlar). The active tab follows the
## open card: closing a card (scrim, "Kapat") goes back to Harita.
func _build_bottom_nav() -> void:
	var nav := BottomNav.new()
	nav.name = "BottomNav"
	if _account == null:
		nav.tabs = nav.tabs.filter(func(t: Array) -> bool: return t[0] in ["map", "settings"])
	$UI.add_child(nav)  # on top: stays usable while a card is open; the sheet sits above it
	_nav = nav
	nav.tab_selected.connect(_on_tab)
	var cards: Dictionary = {"settings": _hud.settings_card(), "graphics": quality_sheet.card()}
	if _owned != null:
		cards["properties"] = _owned.card()
	if _account != null:
		cards["account"] = _account.card()
	for id: String in cards:
		var c: Control = cards[id]
		var tab: String = "settings" if id == "graphics" else id
		c.visibility_changed.connect(func() -> void:
			if c.visible:
				nav.set_active(tab)
			elif nav.active == tab and not _any_card_open(cards):
				nav.set_active("map"))
	# Keep the OSM credit and the build/debug lines above the bar.
	var lift: float = nav.covered_height()
	($UI/PropertyPanel as PropertyPanel).base_lift = lift
	for path in ["BuildInfo", "DebugOverlay"]:
		var l: Control = get_node("UI/" + path)
		l.offset_top -= lift
		l.offset_bottom -= lift


func _any_card_open(cards: Dictionary) -> bool:
	for c: Control in cards.values():
		if c.visible:
			return true
	return false


## Opens the screen behind a tab; one card at a time.
func _on_tab(id: String) -> void:
	_close_cards()
	match id:
		"properties":
			if _owned != null:
				_owned.toggle()
		"account":
			if _account != null:
				_account.toggle()
		"settings":
			_hud.toggle_settings()


func _close_cards() -> void:
	for c: Control in [_hud.settings_card(), quality_sheet.card(), perf_test.card()]:
		c.visible = false
	if _owned != null and _owned.is_open():
		_owned.toggle()
	if _account != null:
		_account.card().visible = false


## One design system for every control on the UI layer (UiTheme).
func _apply_theme() -> void:
	var theme: Theme = UiTheme.build_theme()
	for c: Node in $UI.get_children():
		if c is Control and not c is LoadingScreen:
			(c as Control).theme = theme


## Branded loading screen until the first view of the map is ready (§16).
func _show_loading_screen() -> void:
	var ls := LoadingScreen.new()
	ls.map_manager = map_manager
	$UI.add_child(ls)


## Opens what the top bar's settings card picked.
func _on_settings_picked(entry: String) -> void:
	match entry:
		"properties":
			if _owned != null:
				_owned.toggle()
		"account":
			if _account != null:
				_account.toggle()
		"graphics":
			quality_sheet.toggle()
		"perf":
			perf_test.start()
