class_name UiFx
extends RefCounted
## Small motion and haptic touches (UI/UX pass): a press "squish" with a light
## haptic tick, cards that pop in, sheets that slide up. Every effect is short
## (< 0.3 s), never blocks input, and is skipped when [member reduce_motion] is on.

## Set true to skip animations (accessibility; also used by tests).
static var reduce_motion: bool = false
## Set false to never vibrate.
static var haptics: bool = true

const PRESS_SCALE: float = 0.96
const POP_S: float = 0.22
const SLIDE_S: float = 0.28
const POP_OUT_S: float = 0.16
const TEXT_IN_S: float = 0.24


## Light haptic tick on phones (no-op elsewhere) and the tap sound.
static func tick() -> void:
	Sfx.play(&"tap")
	if haptics and OS.has_feature("mobile"):
		Input.vibrate_handheld(10, 0.35)


## Makes [param b] shrink slightly while pressed and tick on release.
static func attach_press(b: BaseButton) -> void:
	b.button_down.connect(func() -> void: _scale_to(b, PRESS_SCALE, 0.08))
	b.button_up.connect(func() -> void: _scale_to(b, 1.0, 0.12))
	b.pressed.connect(tick)
	b.resized.connect(func() -> void: b.pivot_offset = b.size * 0.5)
	b.pivot_offset = b.size * 0.5


## Fades and scales [param c] in from 94 % (call right after making it visible).
static func pop_in(c: Control) -> void:
	if reduce_motion or not c.is_inside_tree():
		c.modulate.a = 1.0
		c.scale = Vector2.ONE
		return
	c.pivot_offset = Vector2(c.size.x * 0.5, 0.0)
	c.modulate.a = 0.0
	c.scale = Vector2(0.94, 0.94)
	var tw := c.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "modulate:a", 1.0, POP_S)
	tw.tween_property(c, "scale", Vector2.ONE, POP_S)


## Sets [param l]'s text; new non-empty text fades in with a slight lift instead
## of appearing at once (status, error and info lines). Clearing is immediate.
## Unchanged text does nothing, so repeated calls do not flicker.
static func show_text(l: Label, t: String) -> void:
	if l == null:
		return
	if t == l.text and (t.is_empty() or l.visible):
		return
	l.text = t
	if t.is_empty():
		return
	l.visible = true
	if reduce_motion or not l.is_inside_tree():
		l.modulate.a = 1.0
		return
	l.modulate.a = 0.0
	l.pivot_offset = Vector2(0.0, l.size.y * 0.5)
	l.scale = Vector2(0.98, 0.98)
	var tw := l.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "modulate:a", 1.0, TEXT_IN_S)
	tw.tween_property(l, "scale", Vector2.ONE, TEXT_IN_S)


## Gentle loading pulse on [param c] (skeleton feel for values still on their way):
## on = start (once), off = stop and restore full opacity.
static func pulse(c: CanvasItem, on: bool) -> void:
	var tw: Tween = c.get_meta(&"_ui_fx_pulse") if c.has_meta(&"_ui_fx_pulse") else null
	if not on:
		if tw != null:
			tw.kill()
			c.remove_meta(&"_ui_fx_pulse")
		c.modulate.a = 1.0
		return
	if tw != null and tw.is_valid() or reduce_motion or not c.is_inside_tree():
		return
	tw = c.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(c, "modulate:a", 0.45, 0.7)
	tw.tween_property(c, "modulate:a", 1.0, 0.7)
	c.set_meta(&"_ui_fx_pulse", tw)


## Marks a card that is playing its exit animation (see [method pop_out]).
const CLOSING_META: StringName = &"_ui_fx_closing"


## Exit animation for a card that was just hidden: shows it again, shrinks and
## fades it with its [param scrim], then hides both. The card stays drawn for
## [constant POP_OUT_S] seconds; the scrim stops taking taps at once.
static func pop_out(c: Control, scrim: CanvasItem = null) -> void:
	c.set_meta(CLOSING_META, true)
	c.visible = true
	c.pivot_offset = Vector2(c.size.x * 0.5, 0.0)
	var tw := c.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(c, "modulate:a", 0.0, POP_OUT_S)
	tw.tween_property(c, "scale", Vector2(0.96, 0.96), POP_OUT_S)
	if scrim != null:
		if scrim is Control:
			(scrim as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		tw.tween_property(scrim, "modulate:a", 0.0, POP_OUT_S)
	tw.chain().tween_callback(func() -> void:
		if c.has_meta(CLOSING_META):
			c.visible = false)


## Slides a bottom sheet [param c] (bottom-anchored, growing upwards) up from below
## its resting place. Moves the offsets, never [member Control.position], so the
## sheet keeps fitting its content while text re-wraps during the slide.
static func slide_up(c: Control) -> void:
	if reduce_motion or not c.is_inside_tree():
		c.modulate.a = 1.0
		return
	var rest: float = c.offset_bottom
	var drop: float = maxf(c.get_combined_minimum_size().y, 200.0) * 0.35
	var place := func(d: float) -> void:
		c.offset_bottom = rest + d
		c.offset_top = c.offset_bottom  # grows up to its minimum height again
	place.call(drop)
	c.modulate.a = 0.0
	var tw := c.create_tween().set_parallel().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tw.tween_method(place, drop, 0.0, SLIDE_S)
	tw.tween_property(c, "modulate:a", 1.0, SLIDE_S * 0.7)


static func _scale_to(c: Control, s: float, t: float) -> void:
	if reduce_motion or not c.is_inside_tree():
		return
	c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).tween_property(c, "scale", Vector2(s, s), t)


## Fades [param c] in (scrims, overlays).
static func fade_in(c: CanvasItem, t: float = 0.18) -> void:
	if reduce_motion or not c.is_inside_tree():
		c.modulate.a = 1.0
		return
	c.modulate.a = 0.0
	c.create_tween().tween_property(c, "modulate:a", 1.0, t)


const SETTINGS_PATH: String = "user://ui.cfg"


## Loads the motion/haptics choices and the first-launch flag from [constant SETTINGS_PATH].
static func load_settings(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	reduce_motion = bool(cfg.get_value("ui", "reduce_motion", reduce_motion))
	haptics = bool(cfg.get_value("ui", "haptics", haptics))


## Saves the motion/haptics choices (keeps the other keys).
static func save_settings(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("ui", "reduce_motion", reduce_motion)
	cfg.set_value("ui", "haptics", haptics)
	cfg.save(path)


## True once the welcome screen was dismissed on this device.
static func welcomed(path: String = SETTINGS_PATH) -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(path) == OK and bool(cfg.get_value("ui", "welcomed", false))


## Remembers that the welcome screen was dismissed.
static func set_welcomed(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("ui", "welcomed", true)
	cfg.save(path)
