class_name PropertyPanel
extends PanelContainer
## Bottom sheet showing the selected building (portrait layout, final mockup style).
##
## Shows only what [PropertyService] provides. With a server (Phase 4, §15.7) a for-sale
## building shows its price and hourly income, and "Satın al" asks for a second tap to
## confirm ("Onayla"), then lets [PurchaseService] ask the server; the panel shows the
## server's answer. Without a server the buy button stays disabled.
## Layout from Kaan's design (14 Dec 2026): name left and a status chip right, a meta
## line (kind • floors • m² • place), three cards (Fiyat, Tahmini gelir, Turistik
## bölge), then "Satın al" with the Akçe coin, "Teklif ver" ("Vazgeç" while
## confirming) and an icon-only focus button.
## iOS-style sheet (14 Dec 2026): it follows the finger when dragged, has two
## detents (full, and compact = name and meta line only) and a fling or long pull
## down dismisses it; pulling past the top rubber-bands. Tapping the grabber
## switches between the detents. Opening and closing slide.
## Builds its own child controls so it needs no separate scene file.

const NAVY := UiTheme.NAVY
const GREY := UiTheme.SUBTLE
const TILE := UiTheme.FILL
## How far the sheet covers the tab bar's rounded top edge.
const NAV_OVERLAP: float = 40.0
const COIN := preload("res://assets/icons/ui/akce_coin.svg")
const FOCUS_ICON := preload("res://assets/icons/hugeicons/gps_01.svg")
## Chip colours: background, text.
const CHIP_COLORS: Dictionary = {
	"Satılık": [Color("fcefd2"), Color("8a5a00")],
	"Senin": [Color("dcf3e4"), Color("17733f")],
	"Sahipli": [Color("e6e9f0"), Color("3b4256")],
}
const OWNERSHIP_TEXT := "Sahiplik bilgisi yok: oyun sunucusu henüz bağlı değil."

@export var property_service: PropertyService
@export var selection: SelectionService
@export var camera: CameraController
## Moved above the sheet while it is open so the OSM credit stays visible.
@export var attribution: Control

## Emitted after the server confirmed a purchase of [param p].
signal bought(p: PropertyInfo)
## Emitted with the property id when the owner taps "İşletmem" (Phase 5, §17.7).
signal business_requested(property_id: String)

## Set by main.gd when a server is configured (Phase 4); null keeps buying disabled.
var purchases: PurchaseService
var wallet: WalletService
var lookup: BackendPropertyLookup
## Phase 6 (§18.10): owner card, like, offer and listing purchase for other players' buildings; null offline.
var social: SocialService
## Last public card of the shown building (GET /v1/properties/{id}/public), or {}.
var public_card: Dictionary = {}

## Optional "Satın almayı onayla" card (main.gd sets it); without it the second
## tap on "Onayla" confirms, as before.
var confirm_dialog: PurchaseConfirm:
	set(v):
		confirm_dialog = v
		if v != null:
			v.confirmed.connect(func() -> void:
				if confirming:
					_on_buy())
			v.cancelled.connect(func() -> void:
				if confirming:
					confirming = false
					_refresh_buttons())

var info: PropertyInfo = null
## True between the first "Satın al" tap and "Onayla" / "Vazgeç".
var confirming: bool = false
## True while the purchase request is in flight.
var buying: bool = false

var _title: Label
var _subtitle: Label
var _chip: Label
var _chip_box: PanelContainer
var _income: Label
var _tourist: Label
var _offer: Button
var _ownership: Label
var _price: Label
var _source: Label
var _report: Button
var _reported_for: PropertyInfo = null
var _buy: Button
var _focus: Button
var _close: Button
var _cards: HBoxContainer
## Skeleton bars shown in place of the server values (price, income, sale line)
## while the server answer is on its way.
var _price_bone: Control
var _income_bone: Control
var _sale_bone: Control
var _offer_box: HBoxContainer
var _offer_edit: LineEdit
var _offer_send: Button
## Height kept free at the bottom when the sheet is closed (the tab bar), so the
## OSM credit sits above it.
var base_lift: float = 0.0:
	set(v):
		base_lift = v
		# Overlap the bar's rounded top so sheet and bar read as one white surface.
		_set_drag(_drag_d)
		if _sheet_style != null:
			_apply_insets()
		_place_attribution()
