/**
 * Local tangent-plane projection for the iCityLive world.
 *
 * Must stay numerically identical to client/src/geo/geo_projection.gd.
 * Both sides are tested against test/fixtures/geo_projection.json.
 * See TECHNICAL_ARCHITECTURE.md §4.1.
 */

/** Mean Earth radius (IUGG), metres. */
export const EARTH_RADIUS_M = 6371008.8;

/** World origin (Sultanahmet). Changing it invalidates all chunk data. */
export const WORLD_ORIGIN = { lat: 41.0082, lon: 28.9784 } as const;

const DEG = Math.PI / 180;
const COS_LAT0 = Math.cos(WORLD_ORIGIN.lat * DEG);

/** Projects WGS84 degrees to local metres: x = east, z = south (Godot -Z is north). */
export function project(lat: number, lon: number): [number, number] {
  const x = EARTH_RADIUS_M * COS_LAT0 * (lon - WORLD_ORIGIN.lon) * DEG;
  const z = 0 - EARTH_RADIUS_M * (lat - WORLD_ORIGIN.lat) * DEG; // "0 -" avoids -0 at the origin
  return [x, z];
}

/** Inverse of {@link project}. Returns [lat, lon] in degrees. */
export function unproject(x: number, z: number): [number, number] {
  const lat = WORLD_ORIGIN.lat - z / EARTH_RADIUS_M / DEG;
  const lon = WORLD_ORIGIN.lon + x / (EARTH_RADIUS_M * COS_LAT0) / DEG;
  return [lat, lon];
}

/** Great-circle distance in metres (haversine). Used only to validate the projection. */
export function haversineM(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const dLat = (lat2 - lat1) * DEG;
  const dLon = (lon2 - lon1) * DEG;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * DEG) * Math.cos(lat2 * DEG) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_RADIUS_M * Math.asin(Math.sqrt(a));
}
