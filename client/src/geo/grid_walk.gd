class_name GridWalk
extends RefCounted
## Grid traversal (Amanatides & Woo): the cells of a square grid that a 2D segment crosses.


## Cells of size [param cell] crossed by the segment [param a]→[param b], in order from a.
static func cells(a: Vector2, b: Vector2, cell: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var c := Vector2i(floori(a.x / cell), floori(a.y / cell))
	var end := Vector2i(floori(b.x / cell), floori(b.y / cell))
	out.append(c)
	var d: Vector2 = b - a
	var step := Vector2i(signi(int(signf(d.x))), signi(int(signf(d.y))))
	var t_max := Vector2(INF, INF)
	var t_delta := Vector2(INF, INF)
	if d.x != 0.0:
		var next_x: float = (c.x + (1 if step.x > 0 else 0)) * cell
		t_max.x = (next_x - a.x) / d.x
		t_delta.x = cell / absf(d.x)
	if d.y != 0.0:
		var next_y: float = (c.y + (1 if step.y > 0 else 0)) * cell
		t_max.y = (next_y - a.y) / d.y
		t_delta.y = cell / absf(d.y)
	var guard: int = absi(end.x - c.x) + absi(end.y - c.y) + 2
	while c != end and guard > 0:
		if t_max.x < t_max.y:
			c.x += step.x
			t_max.x += t_delta.x
		else:
			c.y += step.y
			t_max.y += t_delta.y
		out.append(c)
		guard -= 1
	return out