var _sheet_style: StyleBoxFlat
## True while the sheet sits at its compact detent (name and meta line only).
var compact: bool = false
var _drag_d: float = 0.0  # how far the sheet is pushed down from its resting place
var _press_y: float = -1.0
var _press_local_y: float = 0.0
var _drag_base: float = 0.0
var _dragging: bool = false
var _vel: float = 0.0
var _last_y: float = 0.0
var _last_t: int = 0
var _full_h: float = 0.0
var _sheet_tween: Tween
var _margin_bottom: float = 0.0
var _keyboard: float = 0.0
var _attr_bottom: float = 0.0
var _attr_top: float = 0.0


func _ready() -> void:
	add_to_group(MapInputBlockers.GROUP)
	_build()
	visible = false
	resized.connect(_place_attribution)
	# Fit the content when it shrinks too (a grown Control never shrinks by itself).
	minimum_size_changed.connect(func() -> void: _set_drag(_drag_d))
	EventBus.keyboard_height_changed.connect(func(h: float) -> void:
		_keyboard = h
		if not _dragging:
			_set_drag(_drag_d)
		_place_attribution())
	if attribution != null:
		_attr_bottom = attribution.offset_bottom
		_attr_top = attribution.offset_top
	if property_service != null:
		property_service.property_ready.connect(show_info)
		property_service.property_cleared.connect(hide_panel)


## Fills the sheet with [param p] and shows it.
func show_info(p: PropertyInfo) -> void:
	var keep_compact: bool = compact and info == p and visible
	_set_details_shown(true)
	compact = false
	if info != p:
		confirming = false
		_set_message("")
		public_card = {}
		if _offer_box != null:
			_offer_box.visible = false
	info = p
	_title.text = p.title()
	_subtitle.text = p.meta_line()
	# Waiting for the server: no loading text anywhere; the server values (price,
	# income, sale line) are pulsing skeleton bars until the answer arrives.
	var loading: bool = p.server_state == "loading"
	_set_chip(p.status_chip())
	_set_loading(loading)
	_price.text = p.price_value()
	_income.text = p.income_value()
	_tourist.text = p.tourist_value()
	# Money cards only where the server knows a price or income (§15.7).
	_cards.visible = p.server_state == "ok" or loading or p.landmark_dist_m >= 0.0
	# Without a server answer say why nothing can be bought; never invent ownership.
	var lines: PackedStringArray = []
	if p.server_state != "ok" and not loading:
		lines.append(p.sale_line())
		if p.server_state == "none" and not p.ownership_available and not p.landmark:
			lines.append(OWNERSHIP_TEXT)
	var owner_line: String = public_line(public_card)
	if not owner_line.is_empty():
		lines.append(owner_line)
	_ownership.text = "\n".join(lines)
	_ownership.visible = not lines.is_empty()
	_source.text = source_text(p)
	_refresh_report(p)
	_refresh_buttons()
	var was_hidden: bool = not visible or _sheet_tween_hiding()
	if keep_compact:
		compact = true
		_set_details_shown(false)
	if was_hidden:
		_kill_sheet_tween()
		_drag_d = 0.0
	if not _dragging and (_sheet_tween == null or not _sheet_tween.is_running()):
		_set_drag(_drag_d)
	visible = true
	modulate.a = 1.0
	if was_hidden:
		_slide_in.call_deferred()
	_place_attribution.call_deferred()
	if others_building(p) and public_card.is_empty() and social != null:
		_load_public(p)


## Swaps the server values for skeleton bars while [param on] (no "Yükleniyor…").
func _set_loading(on: bool) -> void:
	_price.visible = not on
	_income.visible = not on
	for bone: Control in [_price_bone, _income_bone, _sale_bone]:
		bone.visible = on
		UiFx.pulse(bone, on)


## "Kaynak: …" plus the virtual-ownership notice (§22.4) on every building that can be sold.
static func source_text(p: PropertyInfo) -> String:
	var t: String = "Kaynak: %s" % p.source_label
	if not p.landmark:
		t += "\n" + AppConfig.VIRTUAL_NOTICE_SHORT
	return t


## What "Bildir" files for [param p] (§22.3): another player's business name, or the building
## itself (a real owner asking for removal). Empty kind when there is nothing to report.
static func report_target(p: PropertyInfo, card: Dictionary) -> Dictionary:
	if p == null or p.property_id.is_empty() or p.landmark or p.owned_by_me:
		return {"kind": ""}
	if others_building(p) and card.get("business") is Dictionary:
		return {"kind": "business", "target": p.property_id, "reason": "isletme_adi"}
	return {"kind": "property", "target": p.property_id, "reason": "gercek_bina"}


