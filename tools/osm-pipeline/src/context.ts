/**
 * Context ring (TECHNICAL_ARCHITECTURE.md §13.11): the districts around a region, drawn
 * dimmed and not selectable so the city does not end at the region edge.
 *
 * Built from its own light snapshot (buildings, coastline and green/water areas only) with
 * the ordinary pipeline, then everything the region itself draws is removed: buildings and
 * areas whose centroid lies inside the region (bbox and mask), and the part of the sea
 * inside the region bbox (the region draws the sea up to its bbox, §13.1). What is left is
 * turned into far LOD tiles (src/lod.ts) of 2 km with a smaller triangle budget.
 */
import { project } from "./geo.ts";
import { centroid, clipRingToRect, pointInRing, roundRing, signedArea, withWinding, type Pt, type Ring } from "./geometry.ts";
import type { Rect } from "./coast.ts";
import { buildRegion, type ChunkDoc, type RegionConfig, type AreaDoc } from "./pipeline.ts";
import { buildLodTiles, type LodTile } from "./lod.ts";
import type { OverpassResponse } from "./osm.ts";

/** Context tiles are 2 km (8 × 8 chunks): a quarter of the draw calls of 1 km tiles. */
export const CONTEXT_TILE_CHUNKS = 8;
/** Building triangles per 2 km context tile (≈ 1.2 k per km², a sixth of the region's far tiles):
 *  keeps the whole context near 100 k triangles at full zoom-out (§13.11). */
export const CONTEXT_TILE_TRIANGLES = 5_000;
/** Context buildings smaller than this are left out (sheds and kiosks add nothing at that range). */
export const MIN_CONTEXT_AREA_M2 = 40;
const MIN_PIECE_M2 = 4;

/** True when point p (projected metres) lies inside the region: in its bbox and its mask. */
export function regionContains(cfg: RegionConfig): (p: Pt) => boolean {
  const r = regionRect(cfg);
  const bbox: Ring = [[r.minX, r.minZ], [r.maxX, r.minZ], [r.maxX, r.maxZ], [r.minX, r.maxZ]];
  const mask: Ring | null = cfg.mask ? cfg.mask.map(([lat, lon]) => project(lat, lon)) : null;
  return (p) => pointInRing(p, bbox) && (mask === null || pointInRing(p, mask));
}

/** Region bbox in projected metres (z grows to the south). */
export function regionRect(cfg: RegionConfig): Rect {
  const [minX, maxZ] = project(cfg.bbox.south, cfg.bbox.west);
  const [maxX, minZ] = project(cfg.bbox.north, cfg.bbox.east);
  return { minX, minZ, maxX, maxZ };
}

/** Parts of rectangle `a` outside rectangle `hole`: up to four rectangles, none when `hole` covers `a`. */
export function rectMinus(a: Rect, hole: Rect): Rect[] {
  if (hole.maxX <= a.minX || hole.minX >= a.maxX || hole.maxZ <= a.minZ || hole.minZ >= a.maxZ) return [a];
  const out: Rect[] = [];
  // Full-width bands above and below the hole, then the left and right parts beside it.
  if (hole.minZ > a.minZ) out.push({ minX: a.minX, minZ: a.minZ, maxX: a.maxX, maxZ: hole.minZ });
  if (hole.maxZ < a.maxZ) out.push({ minX: a.minX, minZ: hole.maxZ, maxX: a.maxX, maxZ: a.maxZ });
  const z0 = Math.max(a.minZ, hole.minZ), z1 = Math.min(a.maxZ, hole.maxZ);
  if (hole.minX > a.minX) out.push({ minX: a.minX, minZ: z0, maxX: hole.minX, maxZ: z1 });
  if (hole.maxX < a.maxX) out.push({ minX: hole.maxX, minZ: z0, maxX: a.maxX, maxZ: z1 });
  return out;
}

/** Removes from context chunks what the region draws (see the file header). Roads and
 *  point features are dropped: the context shows buildings, green, water and sea only. */
export function subtractRegion(chunks: Map<string, ChunkDoc>, cfg: RegionConfig): Map<string, ChunkDoc> {
  const inside = regionContains(cfg);
  const hole = regionRect(cfg);
  const out = new Map<string, ChunkDoc>();
  for (const [key, doc] of chunks) {
    const buildings = doc.buildings.filter((b) => !inside(centroid(b.outer)) && Math.abs(signedArea(b.outer)) >= MIN_CONTEXT_AREA_M2);
    const areas: AreaDoc[] = [];
    for (const a of doc.areas) {
      if (!a.id.startsWith("sea")) {
        if (!inside(centroid(a.ring))) areas.push(a);
        continue;
      }
      // The piece is already clipped to its chunk: cut the region bbox out of it.
      const xs = a.ring.map((p) => p[0]), zs = a.ring.map((p) => p[1]);
      const box: Rect = { minX: Math.min(...xs), minZ: Math.min(...zs), maxX: Math.max(...xs), maxZ: Math.max(...zs) };
      for (const r of rectMinus(box, hole)) {
        const piece = roundRing(clipRingToRect(a.ring, r.minX, r.minZ, r.maxX, r.maxZ));
        if (piece.length >= 3 && Math.abs(signedArea(piece)) >= MIN_PIECE_M2) areas.push({ id: a.id, kind: a.kind, ring: withWinding(piece, true) });
      }
    }
    if (buildings.length || areas.length) out.set(key, { ...doc, buildings, areas, roads: [], points: [] });
  }
  return out;
}

/** Builds the context tiles of region `cfg` from its context snapshot. */
export function buildContext(raw: OverpassResponse, cfg: RegionConfig, snapshotName: string): { tiles: Map<string, LodTile>; buildings: number; osmBase: string | null } {
  if (!cfg.context) throw new Error(`region ${cfg.id} has no context bbox`);
  const ctxCfg: RegionConfig = { ...cfg, id: `${cfg.id}_context`, bbox: cfg.context.bbox, mask: undefined, ibb_district: undefined, context: undefined };
  const { chunks } = buildRegion(raw, ctxCfg, snapshotName);
  const kept = subtractRegion(chunks, cfg);
  let buildings = 0;
  for (const d of kept.values()) buildings += d.buildings.length;
  return { tiles: buildLodTiles(kept, CONTEXT_TILE_TRIANGLES, CONTEXT_TILE_CHUNKS), buildings, osmBase: raw.osm3s?.timestamp_osm_base ?? null };
}

/** Overpass QL for a context snapshot: buildings, coastline and green/water areas only. */
export function contextQuery(cfg: RegionConfig): string {
  if (!cfg.context) throw new Error(`region ${cfg.id} has no context bbox`);
  const { south, west, north, east } = cfg.context.bbox;
  const bb = `(${south},${west},${north},${east})`;
  return `[out:json][timeout:300];(` +
    `way["building"]${bb};relation["building"]["type"="multipolygon"]${bb};` +
    `way["leisure"~"^(park|garden)$"]${bb};relation["leisure"~"^(park|garden)$"]${bb};` +
    `way["landuse"~"^(grass|recreation_ground|forest|cemetery)$"]${bb};relation["landuse"~"^(cemetery|forest)$"]${bb};` +
    `way["natural"~"^(water|wood|coastline)$"]${bb};relation["natural"="water"]${bb};way["amenity"="grave_yard"]${bb};` +
    `);out body;>;out skel qt;`;
}
