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
var _names: NameSheet
var _wallet: WalletService
var _social: SocialService
## Phase 8 (§21.8): partnership endpoints.
var _partnership: PartnershipService
var _engagement: EngagementService
## Local phone reminders (§20.5); a no-op without the iOS plugin.
var _phone: PhoneNotifications
var _hud: TopHud
var _nav: BottomNav
var _pages: Dictionary = {}  # page id -> UiPage
var _business: BusinessService
var _stack := PageStack.new()
var _audio: GameAudio

## Remembers the day the daily sheet opened by itself.
const DAILY_CFG: String = "user://engagement.cfg"


func _ready() -> void:
	UiFx.load_settings()
	_start_audio()
	# Map facts always come from the chunks; the server adds listings when configured (§14.8).
	property_service.source = MapDerivedPropertySource.new(map_manager)
	_connect_backend()
	_build_top_hud()
	_build_bottom_nav()
	add_child(KeyboardHelper.new())
	_apply_theme()
	_show_loading_screen()
	_show_welcome()
	map_manager.region_loaded.connect(_on_region_loaded)
	if not map_manager.manifest.is_empty():
		_on_region_loaded(map_manager.manifest)


func _on_region_loaded(manifest: Dictionary) -> void:
	_prebuild_pages.call_deferred()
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
	_business = BusinessService.new(_api)
	_social = SocialService.new(_api)
	_partnership = PartnershipService.new(_api)
	_engagement = EngagementService.new(_api)
	_phone = PhoneNotifications.new()
	_phone.name = "PhoneNotifications"
	add_child(_phone)
	panel.social = _social
	var bubbles := IncomeBubbles.new()
	bubbles.name = "IncomeBubbles"
	bubbles.map_manager = map_manager
	bubbles.api = _api
	bubbles.service = _business
	bubbles.wallet = wallet
	add_child(bubbles)
	panel.bought.connect(func(p: PropertyInfo) -> void:
		bubbles.reload()
		if p.has_chunk:
			markers.refresh_chunk(p.chunk))
	auth.get_session()  # warm up: sign in now, not on the first tap


## Music, shore ambience and effects (§19). Runs offline too.
func _start_audio() -> void:
	var audio := GameAudio.new()
	audio.name = "GameAudio"
	add_child(audio)
	_audio = audio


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
	_hud = hud


## Bottom tab bar (Harita, Mülklerim, Pazar, Sohbet, Profil) and the full-screen
## pages behind it (all-screens mockup, §16). Harita closes every page; Sıralama,
## İlçeler and Ayarlar open on top of Profil and go back to it.
func _build_bottom_nav() -> void:
	var nav := BottomNav.new()
	nav.name = "BottomNav"
	_nav = nav
	var locator: MahalleLocator = _hud.locator
	var props := PropertiesPage.new()
	props.api = _api
	props.wallet = _wallet
	props.map_manager = map_manager
	props.focus_requested.connect(func(box: AABB) -> void:
		_show_map()
		EventBus.camera_focus_requested.emit(box))
	# Phase 5 (§17.7): the business screen over the map, and the event mini-game above it.
	var business := BusinessPage.new()
	business.service = _business
	business.wallet = _wallet
	business.map_manager = map_manager
	business.social = _social
	business.partnership = _partnership
	business.phone = _phone
	business.focus_requested.connect(func(box: AABB) -> void: EventBus.camera_focus_requested.emit(box))
	var play := EventPlay.new()
	play.name = "EventPlay"
	play.service = _business
	business.event_play = play
	props.business_requested.connect(func(pid: String) -> void: _open_business(pid, props.items.size()))
	props.partnership = _partnership
	# Phase 8 (§21.9): a building the player has shares in or is invited to.
	var partner := PartnershipPage.new()
	partner.service = _partnership
	partner.wallet = _wallet
	partner.show_on_map.connect(_show_building)
	props.partnership_requested.connect(func(pid: String) -> void:
		partner.show_property(pid)
		if partner.visible:
			partner.refresh()
		_navigate("partnership"))
	var profile := ProfilePage.new()
	profile.auth = _auth
	profile.wallet = _wallet
	profile.map_manager = map_manager
	profile.locator = locator
	profile.account_requested.connect(_open_account)
	profile.social = _social
	# Phase 6 (§18.10): Pazar, Sohbet, Sıralama and Teklifler talk to the social endpoints.
	var market := MarketPage.new()
	market.social = _social
	market.partnership = _partnership
	market.wallet = _wallet
	market.show_on_map.connect(_show_building)
	var chat := ChatPage.new()
	chat.social = _social
	var board := LeaderboardPage.new()
	board.social = _social
	var offers := OffersPage.new()
	offers.social = _social
	offers.wallet = _wallet
	# Phase 7 (§20.8): Günlük, Başarımlar and Bildirimler.
	var daily := DailyPage.new()
	daily.service = _engagement
	daily.wallet = _wallet
	daily.phone = _phone
	var achievements := AchievementsPage.new()
	achievements.service = _engagement
	achievements.wallet = _wallet
	var inbox := NotificationsPage.new()
	inbox.service = _engagement
	var districts := DistrictsPage.new()
	districts.wallet = _wallet
	var settings := SettingsPage.new()
	settings.auth = _auth
	settings.quality = $QualityManager as QualityManager
	settings.map_manager = map_manager
	settings.audio = _audio
	settings.phone = _phone
	settings.account_requested.connect(_open_account)
	settings.perf_requested.connect(func() -> void:
		_show_map()
		perf_test.start())
	for page: UiPage in [props, market, chat, profile, board, offers, daily, achievements, inbox, districts, settings, business, partner]:
		page.name = page.page_id.capitalize().replace(" ", "") + "Page"
		$UI.add_child(page)
		_pages[page.page_id] = page
		page.navigate.connect(_navigate)
		page.back_requested.connect(_back)
		page.swipe_back_started.connect(_on_swipe_back.bind(page))
	# Cards that pages open stay above the pages; the tab bar stays above everything.
	if _account != null:
		$UI.move_child(_account, -1)
	var confirm := PurchaseConfirm.new()
	$UI.add_child(confirm)
	var names := NameSheet.new()
	names.social = _social
	$UI.add_child(names)
	profile.name_sheet = names
	settings.name_sheet = names
	settings.social = _social
	_names = names
	($UI/PropertyPanel as PropertyPanel).confirm_dialog = confirm
	$UI.add_child(play)
	($UI/PropertyPanel as PropertyPanel).business_requested.connect(func(pid: String) -> void:
		_open_business(pid, (_pages["properties"] as PropertiesPage).items.size()))
	$UI.add_child(nav)
	nav.tab_selected.connect(_navigate)
	if _hud != null:
		_hud.avatar_pressed.connect(func() -> void: _navigate("profile"))
		_hud.daily_pressed.connect(func() -> void: _navigate("daily"))
		_hud.inbox_pressed.connect(func() -> void: _navigate("notifications"))
		_hud.counts_changed.connect(_maybe_open_daily)
		inbox.read_changed.connect(func(n: int) -> void: _hud.set_counts(n, _hud.claimable))
		if _engagement != null:
			_engagement.claimed.connect(_hud.refresh_counts)
	# Keep the OSM credit, the build/debug lines and the pages clear of the bar.
	var lift: float = nav.covered_height()
	($UI/PropertyPanel as PropertyPanel).base_lift = lift
	for page: UiPage in _pages.values():
		page.bottom_inset = lift
	for path in ["BuildInfo", "DebugOverlay"]:
		var l: Control = get_node("UI/" + path)
		l.offset_top -= lift
		l.offset_bottom -= lift


