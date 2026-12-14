/**
 * Building export for the server import (architecture §14.4). Pure: chunk
 * documents + OSM neighbourhood outlines -> NDJSON lines in WGS84, carrying the
 * same building ids and descriptive facts as the client chunks.
 *
 * Line types (one JSON object per line, header first):
 *   {"type":"header", format, version, region, name, snapshot, osm_timestamp, chunk_size_m, buildings, mahalleler}
 *   {"type":"mahalle", key, name, osm_id, polygons: [[outer, ...holes], ...]}       rings as [lon, lat]
 *   {"type":"building", id, polygon: [outer, ...holes], centroid, area_m2, cat, use, fr, ld, h, el, mahalle, chunk, name?, addr?}
 * Map facts only: no prices, owners or purchasable flags beyond GDD §3 type eligibility.
 */
import { project, unproject } from "./geo.ts";
import { centroid, pointInRing, signedArea, simplifyRing, type Pt, type Ring } from "./geometry.ts";
import { OsmIndex, extractPolygons, type OverpassResponse } from "./osm.ts";
import { normName } from "./districts.ts";
import type { ChunkDoc, RegionConfig } from "./pipeline.ts";

/** Export format id and version; bump the version when a field changes meaning. */
export const EXPORT_FORMAT = "icitylive-buildings";
export const EXPORT_VERSION = 1;
/** OSM admin level of a mahalle in Turkey. */
export const MAHALLE_ADMIN_LEVEL = "8";

/** A neighbourhood outline: rings in projected metres (for lookup) and WGS84 (for export). */
export interface Mahalle {
  key: string; name: string; osm_id: string;
  /** Outer rings in projected metres. */
  outers: Ring[];
  /** Polygons as [outer, ...holes], each ring [lon, lat]. */
  polygons: Array<Array<Array<[number, number]>>>;
}

/** Rounds to 7 decimals (~1 cm), enough for footprints and stable in text. */
function r7(v: number): number { return Math.round(v * 1e7) / 1e7; }

/** Converts a projected ring to closed [lon, lat] (GeoJSON order, first point repeated). */
export function ringToLonLat(ring: readonly Pt[]): Array<[number, number]> {
  const out = ring.map(([x, z]) => { const [lat, lon] = unproject(x, z); return [r7(lon), r7(lat)] as [number, number]; });
  if (out.length > 0) out.push([out[0][0], out[0][1]]);
  return out;
}

/**
 * Mahalle outlines from the snapshot's admin_level 8 boundaries (already fetched
 * for §13.9). Several relations with the same normalised name are merged.
 */
export function extractMahalleler(raw: OverpassResponse): Mahalle[] {
  const idx = new OsmIndex(raw);
  const { polygons } = extractPolygons(idx, (t) => t.boundary === "administrative" && t.admin_level === MAHALLE_ADMIN_LEVEL && !!t.name);
  const byKey = new Map<string, Mahalle>();
  for (const p of polygons) {
    const key = normName(p.tags.name);
    if (key === "") continue;
    let m = byKey.get(key);
    if (!m) { m = { key, name: p.tags.name, osm_id: p.id, outers: [], polygons: [] }; byKey.set(key, m); }
    const toLL = (r: Array<[number, number]>) => {
      const ll = r.map(([lat, lon]) => [r7(lon), r7(lat)] as [number, number]);
      const [a, b] = [ll[0], ll[ll.length - 1]];
      if (a[0] !== b[0] || a[1] !== b[1]) ll.push([a[0], a[1]]);
      return ll;
    };
    for (const o of p.outers) {
      const projected = o.map(([lat, lon]) => project(lat, lon));
      m.outers.push(projected);
      // Holes are kept with the outer that contains them.
      const holes = p.inners.filter((h) => h.length > 0 && pointInRing(project(h[0][0], h[0][1]), projected));
      m.polygons.push([toLL(o), ...holes.map(toLL)]);
    }
  }
  return [...byKey.values()].sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
}

