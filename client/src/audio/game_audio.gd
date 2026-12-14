class_name GameAudio
extends Node
## Plays the game's sound (TECHNICAL_ARCHITECTURE.md §19): background music in turn,
## the shore ambience loop with seagull calls, and one-shot effects that any system
## asks for with [method Sfx.play] (via [signal EventBus.sfx_requested]).
##
## Three buses under Master (Music, Sfx, Ambience) carry the player's volumes from
## [AudioSettings]. Players are made once in [method _ready]; streams load on first
## use and stay cached, so a cue never allocates a player.

## Current choices; change through [method apply] so buses follow.
var settings: AudioSettings
## Where [member settings] is saved (tests point it elsewhere).
var settings_path: String = AudioSettings.PATH
## False keeps music and ambience off (tests, Perf testi); effects still work.
var autoplay: bool = true

var _music: AudioStreamPlayer
var _ambience: AudioStreamPlayer
var _gull: AudioStreamPlayer
var _gull_timer: Timer
var _gap_timer: Timer
var _voices: Array[AudioStreamPlayer] = []
var _next_voice: int = 0
var _track: int = -1
var _streams: Dictionary = {}  # rel path -> AudioStream (or null when missing)
var _last_played: Dictionary = {}  # cue id -> seconds
var _rng := RandomNumberGenerator.new()
var _music_tween: Tween


func _ready() -> void:
	if settings == null:
		settings = AudioSettings.load_from(settings_path)
	ensure_buses()
	_music = _player("Music", AudioCatalog.BUS_MUSIC)
	_music.finished.connect(_on_track_finished)
	_ambience = _player("Ambience", AudioCatalog.BUS_AMBIENCE)
	_gull = _player("Gull", AudioCatalog.BUS_AMBIENCE)
	for k in AudioCatalog.SFX_VOICES:
		_voices.append(_player("Voice%d" % k, AudioCatalog.BUS_SFX))
	_gap_timer = Timer.new()
	_gap_timer.one_shot = true
	_gap_timer.timeout.connect(_play_next_track)
	add_child(_gap_timer)
	_gull_timer = Timer.new()
	_gull_timer.one_shot = true
	_gull_timer.timeout.connect(_on_gull)
	add_child(_gull_timer)
	apply(settings)
	EventBus.sfx_requested.connect(play)
	EventBus.building_selected.connect(func(_id: String) -> void: play(&"select"))
	if autoplay:
		start_music()
		start_ambience()


## Creates the Music, Sfx and Ambience buses under Master when missing.
static func ensure_buses() -> void:
	for bus: StringName in [AudioCatalog.BUS_MUSIC, AudioCatalog.BUS_SFX, AudioCatalog.BUS_AMBIENCE]:
		if AudioServer.get_bus_index(bus) >= 0:
			continue
		AudioServer.add_bus()
		var idx: int = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus)
		AudioServer.set_bus_send(idx, &"Master")


## Applies [param s] to the buses and saves it.
func apply(s: AudioSettings, save: bool = false) -> void:
	settings = s
	AudioServer.set_bus_mute(0, s.muted)
	for pair: Array in [[AudioCatalog.BUS_MUSIC, s.music], [AudioCatalog.BUS_SFX, s.sfx], [AudioCatalog.BUS_AMBIENCE, s.ambience]]:
		var idx: int = AudioServer.get_bus_index(pair[0])
		if idx < 0:
			continue
		AudioServer.set_bus_volume_db(idx, AudioSettings.to_db(pair[1]))
		AudioServer.set_bus_mute(idx, float(pair[1]) < AudioSettings.SILENT)
	if save:
		s.save(settings_path)