## Shows a building from the market on the map: its box when the chunk is resident,
## else the middle of its chunk (streaming loads it).
func _show_building(_region: String, chunk: Vector2i, building_id: String) -> void:
	_show_map()
	var recs: Variant = map_manager.chunk_records(chunk)
	if recs != null:
		for rec: BuildingRecord in recs:
			if rec.id == building_id:
				var r: Rect2 = PolygonUtils.bounds(rec.outer)
				EventBus.camera_focus_requested.emit(AABB(Vector3(r.position.x, 0.0, r.position.y), Vector3(r.size.x, rec.height, r.size.y)))
				return
	var size: float = map_manager.streamer.chunk_size
	var c: Vector2 = ChunkCoord.center(chunk, size)
	EventBus.camera_focus_requested.emit(AABB(Vector3(c.x - size * 0.25, 0.0, c.y - size * 0.25), Vector3(size * 0.5, 20.0, size * 0.5)))


## Goes to a tab ("map", "properties", "market", "chat", "profile") or a sub-page
## ("leaderboard", "districts", "settings"), which stacks on the current page.
func _navigate(target: String) -> void:
	if target == "map":
		_show_map()
		return
	if not _pages.has(target):
		return
	_close_cards()
	var how: UiPage.Transition = UiPage.Transition.FADE
	if target in PageStack.TABS:
		_stack.reset(target)
	else:
		if not _stack.is_empty():
			how = UiPage.Transition.PUSH
		_stack.push(target)
	_sync_pages(how)


## Opens the business screen of an owned building (from Mülklerim or the building sheet).
func _open_business(property_id: String, owned_count: int) -> void:
	if property_id.is_empty() or not _pages.has("business"):
		return
	($UI/PropertyPanel as PropertyPanel).hide_panel()
	var page: BusinessPage = _pages["business"]
	page.show_property(property_id, owned_count)
	if page.visible:
		page.refresh()
	_navigate("business")


func _back() -> void:
	_stack.pop()
	if _stack.is_empty():
		_show_map()
	else:
		_sync_pages(UiPage.Transition.POP)


func _show_map() -> void:
	_close_cards()
	_stack.reset("")
	_sync_pages(UiPage.Transition.FADE)


