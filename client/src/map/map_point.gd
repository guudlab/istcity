class_name MapPoint
extends RefCounted
## A point feature from the map (§13.6.2): tree, street lamp, bench or road crossing.

var kind: String = ""
## Position (x, z) metres.
var pos := Vector2.ZERO
## Crossings only: direction of the road through the point (radians, 0..π).
var angle: float = 0.0
## Crossings only: width of that road (metres).
var width: float = 0.0