func _refresh_report(p: PropertyInfo) -> void:
	if _report == null:
		return
	_report.visible = social != null and not str(report_target(p, public_card)["kind"]).is_empty()
	if p != _reported_for:
		_report.disabled = false
		_report.text = "Bildir"


func _on_report() -> void:
	var r: Dictionary = report_target(info, public_card)
	if social == null or str(r["kind"]).is_empty():
		return
	_reported_for = info
	_report.disabled = true
	_report.text = "Bildirildi"
	var res: Dictionary = await social.report(str(r["kind"]), str(r["target"]), str(r["reason"]))
	if str(res.get("result", "")) == "ok":
		_set_message("Bildirimin alındı, teşekkürler. İnceleyeceğiz.", "good")
	else:
		_report.disabled = false
		_report.text = "Bildir"
		_set_message("Bildirim gönderilemedi, biraz sonra tekrar dene.")


## True when [param p] belongs to another player (Phase 6 actions apply).
static func others_building(p: PropertyInfo) -> bool:
	return p != null and p.owned and not p.owned_by_me and not p.property_id.is_empty()


## "Sahibi: Ayşe · Sv 3 · Sur Kahvesi (Sv 2) · 12 beğeni" from a public card; "" without one.
static func public_line(card: Dictionary) -> String:
	if card.is_empty() or not (card.get("owner") is Dictionary):
		return ""
	var o: Dictionary = card["owner"]
	var parts: PackedStringArray = ["Sahibi: %s · %s" % [str(o.get("name", "?")), SocialView.level_badge(int(o.get("level", 1)))]]
	var b: Variant = card.get("business")
	if b is Dictionary:
		parts.append("%s (Sv %d)" % [str((b as Dictionary).get("name", "")), int((b as Dictionary).get("level", 1))])
	parts.append("%d beğeni" % int(card.get("likes", 0)))
	return " · ".join(parts)


func _load_public(p: PropertyInfo) -> void:
	var r: Dictionary = await social.public_property(p.property_id)
	if p != info or str(r.get("result", "")) != "ok":
		return
	public_card = r
	show_info(p)


func _slide_in() -> void:
	if visible and not UiFx.reduce_motion and is_inside_tree():
		_set_drag(0.0)
		_set_drag(maxf(size.y, 200.0) + 40.0)
		_animate_to(0.0, false)


## Hides the sheet; it slides down unless [member UiFx.reduce_motion] is on.
func hide_panel() -> void:
	info = null
	confirming = false
	if confirm_dialog != null:
		confirm_dialog.dismiss()
	_set_message("")
	_dragging = false
	_press_y = -1.0
	if visible and not UiFx.reduce_motion and is_inside_tree():
		_animate_to(size.y + 40.0, true)
		return
	_finish_hide()


func _finish_hide() -> void:
	_kill_sheet_tween()
	visible = false
	modulate.a = 1.0
	_drag_d = 0.0
	_set_details_shown(true)
	compact = false
	_set_drag(0.0)
	_place_attribution()


## Where a released drag sends the sheet (pure, for tests): "full", "compact" or
## "dismiss". [param d] is how far it was pulled down (negative = up), [param h]
## the sheet height and [param vel] the finger speed in px/s (down positive).
static func release_target(is_compact: bool, d: float, h: float, vel: float) -> String:
	if is_compact:
		if d < -24.0 or vel < -350.0:
			return "full"
		if d > h * 0.35 or vel > 600.0:
			return "dismiss"
		return "compact"
	if vel > 1400.0 or d > h * 0.6:
		return "dismiss"
	if vel > 350.0 or d > h * 0.2:
		return "compact"
	return "full"


## Pulling a sheet past its resting place moves it less and less (iOS rubber band).
static func rubber_band(d: float, limit: float = 120.0) -> float:
	if d >= 0.0:
		return d
	return -limit * (1.0 - 1.0 / (-d / (limit * 1.8) + 1.0))


