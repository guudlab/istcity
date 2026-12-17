class_name NameSheet
extends Control
## "Oyuncu adı" card (Kaan, 17 Dec 2026: the player name should not be a bare field
## that drops open under the Profil list). Tapping the "Oyuncu adı" row opens this
## modal card: a live avatar preview with the name's initials, one large field with a
## character counter, a hint line that checks the name as it is typed (the server's
## rules from §18.1: 3–20 characters, letters, digits, space, _ and .), and "Vazgeç" /
## "Kaydet". The hint line keeps a fixed height, so the card never jumps while typing.
## Saving goes to the server ([SocialService.set_name]); the server decides.

## Emitted with the server's profile answer after a successful save.
signal saved(profile: Dictionary)

const MIN_LEN: int = 3
const MAX_LEN: int = 20
const RULES: String = "3–20 karakter: harf, rakam, boşluk, _ ve ."
const NOTE: String = "İlk ad ücretsiz; sonra haftada bir değiştirilebilir."
const AVATAR_PX: int = 96
## Height kept for the hint line (two lines of caption text).
const HINT_H: float = 72.0

## Phase 6 social service; null offline.
var social: SocialService
## The name the player has now ("" = none yet).
var current: String = ""

var _card: PanelContainer
var _avatar_box: Control
var _field: LineEdit
var _count: Label
var _hint: Label
var _save: Button
var _cancel: Button


func _ready() -> void:
	name = "NameSheet"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


## Cleans [param raw] like the server does: trimmed, runs of spaces made single.
static func clean(raw: String) -> String:
	var out: String = ""
	var space: bool = false
	for ch: String in raw.strip_edges():
		if ch == " " or ch == "\t" or ch == "\n":
			space = true
			continue
		if space and not out.is_empty():
			out += " "
		space = false
		out += ch
	return out


## Why [param raw] cannot be a player name, or "" when it can (pure, for tests).
## Blocked words are checked only by the server.
static func problem(raw: String) -> String:
	var n: String = clean(raw)
	if n.length() < MIN_LEN:
		return "En az %d karakter olmalı." % MIN_LEN
	if n.length() > MAX_LEN:
		return "En fazla %d karakter olabilir." % MAX_LEN
	var has_letter: bool = false
	for ch: String in n:
		var letter: bool = ch.to_upper() != ch.to_lower()
		has_letter = has_letter or letter
		if not letter and not ch.is_valid_int() and not ch in [" ", "_", "."]:
			return "\"%s\" olmaz. Sadece harf, rakam, boşluk, _ ve . kullan." % ch
	if not has_letter:
		return "En az bir harf olmalı."
	return ""


## Up to two initials for [param n] ("Galata Kaan" → "GK", "kaan" → "KA"); "?" when empty.
static func initials_of(n: String) -> String:
	var words: PackedStringArray = []
	for w: String in clean(n).replace("_", " ").replace(".", " ").split(" ", false):
		words.append(w)
	if words.is_empty():
		return "?"
	var s: String = words[0].left(1) + words[1].left(1) if words.size() >= 2 else words[0].left(2)
	return _upper_tr(s)


## Turkish upper case for initials (i → İ, ı → I).
static func _upper_tr(s: String) -> String:
	return s.replace("i", "İ").replace("ı", "I").to_upper()


## Opens the card with the player's [param name_now] in the field.
func open(name_now: String) -> void:
	current = name_now
	_field.text = name_now
	_field.caret_column = name_now.length()
	_set_busy(false)
	_on_text("")
	_card.visible = true
	_field.grab_focus.call_deferred()


## Closes the card.
func close() -> void:
	_field.release_focus()
	_card.visible = false


## The floating card (main.gd and tests use it).
func card() -> PanelContainer:
	return _card


func _on_text(_t: String) -> void:
	var n: String = clean(_field.text)
	_count.text = "%d/%d" % [_field.text.length(), MAX_LEN]
	UiPage.clear(_avatar_box)
	_avatar_box.add_child(UiKit.avatar(initials_of(n), AVATAR_PX, UiKit.avatar_color(n) if not n.is_empty() else UiTheme.FILL_PRESSED))
	var why: String = problem(n)
	if n.is_empty():
		_show_hint(RULES, UiTheme.SUBTLE)
	elif n == current:
		_show_hint("Şu anki adın bu.", UiTheme.SUBTLE)
	elif not why.is_empty():
		_show_hint(why, UiTheme.CORAL)
	else:
		_show_hint("Uygun görünüyor. Sohbette ve sıralamada böyle görünecek.", UiTheme.SUCCESS)
	if not ButtonSpinner.is_spinning(_save):
		_save.disabled = not why.is_empty() or n == current


