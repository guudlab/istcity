class_name GeoProjection
extends RefCounted
## Local tangent-plane projection, WGS84 degrees <-> world metres.
##
## Must stay numerically identical to tools/osm-pipeline/src/geo.ts; both are
## tested against tools/osm-pipeline/test/fixtures/geo_projection.json.
## x = east, z = south (Godot -Z is north), 1 unit = 1 m. See TECHNICAL_ARCHITECTURE.md §4.1.

## Mean Earth radius (IUGG), metres.
const EARTH_RADIUS_M: float = 6371008.8


## Projects latitude/longitude (degrees) to world metres as Vector2(x, z).
## Vector2 is single precision: about 0.1 mm at 1 km and 1 mm at 20 km, fine for the world.
static func project(lat: float, lon: float) -> Vector2:
	var cos_lat0: float = cos(deg_to_rad(AppConfig.WORLD_ORIGIN_LAT))
	var x: float = EARTH_RADIUS_M * cos_lat0 * deg_to_rad(lon - AppConfig.WORLD_ORIGIN_LON)
	var z: float = 0.0 - EARTH_RADIUS_M * deg_to_rad(lat - AppConfig.WORLD_ORIGIN_LAT)
	return Vector2(x, z)


## Inverse of [method project]: world metres (x, z) to [lat, lon] in degrees.
## Returns 64-bit floats: Vector2 is single precision (~1e-6° ≈ 0.1 m error).
static func unproject(xz: Vector2) -> PackedFloat64Array:
	var cos_lat0: float = cos(deg_to_rad(AppConfig.WORLD_ORIGIN_LAT))
	var lat: float = AppConfig.WORLD_ORIGIN_LAT - rad_to_deg(xz.y / EARTH_RADIUS_M)
	var lon: float = AppConfig.WORLD_ORIGIN_LON + rad_to_deg(xz.x / (EARTH_RADIUS_M * cos_lat0))
	return PackedFloat64Array([lat, lon])
