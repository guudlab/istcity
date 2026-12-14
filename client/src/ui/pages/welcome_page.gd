class_name WelcomePage
extends Control
## First-launch screen "Şehre katıl" (all-screens mockup): teal hero with the
## iCityLive icon, wordmark and tagline, then a card with "E-posta ile devam et"
## and "Misafir olarak keşfet". The game already signs in anonymously in the
## background, so both paths lead to the same account; e-mail only links it.
## Apple/Google sign-in are not built and are not shown. Shown once per device.

## Emitted with "email" or "guest" when the player picks a path.
signal picked(how: String)

const HERO := Color("21b0a4")


func _ready() -> void:
	name = "WelcomePage"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group(MapInputBlockers.GROUP)
	_build()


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
	bg.color = HERO
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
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
	var logo := TextureRect.new()
	logo.texture = preload("res://assets/brand/icon_rounded.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(260, 260)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(logo)
	var name_l := UiKit.text("iCityLive", 64, Color.WHITE, true)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(name_l)
	var tag := UiKit.text("Gerçek İstanbul sokaklarında mülk al, işletmeni büyüt.", UiTheme.FONT_CALLOUT, Color(1, 1, 1, 0.92))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(tag)
	var mid := Control.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(mid)

	var card := PanelContainer.new()
	card.name = "JoinCard"
	card.add_theme_stylebox_override("panel", UiTheme.card())
	col.add_child(card)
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
