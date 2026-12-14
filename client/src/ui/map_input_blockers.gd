class_name MapInputBlockers
extends RefCounted
## Lets map input (camera gestures, selection taps) ignore presses that start on
## UI panels. Touch events are not consumed by Controls, so map handlers ask here.
## Panels join the [constant GROUP] group; only visible ones block.

const GROUP: StringName = &"map_input_blockers"


## True when [param screen_pos] (viewport coordinates) lies on a visible blocker.
static func blocks(tree: SceneTree, screen_pos: Vector2) -> bool:
	if tree == null:
		return false
	for n: Node in tree.get_nodes_in_group(GROUP):
		var c := n as Control
		if c != null and c.is_visible_in_tree() and c.get_global_rect().has_point(screen_pos):
			return true
	return false
