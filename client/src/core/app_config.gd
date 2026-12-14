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
