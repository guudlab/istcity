class_name AppConfig
extends RefCounted
## Static, read-only configuration constants shared across systems.
##
## Values here are referenced by TECHNICAL_ARCHITECTURE.md; change both together.

## World origin for the local projection (Sultanahmet), degrees.
const WORLD_ORIGIN_LAT: float = 41.0082
const WORLD_ORIGIN_LON: float = 28.9784

## Edge length of a square map chunk, metres.
const CHUNK_SIZE_M: float = 250.0

## Physics layer bit values (match [layer_names] in project.godot).
const PHYSICS_LAYER_GROUND: int = 1 << 0
const PHYSICS_LAYER_MAP_BUILDINGS: int = 1 << 1

## Required data attribution, shown in every build.
const OSM_ATTRIBUTION: String = "© OpenStreetMap contributors"

## Virtual-ownership notice (architecture §22.4): in-game ownership, prices and businesses are
## not linked to the real buildings' owners, tenants or businesses. Short form for the
## building panel and the welcome screen, long form for Ayarlar → Hakkında.
const VIRTUAL_NOTICE_SHORT: String = "Sanal mülk: gerçek sahibi ya da işletmesiyle ilgisi yoktur."
const VIRTUAL_NOTICE: String = "iCityLive bir oyundur. Oyundaki mülkler, fiyatlar ve işletmeler sanaldır; gerçek binaların sahipleri, kiracıları ve işletmeleriyle bir bağlantısı yoktur. Binalar yalnızca harita olarak gösterilir."

## Default isometric view (TECHNICAL_ARCHITECTURE.md §6.5), portrait phone: orthographic camera,
## rotated 45° so streets run diagonally, tilted 30° below the horizon
## (a "2D isometric map" look, between 2:1 dimetric 26.6° and true isometric 35.3°).
const CAMERA_DEFAULT_YAW_DEG: float = 45.0
const CAMERA_DEFAULT_PITCH_DEG: float = 30.0
## Visible ground width in metres at the default zoom (portrait phone, keep-width ortho).
const CAMERA_DEFAULT_WIDTH_M: float = 320.0
const CAMERA_MIN_WIDTH_M: float = 90.0
## Wide enough for the whole Historical Peninsula on a portrait screen (§13.4).
const CAMERA_MAX_WIDTH_M: float = 6000.0
const CAMERA_MIN_PITCH_DEG: float = 25.0
const CAMERA_MAX_PITCH_DEG: float = 50.0
## Camera smoothing responsiveness (1/s); higher = snappier.
const CAMERA_SMOOTHING: float = 14.0
## Distance from the focus point along the view axis (only affects clipping in ortho).
## Minimum; grows with zoom so wide views are not clipped ([method CameraState.camera_distance_for]).
const CAMERA_DISTANCE_M: float = 1500.0
## Zoom-driven streaming (§13.4). Above this visible width no near chunks are kept:
## far LOD tiles draw everything and a tap zooms in instead of selecting.
const NEAR_MAX_WIDTH_M: float = 2000.0
## Near-chunk radius limits; 500 m keeps ≤ 24 chunks of 250 m wanted wherever the focus is.
const NEAR_RADIUS_MIN_M: float = 450.0
const NEAR_RADIUS_MAX_M: float = 500.0
## Far LOD tile edge in chunks (1 km tiles), matches tools/osm-pipeline/src/lod.ts.
const LOD_TILE_CHUNKS: int = 4
## Context tiles (§13.11) load at least this far from the focus, even in close-up.
const CONTEXT_MIN_RADIUS_M: float = 1500.0
