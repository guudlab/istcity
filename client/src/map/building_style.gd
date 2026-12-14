class_name BuildingStyle
extends RefCounted
## Deterministic stylised look of one building (§13.6.1): facade/roof/trim colours,
## roof shape and facade kind, all derived from the map id and descriptive tags.
## Pure; the same id always gives the same style on every device.

enum Roof { FLAT, GABLE, HIP }

## Pastel facade palette (sRGB), toy-city look.
const FACADE_PALETTE: Array[Color] = [
	Color(0.96, 0.80, 0.78),  # pink
	Color(0.99, 0.90, 0.70),  # cream yellow
	Color(0.78, 0.88, 0.96),  # light blue
	Color(0.80, 0.92, 0.80),  # mint
	Color(0.86, 0.80, 0.95),  # lavender
	Color(0.98, 0.84, 0.66),  # peach
	Color(0.93, 0.91, 0.86),  # off-white
	Color(0.72, 0.84, 0.86),  # teal grey
]
const ROOF_PALETTE: Array[Color] = [
	Color(0.55, 0.62, 0.72),  # slate blue-grey
	Color(0.78, 0.45, 0.36),  # terracotta
	Color(0.66, 0.68, 0.72),  # light grey
]
## Flat roofs: light concrete with a slight tint.
const FLAT_ROOF := Color(0.80, 0.81, 0.84)
## Category tones that override the palette (landmarks keep a stone look).
const CATEGORY_FACADE: Dictionary = {
	"religious": Color(0.93, 0.91, 0.86),
	"historic": Color(0.90, 0.80, 0.66),
	"industrial": Color(0.76, 0.76, 0.76),
	"office": Color(0.74, 0.84, 0.94),
}
## Categories that get shop windows and awnings on the ground floor.
const SHOP_CATEGORIES: Array[String] = ["retail", "commercial"]
## Categories that may get pitched roofs.
const PITCHED_CATEGORIES: Array[String] = ["residential", "other", "hotel", "commercial", "retail"]
## Pitched roof limits: footprint area, wall height and footprint/box area ratio.
const PITCHED_MAX_AREA_M2: float = 400.0
const PITCHED_MAX_HEIGHT_M: float = 16.5
const PITCHED_MIN_RECTANGULARITY: float = 0.85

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
	s.trim = s.facade.lerp(Color.WHITE, 0.55)
	s.shopfront = b.category in SHOP_CATEGORIES
	s.roof_kind = roof_for(b, box, h)
	if s.roof_kind == Roof.FLAT:
		s.roof = FLAT_ROOF.darkened(float((h >> 8) % 5) * 0.03)
	else:
		s.roof = ROOF_PALETTE[(h >> 4) % ROOF_PALETTE.size()]
	return s


## Roof shape rule (§13.6.1): small, low, near-rectangular buildings without holes get
## a gable or hip roof; everything else is flat with a parapet.
static func roof_for(b: BuildingRecord, box: OrientedBox, h: int) -> Roof:
	if box == null or not b.holes.is_empty() or not (b.category in PITCHED_CATEGORIES):
		return Roof.FLAT
	var area: float = b.footprint_area()
	if area > PITCHED_MAX_AREA_M2 or b.height > PITCHED_MAX_HEIGHT_M or box.area() <= 0.0:
		return Roof.FLAT
	if area / box.area() < PITCHED_MIN_RECTANGULARITY:
		return Roof.FLAT
	# A quarter of eligible buildings stay flat so the skyline is not uniform.
	match (h >> 12) % 4:
		0:
			return Roof.FLAT
		1:
			return Roof.HIP
		_:
			return Roof.GABLE
