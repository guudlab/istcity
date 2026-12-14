class_name PropertySource
extends RefCounted
## Interface for anything that can describe a building as a property.
## Phase 1: [MapDerivedPropertySource]. Phase 3+: a backend source over HTTP,
## which will answer asynchronously; [PropertyService] already treats every
## answer as async, so callers do not change when the source does.


## Returns facts for [param building_id], or null when unknown.
func get_property(_building_id: String) -> PropertyInfo:
	return null


## Short name for logs and the debug overlay.
func source_name() -> String:
	return "none"
