class_name WelcomePage
extends Control
## First-launch screen "Şehre katıl" (all-screens mockup): teal hero with the
## iCityLive icon, wordmark and tagline, then a card with "E-posta ile devam et"
## and "Misafir olarak keşfet". The game already signs in anonymously in the
## background, so both paths lead to the same account; e-mail only links it.
## Apple/Google sign-in are not built and are not shown. Shown once per device.
## Motion (Kaan, 14 Dec 2026): a living background (gradient, drifting light, a
## faint isometric street grid), Akçe coins floating up, the logo landing with a
## bounce and then bobbing, the wordmark rising letter by letter and the card
## springing in. All of it is skipped with [member UiFx.reduce_motion].

## Emitted with "email" or "guest" when the player picks a path.
signal picked(how: String)

const HERO := Color("21b0a4")
const BG_SHADER := preload("res://src/ui/shaders/welcome_bg.gdshader")
const COIN := preload("res://assets/icons/ui/akce_coin.svg")
## Floating coins in the background.
const COINS: int = 7

var _bg_mat: ShaderMaterial
var _logo_box: Control
var _logo: TextureRect
var _letters: Array[Label] = []
var _tag: Label
var _card: PanelContainer
var _coins: Control


func _ready() -> void:
	name = "WelcomePage"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	_build()
	resized.connect(_on_resized)
	_on_resized()
	if not UiFx.reduce_motion:
		_intro.call_deferred()


func _pick(how: String) -> void:
	UiFx.tick()
	UiFx.set_welcomed()
	picked.emit(how)
	if UiFx.reduce_motion:
		queue_free()
		return
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.25)
	tw.tween_callback(queue_free)


func _build() -> void:
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = HERO
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_mat = ShaderMaterial.new()
	_bg_mat.shader = BG_SHADER
	_bg_mat.set_shader_parameter("speed", 0.0 if UiFx.reduce_motion else 1.0)
	bg.material = _bg_mat
	add_child(bg)
	_coins = Control.new()
	_coins.name = "Coins"
	_coins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_coins.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_coins)
	var ins: Vector4 = UiTheme.current_insets(self)
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left", UiTheme.SPACE_L + int(ins.x))
	m.add_theme_constant_override("margin_right", UiTheme.SPACE_L + int(ins.z))
	m.add_theme_constant_override("margin_top", UiTheme.SPACE_XL + int(ins.y))
	m.add_theme_constant_override("margin_bottom", UiTheme.SPACE_L + int(ins.w))
	add_child(m)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTheme.SPACE_L)
	m.add_child(col)
	var top := Control.new()
	top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(top)
	# The logo sits in a fixed box so it can bob without moving the layout.
	_logo_box = Control.new()
	_logo_box.custom_minimum_size = Vector2(260, 260)
	_logo_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_logo_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_logo_box)
	var logo := TextureRect.new()
	logo.name = "Logo"
	logo.texture = preload("res://assets/brand/icon_rounded.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo_box.add_child(logo)
	_logo = logo
	# Wordmark as single letters so they can rise one after another.
	var word := HBoxContainer.new()
	word.name = "Wordmark"
	word.alignment = BoxContainer.ALIGNMENT_CENTER
	word.add_theme_constant_override("separation", 0)
	word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(word)
	for ch in "iCityLive":
		var l := UiKit.text(ch, 64, Color.WHITE, true)
		word.add_child(l)
		_letters.append(l)
	var tag := UiKit.text("Gerçek İstanbul sokaklarında mülk al, işletmeni büyüt.", UiTheme.FONT_CALLOUT, Color(1, 1, 1, 0.92))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(tag)
	_tag = tag
	var mid := Control.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(mid)

	var card := PanelContainer.new()
	card.name = "JoinCard"
	card.add_theme_stylebox_override("panel", UiTheme.card())
	col.add_child(card)
	_card = card
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UiTheme.SPACE_M)
	card.add_child(v)
	v.add_child(UiTheme.title_label("Şehre katıl"))
	var email := Button.new()
	email.name = "Email"
	email.text = "E-posta ile devam et"
	email.icon = UiKit.icon("mail_01")
	UiTheme.style_button(email, "primary")
	email.add_theme_constant_override("icon_max_width", 36)
	email.add_theme_font_override("font", UiTheme.bold_font())
	email.pressed.connect(_pick.bind("email"))
	UiFx.attach_press(email)
	v.add_child(email)
	var guest := Button.new()
	guest.name = "Guest"
	guest.text = "Misafir olarak keşfet"
	UiTheme.style_button(guest, "ghost")
	guest.add_theme_font_override("font", UiTheme.bold_font())
	guest.pressed.connect(_pick.bind("guest"))
	UiFx.attach_press(guest)
	v.add_child(guest)
	var note := UiTheme.caption_label("Misafir olarak da mülk alabilirsin. E-posta bağlarsan hesabın telefon değişince de kalır.", UiTheme.FONT_CAPTION + 2)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(note)
	var credit := UiTheme.caption_label("Harita verisi " + AppConfig.OSM_ATTRIBUTION, UiTheme.FONT_CAPTION - 2)
	credit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(credit)


