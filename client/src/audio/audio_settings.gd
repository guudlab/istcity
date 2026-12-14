class_name AudioSettings
extends RefCounted
## The player's sound choices (Ayarlar → Ses): music, effects and ambience volume
## (0..1) and a mute switch for all sound. Pure; saved in [constant PATH].

const PATH: String = "user://audio.cfg"
## Below this a slider counts as off (the bus is muted, not just quiet).
const SILENT: float = 0.01

var music: float = 0.6
var sfx: float = 0.8
var ambience: float = 0.5
## True mutes everything (the "Ses" switch is off).
var muted: bool = false


## Bus volume in dB for a 0..1 slider value; -80 dB (and muted) at 0.
static func to_db(linear: float) -> float:
	if linear < SILENT:
		return -80.0
	return linear_to_db(clampf(linear, 0.0, 1.0))


## Loads saved choices from [param path]; defaults when there is no file.
static func load_from(path: String = PATH) -> AudioSettings:
	var s := AudioSettings.new()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return s
	s.music = clampf(float(cfg.get_value("audio", "music", s.music)), 0.0, 1.0)
	s.sfx = clampf(float(cfg.get_value("audio", "sfx", s.sfx)), 0.0, 1.0)
	s.ambience = clampf(float(cfg.get_value("audio", "ambience", s.ambience)), 0.0, 1.0)
	s.muted = bool(cfg.get_value("audio", "muted", s.muted))
	return s


## Saves the choices to [param path].
func save(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("audio", "music", music)
	cfg.set_value("audio", "sfx", sfx)
	cfg.set_value("audio", "ambience", ambience)
	cfg.set_value("audio", "muted", muted)
	cfg.save(path)