## Switches between the full and the compact detent.
func toggle_detent() -> void:
	if not visible or info == null:
		return
	UiFx.tick()
	if compact:
		_expand()
	else:
		_to_compact()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_press_y = mb.global_position.y
			_press_local_y = mb.position.y
			_last_y = _press_y
			_last_t = Time.get_ticks_msec()
			_vel = 0.0
			_dragging = false
		elif _press_y >= 0.0:
			var was_drag: bool = _dragging
			_dragging = false
			_press_y = -1.0
			if was_drag:
				_release()
			elif _press_local_y <= _close.position.y + _close.size.y + _sheet_style.content_margin_top + 12.0:
				toggle_detent()
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm != null and _press_y >= 0.0 and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		var dy: float = mm.global_position.y - _press_y
		if not _dragging and absf(dy) > 10.0:
			_dragging = true
			_kill_sheet_tween()
			if compact and dy < 0.0:
				# Pulling a compact sheet up: switch to full and keep its top under the finger.
				var small: float = size.y
				compact = false
				_set_details_shown(true)
				_drag_d = maxf(0.0, _full_h - small) if _full_h > 0.0 else 0.0
			_drag_base = _drag_d
			_press_y = mm.global_position.y
			dy = 0.0
		if _dragging:
			var now: int = Time.get_ticks_msec()
			var dt: float = float(now - _last_t) / 1000.0
			if dt > 0.0:
				_vel = lerpf(_vel, (mm.global_position.y - _last_y) / dt, 0.6)
			_last_y = mm.global_position.y
			_last_t = now
			_set_drag(rubber_band(_drag_base + dy))
		accept_event()


func _release() -> void:
	if Time.get_ticks_msec() - _last_t > 80:
		_vel = 0.0  # the finger stopped before lifting
	var h: float = maxf(size.y, 1.0)
	var d: float = _drag_d
	match release_target(compact, d, h, _vel):
		"dismiss":
			UiFx.tick()
			_animate_to(h + 40.0, true)
		"compact":
			_to_compact()
		_:
			if compact:
				_expand()
			else:
				_animate_to(0.0, false)


func _to_compact() -> void:
	if compact:
		_animate_to(0.0, false)
		return
	_full_h = size.y
	var done := func() -> void:
		compact = true
		_set_details_shown(false)
		_set_drag(0.0)
		_place_attribution.call_deferred()
	_kill_sheet_tween()
	if UiFx.reduce_motion or not is_inside_tree():
		done.call()
		return
	_sheet_tween = _sheet_anim(_drag_d, _compact_drop_full(), 0.3)
	_sheet_tween.finished.connect(done)


func _expand() -> void:
	var small: float = size.y
	compact = false
	_set_details_shown(true)
	var start: float = maxf(0.0, _full_h - small) if _full_h > 0.0 else 0.0
	_set_drag(start)
	_animate_to(0.0, false)
	_place_attribution.call_deferred()


## Height difference between the full sheet and its compact detent, measured on
## the full layout (the compact sheet keeps everything down to the meta line).
func _compact_drop_full() -> float:
	var col := _subtitle.get_parent() as Control
	var keep: float = col.position.y + _subtitle.position.y + _subtitle.size.y + _margin_bottom
	return maxf(0.0, size.y - keep)


func _animate_to(d: float, then_hide: bool) -> void:
	_kill_sheet_tween()
	var done: Callable = _place_attribution
	if then_hide:
		done = func() -> void:
			var was_selected: bool = info != null
			info = null
			_finish_hide()
			# A dismiss by drag also clears the map selection (outline).
			if was_selected and selection != null:
				selection.clear()
	if UiFx.reduce_motion or not is_inside_tree():
		_set_drag(0.0 if then_hide else d)
		done.call()
		return
	_sheet_tween = _sheet_anim(_drag_d, d, 0.26 if then_hide else 0.34)
	if then_hide:
		_sheet_tween.set_meta(&"hiding", true)
	_sheet_tween.finished.connect(done)


func _sheet_anim(from: float, to: float, secs: float) -> Tween:
	var tw := create_tween()
	if to > from and to >= size.y:
		tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	else:
		tw.set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	tw.tween_method(_set_drag, from, to, secs)
	return tw


func _sheet_tween_hiding() -> bool:
	return _sheet_tween != null and _sheet_tween.is_running() and _sheet_tween.has_meta(&"hiding")


func _kill_sheet_tween() -> void:
	if _sheet_tween != null:
		_sheet_tween.kill()
		_sheet_tween = null


