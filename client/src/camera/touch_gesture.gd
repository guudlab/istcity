class_name TouchGesture
extends RefCounted
## Pure two-finger gesture math: from previous and current finger positions,
## returns pan (midpoint delta), zoom factor (< 1 = fingers spread = zoom in),
## twist (degrees) and a tilt amount for parallel vertical drags.

var pan := Vector2.ZERO
var zoom_factor: float = 1.0
var twist_deg: float = 0.0
var tilt_px: float = 0.0
var midpoint := Vector2.ZERO


static func from_points(a0: Vector2, b0: Vector2, a1: Vector2, b1: Vector2) -> TouchGesture:
	var g := TouchGesture.new()
	var mid0: Vector2 = (a0 + b0) * 0.5
	var mid1: Vector2 = (a1 + b1) * 0.5
	g.midpoint = mid1
	var d0: float = a0.distance_to(b0)
	var d1: float = a1.distance_to(b1)
	g.zoom_factor = d0 / d1 if d1 > 1.0 else 1.0
	g.twist_deg = rad_to_deg(wrapf((b1 - a1).angle() - (b0 - a0).angle(), -PI, PI))
	var da: Vector2 = a1 - a0
	var db: Vector2 = b1 - b0
	# Both fingers moving mostly vertically in the same direction = tilt (map-app convention).
	var parallel_vertical: bool = da.y * db.y > 0.0 and absf(da.y) > 2.0 * absf(da.x) and absf(db.y) > 2.0 * absf(db.x)
	if parallel_vertical and absf(d1 - d0) < 4.0:
		g.tilt_px = (da.y + db.y) * 0.5
	else:
		g.pan = mid1 - mid0
	return g
