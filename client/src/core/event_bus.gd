extends Node
## Global signal bus (autoload "EventBus").
##
## Holds signals only, never state or logic. Systems emit and listen here so
## they stay decoupled (see TECHNICAL_ARCHITECTURE.md §7). Signals are added
## by the roadmap step that first needs them.

## Emitted when the player selects a building. [param building_id] is the
## map-data id (e.g. "w123456"), not a property/ownership id.
signal building_selected(building_id: String)

## Emitted when the current selection is cleared.
signal selection_cleared()

## Emitted after a map chunk is attached to the scene tree.
signal chunk_loaded(coord: Vector2i)

## Emitted after a map chunk is removed and freed.
signal chunk_unloaded(coord: Vector2i)

## Request the camera to frame a world-space box (e.g. a selected building).
signal camera_focus_requested(world_aabb: AABB)

## Asks for a one-shot sound effect; [GameAudio] plays it. Emit through [method Sfx.play].
signal sfx_requested(cue: StringName)

## Emitted when the on-screen keyboard opens, closes or changes height.
## [param height] is in canvas pixels (0 = closed).
signal keyboard_height_changed(height: float)
