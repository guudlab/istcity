class_name ReminderSettings
extends RefCounted
## The player's phone reminder choices (Ayarlar → Bildirimler, architecture §20.5): one
## switch per [constant ReminderPlanner.KINDS] kind, and whether the permission prompt
## was already shown. Saved in [constant PATH].

const PATH: String = "user://notifications.cfg"

## kind → on/off; a kind that is not here is on.
var enabled: Dictionary = {}
## True once the system permission prompt was shown (it is asked only once).
var asked: bool = false


## True when [param kind] is switched on.
func is_on(kind: String) -> bool:
	return bool(enabled.get(kind, true))


## Loads saved choices from [param path]; defaults (all on, not asked) without a file.
static func load_from(path: String = PATH) -> ReminderSettings:
	var s := ReminderSettings.new()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return s
	for kind: String in ReminderPlanner.KINDS:
		s.enabled[kind] = bool(cfg.get_value("kinds", kind, true))
	s.asked = bool(cfg.get_value("permission", "asked", false))
	return s


## Saves the choices to [param path].
func save(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	for kind: String in ReminderPlanner.KINDS:
		cfg.set_value("kinds", kind, is_on(kind))
	cfg.set_value("permission", "asked", asked)
	cfg.save(path)