## Plays the one-shot effect [param cue] (unknown cues, missing files and cues
## still on cooldown are ignored). Returns true when something started.
func play(cue: StringName) -> bool:
	var entry: Dictionary = AudioCatalog.cue(cue)
	if entry.is_empty() or _voices.is_empty():
		return false
	var now: float = Time.get_ticks_msec() / 1000.0
	if not AudioCatalog.off_cooldown(cue, now, float(_last_played.get(cue, -1000.0))):
		return false
	var files: Array = entry["files"]
	var stream: AudioStream = _stream(str(files[_rng.randi_range(0, files.size() - 1)]))
	if stream == null:
		return false
	_last_played[cue] = now
	var v: AudioStreamPlayer = _free_voice()
	v.stream = stream
	v.volume_db = float(entry.get("db", 0.0))
	v.pitch_scale = AudioCatalog.pitch_for(entry, _rng.randf_range(-1.0, 1.0))
	v.play()
	return true


## Starts the playlist (fades in) unless it is already playing.
func start_music() -> void:
	if _music.playing or not _gap_timer.is_stopped():
		return
	_play_next_track()


## Fades the music out and stops the playlist.
func stop_music() -> void:
	_gap_timer.stop()
	if not _music.playing:
		return
	_fade_music(-40.0, func() -> void: _music.stop())


## Starts the shore loop and the seagull timer.
func start_ambience() -> void:
	var loop := _stream(AudioCatalog.AMBIENCE_LOOP)
	if loop == null:
		return
	_set_loop(loop)
	_ambience.stream = loop
	_ambience.play()
	_arm_gull()


## Index of the music track playing now (-1 before the first).
func current_track() -> int:
	return _track


## True when [param cue]'s file exists (used by tests and the settings preview).
func has_cue(cue: StringName) -> bool:
	var entry: Dictionary = AudioCatalog.cue(cue)
	return not entry.is_empty() and _stream(str(entry["files"][0])) != null


func _notification(what: int) -> void:
	# Phones: no sound while the app is in the background.
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if OS.has_feature("mobile"):
			AudioServer.set_bus_mute(0, true)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		if settings != null:
			AudioServer.set_bus_mute(0, settings.muted)


func _play_next_track() -> void:
	var count: int = AudioCatalog.MUSIC.size()
	for attempt in count:
		_track = AudioCatalog.next_track(_track, count)
		var s := _stream(AudioCatalog.MUSIC[_track])
		if s != null:
			_music.stream = s
			_music.volume_db = -40.0
			_music.play()
			_fade_music(0.0)
			return


func _on_track_finished() -> void:
	_gap_timer.start(AudioCatalog.MUSIC_GAP_S)


func _fade_music(to_db: float, then: Callable = Callable()) -> void:
	if _music_tween != null:
		_music_tween.kill()
	_music_tween = create_tween()
	_music_tween.tween_property(_music, "volume_db", to_db, AudioCatalog.MUSIC_FADE_S)
	if then.is_valid():
		_music_tween.tween_callback(then)


func _arm_gull() -> void:
	_gull_timer.start(_rng.randf_range(AudioCatalog.GULL_MIN_S, AudioCatalog.GULL_MAX_S))


func _on_gull() -> void:
	var s := _stream(AudioCatalog.GULLS[_rng.randi_range(0, AudioCatalog.GULLS.size() - 1)])
	if s != null and _ambience.playing:
		_gull.stream = s
		_gull.volume_db = _rng.randf_range(-14.0, -8.0)
		_gull.pitch_scale = _rng.randf_range(0.92, 1.08)
		_gull.play()
	_arm_gull()


func _free_voice() -> AudioStreamPlayer:
	for v: AudioStreamPlayer in _voices:
		if not v.playing:
			return v
	_next_voice = (_next_voice + 1) % _voices.size()
	return _voices[_next_voice]


func _stream(rel: String) -> AudioStream:
	if _streams.has(rel):
		return _streams[rel]
	var p: String = AudioCatalog.path(rel)
	var s: AudioStream = load(p) as AudioStream if ResourceLoader.exists(p) else null
	_streams[rel] = s
	return s


func _player(n: String, bus: StringName) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = n
	p.bus = bus
	add_child(p)
	return p


static func _set_loop(s: AudioStream) -> void:
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = true
	elif s is AudioStreamMP3:
		(s as AudioStreamMP3).loop = true
	elif s is AudioStreamWAV:
		(s as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