## Pushes the sheet [param d] pixels below its resting place (negative = above).
func _set_drag(d: float) -> void:
	_drag_d = d
	# With the keyboard open the sheet rides on top of it (offer amount stays visible).
	var rest: float = -maxf(maxf(0.0, base_lift - NAV_OVERLAP), _keyboard)
	# Pulled above its place the sheet stretches (taller bottom margin) instead of
	# lifting off the tab bar, so no map shows between them.
	if _sheet_style != null:
		var extra: float = maxf(0.0, -d)
		if not is_equal_approx(_sheet_style.content_margin_bottom, _margin_bottom + extra):
			_sheet_style.content_margin_bottom = _margin_bottom + extra
	offset_bottom = rest + maxf(0.0, d)
	offset_top = offset_bottom  # grows back up to its content height


func _set_details_shown(on: bool) -> void:
	if _subtitle == null:
		return
	var col: Node = _subtitle.get_parent()
	for i in range(_subtitle.get_index() + 1, col.get_child_count()):
		var c := col.get_child(i) as Control
		if c == null:
			continue
		if on:
			if c.has_meta(&"detent_visible"):
				c.visible = bool(c.get_meta(&"detent_visible"))
				c.remove_meta(&"detent_visible")
		elif not c.has_meta(&"detent_visible"):
			c.set_meta(&"detent_visible", c.visible)
			c.visible = false


## "Teklif ver": cancels a pending confirm; offers between players come with trading
## (Phase 6), so until then it says so instead of pretending.
func _on_offer() -> void:
	if confirming:
		confirming = false
		_refresh_buttons()
		return
	if others_building(info) and social != null and not public_card.is_empty():
		var mine: Variant = public_card.get("my_offer")
		if mine is Dictionary:
			_set_message("Bu binaya %s Akçe teklifin var. Profil → Teklifler'den geri çekebilirsin." % PropertyInfo.group_thousands(int((mine as Dictionary).get("amount", 0))), "info")
			return
		var b: Dictionary = public_card.get("offer_bounds", {})
		_offer_box.visible = not _offer_box.visible
		if _offer_box.visible:
			_offer_edit.text = str(int(b.get("min", 0)))
			_set_message("Teklif %s – %s Akçe olabilir. Akçe, sahibi karar verene kadar emanette durur (48 saat)." % [
				PropertyInfo.group_thousands(int(b.get("min", 0))), PropertyInfo.group_thousands(int(b.get("max", 0)))], "info")
		_place_attribution.call_deferred()
		return
	if info != null and info.owned and not info.owned_by_me:
		_set_message("Teklif vermek için sunucuya bağlan.")
		return
	_set_message("Teklif, başka oyuncuların binaları için. Bu bina şehirden satılık: \"Satın al\".", "info")


func _on_focus() -> void:
	if confirming:
		confirming = false
		_refresh_buttons()
	if camera != null and info != null:
		camera.focus_on_aabb(info.bounds)


## "Satın al" (first tap asks to confirm) and "Onayla" (second tap buys).
func _on_buy() -> void:
	if others_building(info) and social != null and not public_card.is_empty():
		await _on_others_buy()
		return
	if info != null and info.owned_by_me and not info.property_id.is_empty():
		UiFx.tick()
		business_requested.emit(info.property_id)
		return
	if info == null or purchases == null or buying or not info.can_buy():
		return
	if not confirming:
		confirming = true
		if confirm_dialog != null:
			var bal: int = wallet.state.balance if wallet != null and wallet.state != null else -1
			confirm_dialog.ask(info, bal)
		else:
			_set_message("%s Akçe ile satın alınsın mı?" % PropertyInfo.group_thousands(info.price), "info")
		_refresh_buttons()
		return
	confirming = false
	buying = true
	UiFx.tick()
	_refresh_buttons()
	var p: PropertyInfo = info
	var r: Dictionary = await purchases.purchase(p.property_id, p.price)
	buying = false
	if p != info:
		return  # the player moved on; the server's answer still holds
	match str(r["result"]):
		"ok":
			p.mark_bought(int(r.get("income_per_hour", 0)))
			if wallet != null:
				wallet.apply_balance(int(r.get("balance", 0)))
			if lookup != null:
				lookup.forget(p)
			bought.emit(p)
		"price_changed":
			p.price = int(r.get("price", p.price))
		"already_owned":
			p.owned = true
			p.listing = "owned"
		"not_for_sale":
			p.listing = "not_for_sale"
	_set_message(PurchaseService.message_for(r), "good" if str(r["result"]) == "ok" else "bad")
	show_info(p)


