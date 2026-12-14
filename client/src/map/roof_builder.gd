class_name RoofBuilder
extends RefCounted
## Gable and hip roofs fitted to a building's oriented bounding box (§13.6.1).
## Pure geometry appended to [BuildingMeshBuilder.MeshData].


## Ridge height above the walls for [param box]: 60 % of the half width, clamped.
static func ridge_height(box: OrientedBox) -> float:
	return clampf(box.half_short * 0.6, BuildingMeshBuilder.RIDGE_MIN, BuildingMeshBuilder.RIDGE_MAX)


## Appends a gable ([param hip] false) or hip roof on [param box] with eaves at
## [param h] and the ridge at h + [param ridge]. Gable ends use [param wall_col].
static func add_pitched(md: BuildingMeshBuilder.MeshData, box: OrientedBox, h: float, ridge: float,
		hip: bool, roof_col: Color, wall_col: Color) -> void:
	var e: float = BuildingMeshBuilder.EAVE
	var ax: Vector2 = box.axis
	var cr: Vector2 = box.cross_axis()
	var hl: float = box.half_long + (e if hip else 0.0)
	var hs: float = box.half_short + e
	var c := box.center
	# Eave corners: (-L,-S), (+L,-S), (+L,+S), (-L,+S).
	var k: Array[Vector3] = []
	for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var p: Vector2 = c + ax * (hl * s.x) + cr * (hs * s.y)
		k.append(Vector3(p.x, h, p.y))
	var ridge_half: float = maxf(box.half_long - box.half_short, 0.0) if hip else box.half_long
	var r0v: Vector2 = c - ax * ridge_half
	var r1v: Vector2 = c + ax * ridge_half
	var r0 := Vector3(r0v.x, h + ridge, r0v.y)
	var r1 := Vector3(r1v.x, h + ridge, r1v.y)
	# Long slopes.
	BuildingMeshBuilder.tri_auto(md, k[0], k[1], r1, Vector3.UP, roof_col)
	BuildingMeshBuilder.tri_auto(md, k[0], r1, r0, Vector3.UP, roof_col)
	BuildingMeshBuilder.tri_auto(md, k[3], k[2], r1, Vector3.UP, roof_col)
	BuildingMeshBuilder.tri_auto(md, k[3], r1, r0, Vector3.UP, roof_col)
	if hip:
		BuildingMeshBuilder.tri_auto(md, k[0], k[3], r0, Vector3.UP, roof_col)
		BuildingMeshBuilder.tri_auto(md, k[1], k[2], r1, Vector3.UP, roof_col)
	else:
		var out0 := Vector3(-ax.x, 0.0, -ax.y)
		var out1 := Vector3(ax.x, 0.0, ax.y)
		BuildingMeshBuilder.tri_auto(md, k[0], k[3], r0, out0, wall_col)
		BuildingMeshBuilder.tri_auto(md, k[1], k[2], r1, out1, wall_col)
