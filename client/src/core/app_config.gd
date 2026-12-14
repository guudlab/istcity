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

## Default isometric view (TECHNICAL_ARCHITECTURE.md §6.5): orthographic camera,
## rotated 45° so streets run diagonally, tilted 30° below the horizon
## (a "2D isometric map" look, between 2:1 dimetric 26.6° and true isometric 35.3°).
const CAMERA_DEFAULT_YAW_DEG: float = 45.0
const CAMERA_DEFAULT_PITCH_DEG: float = 30.0
## Orthographic view height in metres at the default zoom.
const CAMERA_DEFAULT_ORTHO_SIZE_M: float = 450.0
## Distance from the focus point along the view axis (only affects clipping in ortho).
const CAMERA_DISTANCE_M: float = 1500.0