func _show_hint(t: String, color: Color) -> void:
	_hint.text = t
	_hint.add_theme_color_override("font_color", color)


func _on_save() -> void:
	var n: String = clean(_field.text)
	if not problem(n).is_empty() or n == current or ButtonSpinner.is_spinning(_save):
		return
	if social == null:
		_show_hint("Sunucuya bağlı değil.", UiTheme.CORAL)
		return
	UiFx.tick()
	_set_busy(true)
	var r: Dictionary = await social.set_name(n)
	_set_busy(false)
	if str(r.get("result", "")) == "ok":
		current = n
		close()
		UiToast.of(self).say("Adın kaydedildi: %s" % n, "good")
		saved.emit(r)
	else:
		_show_hint(SocialService.message_for(r), UiTheme.CORAL)
		_save.disabled = true


func _set_busy(busy: bool) -> void:
	if busy:
		ButtonSpinner.start(_save)
	elif ButtonSpinner.is_spinning(_save):
		ButtonSpinner.stop(_save)
	_cancel.disabled = busy
	_field.editable = not busy


func _build() -> void:
	_card = PanelContainer.new()
	_card.name = "NameCard"
	_card.visible = false
	_card.add_to_group(MapInputBlockers.GROUP)
	add_child(_card)
	UiTheme.frame_card(_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTheme.SPACE_M)
	_card.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTheme.SPACE_M)
	col.add_child(head)
	_avatar_box = CenterContainer.new()
	_avatar_box.name = "Preview"
	_avatar_box.custom_minimum_size = Vector2(AVATAR_PX, AVATAR_PX)
	_avatar_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_avatar_box)
	var titles := VBoxContainer.new()
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override("separation", 2)
	head.add_child(titles)
	titles.add_child(UiTheme.title_label("Oyuncu adı"))
	var sub := UiKit.text("Sohbette, pazarda ve sıralamada bu adla görünürsün.", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(sub)

	# The field: one rounded box with the text and a live counter inside it.
	var box := PanelContainer.new()
	box.name = "FieldBox"
	var sb := UiTheme.box(UiTheme.FILL, UiTheme.RADIUS_M)
	sb.content_margin_left = UiTheme.SPACE_M
	sb.content_margin_right = UiTheme.SPACE_M
	box.add_theme_stylebox_override("panel", sb)
	col.add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTheme.SPACE_S)
	box.add_child(row)
	_field = LineEdit.new()
	_field.name = "NameField"
	_field.placeholder_text = "Adını yaz"
	_field.max_length = MAX_LEN
	_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field.custom_minimum_size = Vector2(0, 88)
	_field.add_theme_font_size_override("font_size", UiTheme.FONT_TITLE)
	_field.add_theme_font_override("font", UiTheme.bold_font())
	_field.add_theme_color_override("font_color", UiTheme.NAVY)
	var flat := StyleBoxEmpty.new()
	for st in ["normal", "focus", "read_only"]:
		_field.add_theme_stylebox_override(st, flat)
	_field.text_changed.connect(_on_text)
	_field.text_submitted.connect(func(_t: String) -> void: _on_save())
	row.add_child(_field)
	_count = UiKit.text("0/%d" % MAX_LEN, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE, true)
	_count.name = "Count"
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_count)

	_hint = UiKit.text("", UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE, true)
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size = Vector2(0, HINT_H)
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	col.add_child(_hint)
	var note := UiKit.text(NOTE, UiTheme.FONT_CAPTION + 2, UiTheme.SUBTLE)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(note)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", UiTheme.SPACE_S)
	col.add_child(actions)
	_cancel = Button.new()
	_cancel.name = "Cancel"
	_cancel.text = "Vazgeç"
	_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_button(_cancel, "secondary")
	UiFx.attach_press(_cancel)
	_cancel.pressed.connect(close)
	actions.add_child(_cancel)
	_save = Button.new()
	_save.name = "Save"
	_save.text = "Kaydet"
	_save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_button(_save, "primary")
	_save.add_theme_font_override("font", UiTheme.bold_font())
	UiFx.attach_press(_save)
	_save.pressed.connect(_on_save)
	actions.add_child(_save)
	_on_text("")
