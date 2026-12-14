class_name BuildingStyle
extends RefCounted
## Deterministic stylised look of one building (§13.6.1): facade/roof/trim colours,
## roof shape and facade kind, all derived from the map id and descriptive tags.
## Pure; the same id always gives the same style on every device.

enum Roof { FLAT, GABLE, HIP }

## Facade palette (sRGB): warm creams and sands with a few soft accents, matching the
## final-game mockup (Kaan, 14 Dec 2026: "sweet, minimal, simple", no rainbow).
## Weighted by repetition: creams dominate.
const FACADE_PALETTE: Array[Color] = [
	Color(0.96, 0.92, 0.84),  # cream
	Color(0.96, 0.92, 0.84),
	Color(0.94, 0.88, 0.78),  # sand
	Color(0.94, 0.88, 0.78),
	Color(0.98, 0.96, 0.92),  # warm white
	Color(0.92, 0.84, 0.74),  # light ochre
	Color(0.93, 0.83, 0.78),  # dusty rose
	Color(0.85, 0.88, 0.82),  # pale sage
]
## Roofs: terracotta dominates, as on the peninsula; a darker and a lighter tile.
const ROOF_PALETTE: Array[Color] = [
	Color(0.80, 0.36, 0.26),  # terracotta
	Color(0.80, 0.36, 0.26),
	Color(0.74, 0.31, 0.24),  # dark tile
	Color(0.86, 0.46, 0.32),  # light tile
]
## Flat roofs: light warm grey.
const FLAT_ROOF := Color(0.86, 0.85, 0.83)
## Category tones that override the palette (landmarks keep a stone look).
const CATEGORY_FACADE: Dictionary = {
	"religious": Color(0.95, 0.93, 0.88),
	"historic": Color(0.92, 0.84, 0.72),
	"industrial": Color(0.82, 0.82, 0.80),
}
## Categories that get shop windows and awnings on the ground floor.
const SHOP_CATEGORIES: Array[String] = ["retail", "commercial"]
## Categories that may get pitched roofs.
const PITCHED_CATEGORIES: Array[String] = ["residential", "other", "hotel", "commercial", "retail", "office"]
## Pitched roof limits: footprint area, wall height and footprint/box area ratio.
## Generous, so most of the old town gets tiled roofs like the mockup.
const PITCHED_MAX_AREA_M2: float = 900.0
const PITCHED_MAX_HEIGHT_M: float = 22.0
const PITCHED_MIN_RECTANGULARITY: float = 0.75

var facade := Color.WHITE
var roof := FLAT_ROOF
var trim := Color.WHITE
var roof_kind: Roof = Roof.FLAT
var shopfront: bool = false
## 0..1 per-building random for small variations (window layout, props).
var rand: float = 0.0


## 32-bit FNV-1a of a string; same algorithm as the pipeline's classify.ts.
static func fnv1a(s: String) -> int:
	var h: int = 0x811c9dc5
	for byte in s.to_utf8_buffer():
		h = ((h ^ byte) * 0x01000193) & 0xffffffff
	return h


## Style for [param b]; [param box] is its oriented bounding box (may be null).
static func of(b: BuildingRecord, box: OrientedBox) -> BuildingStyle:
	var s := BuildingStyle.new()
	var h: int = fnv1a(b.id)
	s.rand = float(h & 0xffff) / 65535.0
	s.facade = CATEGORY_FACADE.get(b.category, FACADE_PALETTE[h % FACADE_PALETTE.size()])
	s.trim = s.facade.lerp(Color.WHITE, 0.5)
	s.shopfront = b.category in SHOP_CATEGORIES
	s.roof_kind = roof_for(b, box, h)
	if s.roof_kind == Roof.FLAT:
		s.roof = FLAT_ROOF.darkened(float((h >> 8) % 5) * 0.03)
	else:
		s.roof = ROOF_PALETTE[(h >> 4) % ROOF_PALETTE.size()]
	return s


## Roof shape rule (§13.6.1): buildings up to 900 m² and 22 m, at least 75 % of their
## oriented box and without courtyards get a tiled roof (mostly hip, like the mockup);
## everything else is flat with a parapet.
static func roof_for(b: BuildingRecord, box: OrientedBox, h: int) -> Roof:
	if box == null or not b.holes.is_empty() or not (b.category in PITCHED_CATEGORIES):
		return Roof.FLAT
	var area: float = b.footprint_area()
	if area > PITCHED_MAX_AREA_M2 or b.height > PITCHED_MAX_HEIGHT_M or box.area() <= 0.0:
		return Roof.FLAT
	if area / box.area() < PITCHED_MIN_RECTANGULARITY:
		return Roof.FLAT
	# One in eight eligible buildings stays flat so the roofscape is not uniform.
	match (h >> 12) % 8:
		0:
			return Roof.FLAT
		1, 2:
			return Roof.GABLE
		_:
			return Roof.HIP
