class_name AreaRecord
extends RefCounted
## A flat ground fill (park, square, cemetery, water) clipped to one chunk (§13.6.2).
## Descriptive map data only.

var id: String = ""
## "park", "square", "cemetery" or "water".
var kind: String = ""
## Ring (x, z) metres, positive shoelace area.
var ring: PackedVector2Array = PackedVector2Array()