## Another player's building: buy its listing (two taps) or like it.
func _on_others_buy() -> void:
	var p: PropertyInfo = info
	var l: Variant = public_card.get("listing")
	if l is Dictionary:
		if not confirming:
			confirming = true
			_set_message("%s Akçe ile ilandan satın alınsın mı?" % PropertyInfo.group_thousands(int((l as Dictionary).get("price", 0))), "info")
			_refresh_buttons()
			return
		confirming = false
		buying = true
		_refresh_buttons()
		var r: Dictionary = await social.buy_listing(str((l as Dictionary)["listing_id"]), int((l as Dictionary)["price"]))
		buying = false
		if p != info:
			return
		if str(r["result"]) == "ok":
			p.mark_bought(p.income_per_hour)
			if wallet != null and r.has("balance"):
				wallet.apply_balance(int(r["balance"]))
			if lookup != null:
				lookup.forget(p)
			public_card = {}
			bought.emit(p)
			_set_message("Satın alındı! Bina ve işletmesi artık senin.", "good")
		else:
			_set_message(SocialService.message_for(r))
		show_info(p)
		return
	if bool(public_card.get("liked_today", false)):
		return
	UiFx.tick()
	var lr: Dictionary = await social.like(p.property_id)
	if p != info:
		return
	if str(lr["result"]) == "ok":
		public_card["liked_today"] = true
		public_card["likes"] = int(lr.get("likes", int(public_card.get("likes", 0)) + 1))
		_set_message("Beğendin! Sahibine bahşiş gitti." if int(lr.get("tip", 0)) > 0 else "Beğendin!", "good")
	else:
		_set_message(SocialService.message_for(lr))
	show_info(p)


func _on_send_offer() -> void:
	var p: PropertyInfo = info
	if p == null or social == null:
		return
	var amount: int = int(_offer_edit.text.replace(".", "").strip_edges())
	_offer_send.disabled = true
	var r: Dictionary = await social.make_offer(p.property_id, amount)
	_offer_send.disabled = false
	if p != info:
		return
	if str(r["result"]) == "ok":
		_offer_box.visible = false
		if wallet != null and r.has("balance"):
			wallet.apply_balance(int(r["balance"]))
		public_card["my_offer"] = {"offer_id": r.get("offer_id"), "amount": amount}
		_set_message("Teklifin gönderildi: %s Akçe emanette. Sahibi 48 saat içinde karar verir." % PropertyInfo.group_thousands(amount), "good")
	else:
		_set_message(SocialService.message_for(r))
	show_info(p)


## Result, hint and error lines float in a [UiToast] above the map instead of
## growing the sheet (Kaan, 17 Dec 2026). [param kind]: "good", "bad" or "info".
func _set_message(text: String, kind: String = "bad") -> void:
	UiToast.of(self).say(text, kind)


func _refresh_buttons() -> void:
	var p: PropertyInfo = info
	var can: bool = p != null and purchases != null and p.can_buy()
	var mine: bool = p != null and p.owned_by_me and not p.property_id.is_empty()
	var others: bool = others_building(p) and social != null and not public_card.is_empty()
	_buy.disabled = (not can and not mine and not others) or buying
	_buy.icon = COIN
	if others and not buying:
		var l: Variant = public_card.get("listing")
		_buy.icon = COIN if l is Dictionary else null
		if l is Dictionary:
			_buy.text = "Onayla" if confirming else PropertyInfo.group_thousands(int((l as Dictionary).get("price", 0)))
		else:
			var liked: bool = bool(public_card.get("liked_today", false))
			_buy.text = "Beğenildi" if liked else "Beğen"
			_buy.disabled = liked
		_offer.text = "Teklifin var" if public_card.get("my_offer") is Dictionary else "Teklif ver"
		_center_buy()
		return
	if buying:
		_buy.text = "Satın alınıyor…"
	elif confirming and can:
		_buy.text = "Onayla"
	elif mine:
		_buy.text = "İşletmem"
	elif p != null and p.owned_by_me:
		_buy.text = "Senin"
	else:
		_buy.text = "Satın al"
	_offer.text = "Vazgeç" if confirming and can else "Teklif ver"
	_center_buy()
	if not confirming and UiToast.of(self).message().ends_with("satın alınsın mı?"):
		_set_message("")


