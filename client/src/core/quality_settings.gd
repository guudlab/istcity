class_name QualitySettings
extends RefCounted
## Graphics quality tier and what it switches (TECHNICAL_ARCHITECTURE.md §13.7).
##
## Pure data: [method for_tier] maps a tier to settings, [method auto_pick] picks a
## tier from measured frame costs. [QualityManager] applies the result to the scene.

enum Tier { LOW, MEDIUM, HIGH }

## Median frame cost (ms of CPU or GPU work, whichever is larger) up to which a
## device gets the high tier; above [constant MEDIUM_MAX_MS] it gets low.
const HIGH_MAX_MS: float = 8.0
const MEDIUM_MAX_MS: float = 14.0
## Fewer samples than this cannot decide: the device keeps the medium tier.
const MIN_SAMPLES: int = 30

var tier: Tier = Tier.HIGH
## Sun shadows and how far they reach (metres).
var shadows: bool = true
var shadow_max_distance: float = 800.0
## 3D anti-aliasing ([enum Viewport.MSAA]).
var msaa: Viewport.MSAA = Viewport.MSAA_4X
## 3D render scale (UI stays sharp).
var render_scale: float = 1.0
## Windows and shop fronts in the building shader.
var facade_detail: bool = true
## Trees and bushes (§13.6.2), dropped first on low.
var props: bool = true
## Chimneys, rooftop boxes and awnings.
var rooftop_details: bool = true
## Dimmed districts around the region (§13.11); off on low.
var context_tiles: bool = true
## Upper bound of the near (full-detail) radius in metres.
var near_radius_max_m: float = AppConfig.NEAR_RADIUS_MAX_M


## Settings for [param t].
static func for_tier(t: Tier) -> QualitySettings:
	var q := QualitySettings.new()
	q.tier = t
	match t:
		Tier.LOW:
			q.shadows = false
			q.shadow_max_distance = 0.0
			q.msaa = Viewport.MSAA_DISABLED
			q.render_scale = 0.75
			q.facade_detail = false
			q.props = false
			q.rooftop_details = false
			q.context_tiles = false
			q.near_radius_max_m = 400.0
		Tier.MEDIUM:
			q.shadow_max_distance = 500.0
			q.msaa = Viewport.MSAA_2X
			q.render_scale = 0.9
	return q


## Tier for measured frame costs in milliseconds (median, so one hitch does not count).
static func auto_pick(frame_cost_ms: PackedFloat32Array) -> Tier:
	if frame_cost_ms.size() < MIN_SAMPLES:
		return Tier.MEDIUM
	var sorted := frame_cost_ms.duplicate()
	sorted.sort()
	var median: float = sorted[sorted.size() / 2]
	if median <= HIGH_MAX_MS:
		return Tier.HIGH
	if median <= MEDIUM_MAX_MS:
		return Tier.MEDIUM
	return Tier.LOW


## Turkish label shown in the settings sheet and the Perf testi result.
static func tier_label(t: Tier) -> String:
	return ["Düşük", "Orta", "Yüksek"][t]


## Stable name for the settings file ("low", "medium", "high").
static func tier_key(t: Tier) -> String:
	return ["low", "medium", "high"][t]


## Tier for a settings-file name, or -1 when unknown (e.g. "auto").
static func tier_from_key(key: String) -> int:
	return ["low", "medium", "high"].find(key)