func _on_resized() -> void:
	if _bg_mat != null and size.x > 0.0:
		_bg_mat.set_shader_parameter("rect_size", size)


## Entrance: logo lands with a bounce, letters rise one by one, tagline fades in,
## the card springs up; then the logo bobs and coins float in the background.
func _intro() -> void:
	if not is_inside_tree():
		return
	_logo.pivot_offset = _logo_box.custom_minimum_size * 0.5
	_logo.scale = Vector2(0.4, 0.4)
	_logo.modulate.a = 0.0
	var tw := create_tween().set_parallel()
	tw.tween_property(_logo, "scale", Vector2.ONE, 0.7).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(_logo, "modulate:a", 1.0, 0.35)
	for i in _letters.size():
		var l: Label = _letters[i]
		l.modulate.a = 0.0
		l.pivot_offset = Vector2(l.size.x * 0.5, l.size.y)
		l.scale = Vector2(1.0, 0.2)
		var d: float = 0.35 + 0.045 * float(i)
		tw.tween_property(l, "modulate:a", 1.0, 0.3).set_delay(d)
		tw.tween_property(l, "scale", Vector2.ONE, 0.45).set_delay(d).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tag.modulate.a = 0.0
	tw.tween_property(_tag, "modulate:a", 1.0, 0.5).set_delay(0.85)
	_card.modulate.a = 0.0
	_card.pivot_offset = Vector2(_card.size.x * 0.5, _card.size.y)
	_card.scale = Vector2(0.92, 0.92)
	tw.tween_property(_card, "modulate:a", 1.0, 0.4).set_delay(1.0)
	tw.tween_property(_card, "scale", Vector2.ONE, 0.55).set_delay(1.0).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(_idle)
	_spawn_coins()


func _idle() -> void:
	# Gentle bob of the logo inside its box (the layout never moves).
	var bob := create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	bob.tween_method(_set_logo_y, 0.0, -12.0, 1.4)
	bob.tween_method(_set_logo_y, -12.0, 0.0, 1.4)


func _set_logo_y(y: float) -> void:
	_logo.offset_top = y
	_logo.offset_bottom = y


func _spawn_coins() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in COINS:
		var c := TextureRect.new()
		c.texture = COIN
		c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var s: float = rng.randf_range(34.0, 64.0)
		c.size = Vector2(s, s)
		c.pivot_offset = c.size * 0.5
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		c.modulate.a = 0.0
		_coins.add_child(c)
		_coin_loop(c, rng.randf(), rng.randf_range(5.0, 8.0), rng.randf_range(0.0, 4.0))


## One coin's endless rise from the lower half to the top, fading in and out.
func _coin_loop(c: TextureRect, x01: float, secs: float, delay: float) -> void:
	var h: float = size.y if size.y > 0.0 else get_viewport_rect().size.y
	var w: float = size.x if size.x > 0.0 else get_viewport_rect().size.x
	# Coins rise along the sides, never across the wordmark and tagline.
	var x: float = lerpf(w * 0.03, w * 0.2, x01 * 2.0) if x01 < 0.5 else lerpf(w * 0.8, w * 0.97, (x01 - 0.5) * 2.0)
	c.position = Vector2(minf(x, w - c.size.x), h * 0.62)
	c.rotation = 0.0
	var tw := c.create_tween().set_loops()
	tw.tween_interval(delay)
	tw.tween_callback(func() -> void:
		c.position.y = h * 0.62
		c.rotation = 0.0)
	tw.tween_property(c, "modulate:a", 0.55, secs * 0.2)
	tw.parallel().tween_property(c, "position:y", h * 0.04, secs).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(c, "rotation", TAU * (0.5 if x01 > 0.5 else -0.5), secs)
	tw.parallel().tween_property(c, "modulate:a", 0.0, secs * 0.3).set_delay(secs * 0.7)