## Centres the coin and the label together (Button centres only the text).
func _center_buy() -> void:
	var font: Font = _buy.get_theme_font("font")
	var px: int = _buy.get_theme_font_size("font_size")
	var group: float = 40.0 + float(UiTheme.SPACE_S) + font.get_string_size(_buy.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var left: float = maxf(float(UiTheme.SPACE_M), (_buy.size.x - group) * 0.5)
	left = roundf(left)
	# Only touch the boxes when the margin really changes: a stylebox change resizes the button,
	# and resized calls this again (an endless loop in headless tests otherwise).
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:  # its own boxes (style_button)
		var sb := _buy.get_theme_stylebox(st) as StyleBoxFlat
		if sb != null and (absf(sb.content_margin_left - left) > 0.5 or sb.content_margin_right != float(UiTheme.SPACE_M)):
			sb.content_margin_left = left
			sb.content_margin_right = float(UiTheme.SPACE_M)


func _set_chip(text: String) -> void:
	_chip.text = text
	_chip_box.visible = not text.is_empty()
	var c: Array = CHIP_COLORS.get(text, [UiTheme.FILL, UiTheme.SUBTLE])
	var sb := _box(c[0], 18)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	_chip_box.add_theme_stylebox_override("panel", sb)
	_chip.add_theme_color_override("font_color", c[1])


func _place_attribution() -> void:
	if attribution == null:
		return
	var lift: float = size.y + maxf(0.0, base_lift - NAV_OVERLAP) if visible else base_lift
	attribution.offset_bottom = _attr_bottom - lift
	attribution.offset_top = _attr_top - lift


func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	_sheet_style = UiTheme.sheet()
	add_theme_stylebox_override("panel", _sheet_style)
	get_viewport().size_changed.connect(_apply_insets)
	_apply_insets()

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 18)
	add_child(col)

	_close = Button.new()
	_close.name = "Close"
	_close.flat = true
	_close.focus_mode = Control.FOCUS_NONE
	_close.tooltip_text = "Kapat"
	_close.custom_minimum_size = Vector2(160, 28)
	_close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	for st in ["normal", "hover", "pressed", "focus"]:
		_close.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	_close.mouse_filter = Control.MOUSE_FILTER_IGNORE  # the sheet handles taps and drags
	col.add_child(_close)
	var handle := Panel.new()
	handle.add_theme_stylebox_override("panel", _box(Color(0.12, 0.16, 0.27, 0.18), 4))
	handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	handle.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	handle.offset_left = -40
	handle.offset_right = 40
	handle.offset_top = -4
	handle.offset_bottom = 4
	_close.add_child(handle)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(head)
	_title = _label(UiTheme.FONT_LARGE, NAVY, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_chip_box = PanelContainer.new()
	_chip_box.name = "Status"
	_chip_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_chip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_chip_box)
	_chip = _label(UiTheme.FONT_BODY - 2, NAVY, true)
	_chip_box.add_child(_chip)

	_subtitle = _label(UiTheme.FONT_BODY, GREY)
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_subtitle)

	_cards = HBoxContainer.new()
	_cards.name = "Cards"
	_cards.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(_cards)
	_price = _stat(_cards, "Fiyat")
	_price.name = "Price"
	_price_bone = _value_bone(_price, 0.8)
	_income = _stat(_cards, "Tahmini gelir")
	_income.name = "Income"
	_income_bone = _value_bone(_income, 0.65)
	_tourist = _stat(_cards, "Turistik bölge")
	_tourist.name = "Tourist"

	_ownership = _label(UiTheme.FONT_CAPTION + 2, GREY)
	_ownership.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_ownership)
	_sale_bone = UiKit.bone_line(0.6, 14)
	_sale_bone.name = "SaleSkeleton"
	_sale_bone.visible = false
	col.add_child(_sale_bone)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(actions)
	_buy = _button("Satın al", true)
	_buy.name = "Buy"
	_buy.icon = COIN
	_buy.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_buy.resized.connect(_center_buy)
	_buy.add_theme_constant_override("icon_max_width", 40)
	_buy.add_theme_constant_override("h_separation", UiTheme.SPACE_S)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		_buy.add_theme_color_override(st, Color.WHITE)
	_buy.add_theme_color_override("icon_disabled_color", Color(1, 1, 1, 0.55))
	_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buy.size_flags_stretch_ratio = 1.3
	_buy.disabled = true
	_buy.tooltip_text = "Satın alma için oyun sunucusu gerekiyor."
	_buy.pressed.connect(_on_buy)
	actions.add_child(_buy)
	_offer = _button("Teklif ver", false)
	_offer.name = "Offer"
	_offer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offer.pressed.connect(_on_offer)
	UiTheme.style_button(_offer, "ghost", 30)
	_offer.add_theme_font_override("font", _bold_font())
	actions.add_child(_offer)
	_focus = _button("", false)
	_focus.name = "Focus"
	_focus.tooltip_text = "Odakla"
	_focus.icon = FOCUS_ICON
	_focus.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_focus.add_theme_constant_override("icon_max_width", 44)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		_focus.add_theme_color_override(st, NAVY)
	_focus.custom_minimum_size.x = 92
	_focus.pressed.connect(_on_focus)
	UiTheme.style_button(_focus, "ghost", 30)
	_focus.add_theme_font_override("font", _bold_font())
	actions.add_child(_focus)

	_offer_box = HBoxContainer.new()
	_offer_box.name = "OfferBox"
	_offer_box.visible = false
	_offer_box.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(_offer_box)
	_offer_edit = LineEdit.new()
	_offer_edit.name = "OfferAmount"
	_offer_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_offer_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offer_edit.custom_minimum_size = Vector2(0, UiTheme.TOUCH_MIN)
	_offer_box.add_child(_offer_edit)
	_offer_send = _button("Teklifi gönder", true)
	_offer_send.name = "OfferSend"
	_offer_send.pressed.connect(_on_send_offer)
	_offer_box.add_child(_offer_send)

	var foot := HBoxContainer.new()
	foot.name = "SourceRow"
	foot.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(foot)
	_source = _label(18, GREY)
	_source.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_source.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_source)
	# §22.3: report a business name or the building (real owner asks for removal).
	_report = Button.new()
	_report.name = "Report"
	_report.text = "Bildir"
	_report.flat = true
	_report.focus_mode = Control.FOCUS_NONE
	_report.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_report.add_theme_font_size_override("font_size", 18)
	_report.add_theme_color_override("font_color", GREY)
	_report.visible = false
	_report.pressed.connect(_on_report)
	foot.add_child(_report)


