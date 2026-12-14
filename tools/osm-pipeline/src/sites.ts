/**
 * Landmark grounds (architecture §14.6, Kaan's decision 14 Dec 2026): palace,
 * museum, mosque-complex (külliye), school and hospital grounds mapped in OSM as
 * areas. A building whose centroid lies inside such an area belongs to the
 * landmark and is never for sale (it becomes use "landmark"). Pure.
 */
import { project } from "./geo.ts";
import { pointInRing, signedArea, type Pt, type Ring } from "./geometry.ts";
import { OsmIndex, extractPolygons, type Tags } from "./osm.ts";

/** Tag values that mark landmark grounds (areas, not buildings). */
export const SITE_TAGS: Readonly<Record<string, readonly string[]>> = {
  historic: ["palace", "castle", "monastery", "archaeological_site", "fort"],
  tourism: ["museum", "zoo"],
  amenity: ["place_of_worship", "school", "university", "college", "hospital", "kindergarten"],
  landuse: ["religious", "education", "military"],
};
/** Larger areas are ignored: they are districts or heritage zones, not one landmark's grounds. */
export const MAX_SITE_AREA_M2 = 1_500_000;

/** True when the tags describe landmark grounds (and not a building). */
export function isSiteTags(t: Tags): boolean {
  if (t.building !== undefined && t.building !== "no") return false;
  for (const [k, values] of Object.entries(SITE_TAGS)) if (t[k] !== undefined && values.includes(t[k])) return true;
  return false;
}

/** Overpass clauses that fetch site areas inside `bb` ("(s,w,n,e)"). */
export function siteQuery(bb: string): string {
  return Object.entries(SITE_TAGS).map(([k, v]) => {
    const re = `^(${v.join("|")})$`;
    return `way["${k}"~"${re}"]${bb};relation["${k}"~"${re}"]["type"="multipolygon"]${bb};`;
  }).join("");
}

/** One site outline in projected metres with its bounding box. */
export interface Site { id: string; ring: Ring; x0: number; z0: number; x1: number; z1: number }

/** Site outlines from a snapshot (outer rings; holes ignored), sized-capped. */
export function extractSites(idx: OsmIndex): Site[] {
  const out: Site[] = [];
  for (const p of extractPolygons(idx, isSiteTags).polygons) {
    p.outers.forEach((o, k) => {
      const ring = o.map(([lat, lon]) => project(lat, lon));
      if (ring.length < 4 || Math.abs(signedArea(ring)) > MAX_SITE_AREA_M2) return;
      let x0 = Infinity, z0 = Infinity, x1 = -Infinity, z1 = -Infinity;
      for (const [x, z] of ring) { x0 = Math.min(x0, x); z0 = Math.min(z0, z); x1 = Math.max(x1, x); z1 = Math.max(z1, z); }
      out.push({ id: p.outers.length > 1 ? `${p.id}_${k}` : p.id, ring, x0, z0, x1, z1 });
    });
  }
  return out;
}

/** The first site containing `p`, or null. */
export function siteAt(p: Pt, sites: readonly Site[]): Site | null {
  for (const s of sites) {
    if (p[0] < s.x0 || p[0] > s.x1 || p[1] < s.z0 || p[1] > s.z1) continue;
    if (pointInRing(p, s.ring)) return s;
  }
  return null;
}