## Shows the top page of the stack, hides the rest, highlights its tab. [param how]
## animates the change: PUSH/POP slide (sub-pages), FADE crossfades (tabs, map).
func _sync_pages(how: UiPage.Transition = UiPage.Transition.NONE) -> void:
	var top: String = _stack.top()
	var incoming: UiPage = _pages.get(top)
	# A see-through page (İşletme over the map) never slides: crossfade both ways.
	if how == UiPage.Transition.PUSH or how == UiPage.Transition.POP:
		for p: UiPage in _pages.values():
			if p.see_through and (p == incoming or (p.visible and not p.closing)):
				how = UiPage.Transition.FADE
	if incoming != null and how != UiPage.Transition.POP:
		_raise_page(incoming)
	var fade_out: bool = incoming == null or incoming.see_through
	for id: String in _pages:
		var page: UiPage = _pages[id]
		if id == top:
			page.open(how)
		else:
			page.close(how, fade_out)
	_nav.set_active(_stack.tab())
	_show_hud(top.is_empty())


## Builds the pages one per frame after the map is in, so a first open only refreshes.
func _prebuild_pages() -> void:
	await get_tree().create_timer(1.0).timeout
	for page: UiPage in _pages.values():
		if not is_instance_valid(page):
			return
		page.prebuild()
		await get_tree().process_frame


## The top bar belongs to the map: pages (some see-through, like İşletme) hide it.
func _show_hud(on: bool) -> void:
	if _hud == null or _hud.visible == on:
		return
	if on:
		_hud.visible = true
		UiFx.fade_in(_hud, 0.2)
	else:
		_hud.visible = false


## Draws [param page] above the other pages (an incoming page covers the old one).
func _raise_page(page: UiPage) -> void:
	var last: int = page.get_index()
	for p: UiPage in _pages.values():
		last = maxi(last, p.get_index())
	$UI.move_child(page, last)


## Edge swipe on [param page]: show the page below it underneath while the finger drags.
func _on_swipe_back(page: UiPage) -> void:
	var below: String = _stack.below()
	if not _pages.has(below):
		return
	var under: UiPage = _pages[below]
	under.open(UiPage.Transition.NONE)
	if under.get_index() > page.get_index():
		$UI.move_child(under, page.get_index())
	page.under = under


func _open_account() -> void:
	if _account != null:
		_account.toggle()


func _close_cards() -> void:
	for c: Control in [_hud.settings_card(), quality_sheet.card(), perf_test.card()]:
		c.visible = false
	if _account != null:
		_account.card().visible = false
	if _names != null:
		_names.close()


## One design system for every control on the UI layer (UiTheme).
func _apply_theme() -> void:
	var theme: Theme = UiTheme.build_theme()
	for c: Node in $UI.get_children():
		if c is Control and not c is LoadingScreen:
			(c as Control).theme = theme


## Opens "Günlük" once a day (Istanbul day) when the heartbeat says a reward is waiting
## and the player is on the map: not over the welcome or loading screen, not over a page.
func _notification(what: int) -> void:
	if _phone == null:
		return
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			_plan_reminders()
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN:
			_phone.cancel_all()


## Schedules the phone reminders from the wallet and the last heartbeat (§20.5).
func _plan_reminders() -> void:
	var now: int = int(Time.get_unix_time_from_system())
	var full_at: int = 0
	if _wallet != null and _wallet.state != null:
		now = _wallet.state.server_now(float(_wallet.clock.call()))
		if _wallet.state.properties > 0:
			full_at = _wallet.state.full_at
	var me: Dictionary = _hud.last_me if _hud != null else {}
	_phone.replan(ReminderPlanner.snapshot(now, full_at, me))


func _maybe_open_daily(_unread: int, claimable: int) -> void:
	if claimable <= 0 or _hud == null or not _hud.is_visible_in_tree() or not _stack.is_empty():
		return
	for c: Node in $UI.get_children():
		if c is LoadingScreen or c is WelcomePage:
			return
	var today: String = EngagementView.istanbul_day(int(Time.get_unix_time_from_system()))
	var cfg := ConfigFile.new()
	cfg.load(DAILY_CFG)
	if str(cfg.get_value("daily", "opened_day", "")) == today:
		return
	cfg.set_value("daily", "opened_day", today)
	cfg.save(DAILY_CFG)
	_navigate("daily")


## First-launch "Şehre katıl" screen (once per device).
func _show_welcome() -> void:
	if UiFx.welcomed():
		return
	var w := WelcomePage.new()
	w.theme = $UI/BottomNav.theme
	# The e-mail path is completed on the welcome screen itself (code verified there).
	w.auth = _auth
	w.camera = camera_rig
	# The welcome screen owns the top of the screen until the player is in.
	if _hud != null:
		_hud.visible = false
	w.picked.connect(func(_how: String) -> void: _show_hud(_stack.is_empty()))
	$UI.add_child(w)
	$UI.move_child(w, -2)  # under the loading screen, which fades out first


## Branded loading screen until the first view of the map is ready (§16).
func _show_loading_screen() -> void:
	var ls := LoadingScreen.new()
	ls.map_manager = map_manager
	$UI.add_child(ls)