func _stat(parent: Container, caption: String) -> Label:
	var tile := PanelContainer.new()
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := _box(TILE, 18)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_S
	sb.content_margin_top = UiTheme.SPACE_S
	sb.content_margin_bottom = UiTheme.SPACE_S
	tile.add_theme_stylebox_override("panel", sb)
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(tile)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(v)
	var cap := _label(UiTheme.FONT_CAPTION, GREY)
	cap.text = caption
	cap.clip_text = true
	cap.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(cap)
	# Equal-width cards: values shrink with "…" instead of widening their card.
	var value := _label(UiTheme.FONT_CALLOUT - 2, NAVY, true)
	value.clip_text = true
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(value)
	return value


## Skeleton bar next to a card's [param value] label, as tall as its text line.
func _value_bone(value: Label, ratio: float) -> HBoxContainer:
	var bone: HBoxContainer = UiKit.bone_line(ratio, UiTheme.FONT_CALLOUT - 6)
	bone.name = value.name + "Skeleton"
	bone.custom_minimum_size.y = maxf(value.get_combined_minimum_size().y, UiTheme.FONT_CALLOUT)
	bone.alignment = BoxContainer.ALIGNMENT_CENTER
	bone.visible = false
	value.get_parent().add_child(bone)
	return bone


func _label(px: int, color: Color, bold: bool = false) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_font_override("font", _bold_font())
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 92)
	UiTheme.style_button(b, "primary" if primary else "secondary", 30)
	b.add_theme_font_override("font", _bold_font())
	UiFx.attach_press(b)
	return b


## Heavier cut of the UI font for titles, values and buttons (shared with [UiTheme]).
static func _bold_font() -> FontVariation:
	return UiTheme.bold_font()


## Keeps the sheet's content clear of the home indicator and rounded corners, and
## phone-width on tablets.
func _apply_insets() -> void:
	var ins: Vector4 = UiTheme.current_insets(self)
	var side: float = UiTheme.page_side(get_viewport_rect().size.x)
	_sheet_style.content_margin_left = maxf(side, ins.x + UiTheme.SPACE_L)
	_sheet_style.content_margin_right = maxf(side, ins.z + UiTheme.SPACE_L)
	# Above the tab bar the bar already keeps the home indicator clear.
	_margin_bottom = float(UiTheme.SPACE_L) + NAV_OVERLAP if base_lift > 0.0 else UiTheme.SPACE_XL + ins.w
	_sheet_style.content_margin_bottom = _margin_bottom + maxf(0.0, -_drag_d)


static func _box(color: Color, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	return sb
