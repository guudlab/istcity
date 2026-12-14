extends GutTest
## Sound (§19): the cue catalog and its files, volume settings, result → cue mapping,
## GameAudio's buses, voices and cooldowns, and the "Ses" section in Ayarlar.

const CFG := "user://test_audio.cfg"

var _audio: GameAudio


func before_each() -> void:
	UiFx.reduce_motion = true
	_audio = GameAudio.new()
	_audio.autoplay = false
	_audio.settings_path = CFG
	_audio.settings = AudioSettings.new()
	add_child_autofree(_audio)


func after_each() -> void:
	UiFx.reduce_motion = false
	AudioServer.set_bus_mute(0, false)
	if FileAccess.file_exists(CFG):
		DirAccess.remove_absolute(CFG)


func test_every_catalog_file_is_in_the_project() -> void:
	var files: PackedStringArray = AudioCatalog.all_files()
	assert_gt(files.size(), 20)
	for f: String in files:
		assert_true(ResourceLoader.exists(AudioCatalog.path(f)), "missing " + f)
	for id: StringName in AudioCatalog.CUES:
		var e: Dictionary = AudioCatalog.cue(id)
		assert_false((e["files"] as Array).is_empty(), str(id))
		assert_lte(float(e["db"]), 0.0, "effects never boost: " + str(id))


func test_playlist_and_pitch_helpers() -> void:
	assert_eq(AudioCatalog.next_track(-1, 3), 0)
	assert_eq(AudioCatalog.next_track(0, 3), 1)
	assert_eq(AudioCatalog.next_track(2, 3), 0, "wraps")
	assert_eq(AudioCatalog.next_track(0, 0), -1)
	var e := {"pitch": 0.1}
	assert_almost_eq(AudioCatalog.pitch_for(e, 1.0), 1.1, 0.0001)
	assert_almost_eq(AudioCatalog.pitch_for(e, -5.0), 0.9, 0.0001, "clamped")
	assert_eq(AudioCatalog.pitch_for({}, 1.0), 1.0)
	assert_false(AudioCatalog.off_cooldown(&"buy", 10.1, 10.0))
	assert_true(AudioCatalog.off_cooldown(&"buy", 11.0, 10.0))
	assert_true(AudioCatalog.cue(&"nope").is_empty())


func test_settings_db_and_persistence() -> void:
	assert_eq(AudioSettings.to_db(0.0), -80.0)
	assert_almost_eq(AudioSettings.to_db(1.0), 0.0, 0.001)
	assert_lt(AudioSettings.to_db(0.5), -5.0)
	var s := AudioSettings.new()
	s.music = 0.25
	s.sfx = 0.0
	s.muted = true
	s.save(CFG)
	var back := AudioSettings.load_from(CFG)
	assert_almost_eq(back.music, 0.25, 0.0001)
	assert_eq(back.sfx, 0.0)
	assert_true(back.muted)
	assert_almost_eq(AudioSettings.load_from("user://does_not_exist.cfg").music, 0.6, 0.0001, "defaults")


func test_results_map_to_cues() -> void:
	assert_eq(Sfx.for_result("ok", &"buy"), &"buy")
	assert_eq(Sfx.for_result("insufficient_funds", &"buy"), &"error")
	assert_eq(Sfx.for_result("offline", &"buy"), &"", "no sound when the request never left")
	assert_eq(BusinessService.cue_for("open:p1"), &"business_open")
	assert_eq(BusinessService.cue_for("upgrade:p1:level"), &"upgrade")
	assert_eq(BusinessService.cue_for("collect:p1"), &"coin")
	assert_eq(BusinessService.cue_for("complete:e1"), &"event_win")


func test_buses_and_volumes() -> void:
	for bus: StringName in [AudioCatalog.BUS_MUSIC, AudioCatalog.BUS_SFX, AudioCatalog.BUS_AMBIENCE]:
		assert_gte(AudioServer.get_bus_index(bus), 0, str(bus))
	var before: int = AudioServer.bus_count
	GameAudio.ensure_buses()
	assert_eq(AudioServer.bus_count, before, "buses are made once")
	var s := AudioSettings.new()
	s.music = 0.0
	s.sfx = 1.0
	s.muted = true
	_audio.apply(s, true)
	var music: int = AudioServer.get_bus_index(AudioCatalog.BUS_MUSIC)
	assert_true(AudioServer.is_bus_mute(music), "a slider at zero mutes its bus")
	assert_almost_eq(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(AudioCatalog.BUS_SFX)), 0.0, 0.001)
	assert_true(AudioServer.is_bus_mute(0), "the Ses switch mutes Master")
	assert_true(FileAccess.file_exists(CFG), "saved")


func test_cues_play_once_per_cooldown() -> void:
	assert_true(_audio.has_cue(&"coin"))
	assert_true(_audio.play(&"buy"))
	assert_false(_audio.play(&"buy"), "cooldown")
	assert_false(_audio.play(&"no_such_cue"))
	assert_true(_audio.play(&"coin"), "other cues are independent")


func test_event_bus_requests_reach_the_player() -> void:
	Sfx.play(&"notify")
	assert_false(_audio.play(&"notify"), "the bus request already played it (now on cooldown)")


func test_music_starts_with_the_first_track() -> void:
	assert_eq(_audio.current_track(), -1)
	_audio.start_music()
	assert_eq(_audio.current_track(), 0)
	_audio.start_music()
	assert_eq(_audio.current_track(), 0, "a second start does not skip")


func test_settings_page_has_a_sound_section() -> void:
	var page := SettingsPage.new()
	page.audio = _audio
	add_child_autofree(page)
	page.open()
	assert_not_null(page.find_child("SoundOn", true, false))
	var slider := page.find_child("Music", true, false).find_child("Slider", true, false) as HSlider
	assert_almost_eq(slider.value, _audio.settings.music, 0.05)
	slider.value = 0.0
	assert_eq(_audio.settings.music, 0.0)
	assert_true(AudioServer.is_bus_mute(AudioServer.get_bus_index(AudioCatalog.BUS_MUSIC)))
	var bare := SettingsPage.new()
	add_child_autofree(bare)
	bare.open()
	assert_null(bare.find_child("SoundOn", true, false), "no Ses section without audio")