/** The mahalle whose outline contains [p] (projected metres), or null. */
export function mahalleAt(p: Pt, mahalleler: readonly Mahalle[]): Mahalle | null {
  for (const m of mahalleler) for (const o of m.outers) if (pointInRing(p, o)) return m;
  return null;
}

/** Header fields that do not come from the chunks. */
export interface ExportMeta { snapshot: string; osm_timestamp: string | null }

/**
 * Builds the export lines, buildings sorted by id. Footprint area is the outer
 * minus holes, in square metres of the projected plane (as on the client).
 */
export function exportBuildings(chunks: Map<string, ChunkDoc>, cfg: RegionConfig, mahalleler: readonly Mahalle[], meta: ExportMeta): string[] {
  const rows: Array<{ id: string; line: string }> = [];
  for (const doc of chunks.values()) {
    for (const b of doc.buildings) {
      const c = centroid(b.outer);
      const [clat, clon] = unproject(c[0], c[1]);
      const area = Math.abs(signedArea(b.outer)) - (b.holes ?? []).reduce((s, h) => s + Math.abs(signedArea(h)), 0);
      const rec: Record<string, unknown> = {
        type: "building", id: b.id,
        polygon: [ringToLonLat(b.outer), ...(b.holes ?? []).map(ringToLonLat)],
        centroid: [r7(clon), r7(clat)],
        area_m2: Math.round(area * 10) / 10,
        cat: b.cat, use: b.use, fr: b.fr, ld: b.ld, h: b.h, el: b.el,
        mahalle: mahalleAt(c, mahalleler)?.key ?? null,
        chunk: doc.chunk,
      };
      if (b.name) rec.name = b.name;
      if (b.addr) rec.addr = b.addr;
      rows.push({ id: b.id, line: JSON.stringify(rec) });
    }
  }
  rows.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const header = {
    type: "header", format: EXPORT_FORMAT, version: EXPORT_VERSION, region: cfg.id, name: cfg.name,
    snapshot: meta.snapshot, osm_timestamp: meta.osm_timestamp, chunk_size_m: cfg.chunk_size_m,
    buildings: rows.length, mahalleler: mahalleler.length,
  };
  const mahalleLines = mahalleler.map((m) => JSON.stringify({ type: "mahalle", key: m.key, name: m.name, osm_id: m.osm_id, polygons: m.polygons }));
  return [JSON.stringify(header), ...mahalleLines, ...rows.map((r) => r.line)];
}

/** Client file `mahalleler.json`: neighbourhood outlines for the location label (architecture §14.8). */
export interface MahalleIndexDoc {
  format: 1;
  /** District shown after the mahalle name, e.g. "Fatih". */
  district: string;
  /** Display name without " Mahallesi"; outers as flat [x0, z0, x1, z1, ...] in metres, 1 decimal. */
  mahalleler: Array<{ name: string; outers: number[][] }>;
}

/** Title-cases an upper-case Turkish name: "FATİH" -> "Fatih". */
export function turkishTitle(s: string): string {
  return s.toLocaleLowerCase("tr-TR").split(" ").map((w) => w.charAt(0).toLocaleUpperCase("tr-TR") + w.slice(1)).join(" ");
}

/** Builds the client's mahalle index, outlines simplified to [tolerance] metres. */
export function mahalleIndex(mahalleler: readonly Mahalle[], district: string, tolerance = 5): MahalleIndexDoc {
  return {
    format: 1,
    district: district ? turkishTitle(district) : "",
    mahalleler: mahalleler.map((m) => ({
      name: m.name.replace(/\s+Mahallesi$/u, ""),
      outers: m.outers.map((o) => simplifyRing(o, tolerance).flatMap(([x, z]) => [Math.round(x * 10) / 10, Math.round(z * 10) / 10])),
    })),
  };
}
