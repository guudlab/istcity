class_name AudioCatalog
extends RefCounted
## What every sound cue plays (TECHNICAL_ARCHITECTURE.md §19). Pure data plus small
## helpers, so it is unit-tested without audio hardware. Files live under
## [constant DIR]; all of them are CC0 (sources in client/assets/audio/CREDITS.md).

const DIR: String = "res://assets/audio/"

## Audio buses [GameAudio] creates under Master.
const BUS_MUSIC: StringName = &"Music"
const BUS_SFX: StringName = &"Sfx"
const BUS_AMBIENCE: StringName = &"Ambience"

## cue id -> {"files": variants (one is picked at random), "db": volume,
## "pitch": random ± pitch spread, "cooldown": seconds before the cue may play again}.
const CUES: Dictionary = {
	&"tap": {"files": ["sfx/tap_1.ogg", "sfx/tap_2.ogg"], "db": -10.0, "pitch": 0.06, "cooldown": 0.04},
	&"select": {"files": ["sfx/select.ogg"], "db": -12.0, "pitch": 0.04, "cooldown": 0.15},
	&"buy": {"files": ["sfx/buy.ogg"], "db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	&"coin": {"files": ["sfx/coin_1.ogg", "sfx/coin_2.ogg"], "db": -3.0, "pitch": 0.05, "cooldown": 0.12},
	&"business_open": {"files": ["sfx/business_open.ogg"], "db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	&"upgrade": {"files": ["sfx/upgrade.ogg"], "db": -5.0, "pitch": 0.0, "cooldown": 0.3},
	&"event_start": {"files": ["sfx/event_start.ogg"], "db": -5.0, "pitch": 0.0, "cooldown": 0.5},
	&"event_win": {"files": ["sfx/event_win.ogg"], "db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	&"notify": {"files": ["sfx/notify.ogg"], "db": -6.0, "pitch": 0.0, "cooldown": 0.3},
	&"like": {"files": ["sfx/like.ogg"], "db": -6.0, "pitch": 0.05, "cooldown": 0.2},
	&"message": {"files": ["sfx/message.ogg"], "db": -9.0, "pitch": 0.0, "cooldown": 0.3},
	&"error": {"files": ["sfx/error.ogg"], "db": -8.0, "pitch": 0.0, "cooldown": 0.3},
}

## Background music, played in turn with a pause between tracks.
const MUSIC: Array[String] = [
	"music/cozy_puzzle.ogg",
	"music/hot_spring_town.ogg",
	"music/apple_cider.ogg",
]
## Seconds of silence between two music tracks.
const MUSIC_GAP_S: float = 6.0
## Fade when music starts, stops or the track changes.
const MUSIC_FADE_S: float = 1.5

## Seamless sea-and-birds loop under everything (Boğaz shore).
const AMBIENCE_LOOP: String = "ambience/shore_loop.ogg"
## Seagull calls dropped into the ambience now and then.
const GULLS: Array[String] = [
	"ambience/gull_1.ogg", "ambience/gull_2.ogg", "ambience/gull_3.ogg",
	"ambience/gull_4.ogg", "ambience/gull_5.ogg",
]
## Random wait between two gull calls, in seconds.
const GULL_MIN_S: float = 14.0
const GULL_MAX_S: float = 40.0

## Simultaneous one-shot effects (oldest is cut when all are busy).
const SFX_VOICES: int = 6


## The cue entry, or an empty dictionary for an unknown cue.
static func cue(id: StringName) -> Dictionary:
	return CUES.get(id, {})


## Full res:// path of a file named in this catalog.
static func path(rel: String) -> String:
	return DIR + rel


## Every file the catalog names (for the asset test).
static func all_files() -> PackedStringArray:
	var out := PackedStringArray()
	for id: StringName in CUES:
		for f: String in CUES[id]["files"]:
			out.append(f)
	out.append_array(MUSIC)
	out.append(AMBIENCE_LOOP)
	out.append_array(GULLS)
	return out


## Index of the track after [param current] in a playlist of [param count] (wraps; -1 starts at 0).
static func next_track(current: int, count: int) -> int:
	if count <= 0:
		return -1
	return (current + 1) % count if current >= 0 else 0


## Pitch for a cue given a random [param r] in [-1, 1].
static func pitch_for(entry: Dictionary, r: float) -> float:
	return 1.0 + float(entry.get("pitch", 0.0)) * clampf(r, -1.0, 1.0)


## True when [param id] may play at [param now_s] after last playing at [param last_s].
static func off_cooldown(id: StringName, now_s: float, last_s: float) -> bool:
	return now_s - last_s >= float(cue(id).get("cooldown", 0.0))
