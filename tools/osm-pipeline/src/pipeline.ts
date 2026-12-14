/**
 * Pure pipeline: Overpass JSON + region config -> chunk documents + manifest.
 * No I/O here so it can be tested end to end on fixtures.
 */
import { project, unproject, WORLD_ORIGIN } from "./geo.ts";
import {
  centroid, isSelfIntersecting, openAndDedupe, pointInRing, roundRing, signedArea,
  simplifyLine, simplifyRing, withWinding, type Pt, type Ring,
} from "./geometry.ts";
import { OsmIndex, extractBuildings, extractRoads, ROAD_WIDTHS_M, type OverpassResponse, type LatLonRing } from "./osm.ts";
import { classify, formatAddress, resolveHeight, CATEGORIES, type Category, type HeightSource } from "./classify.ts";
import { chunkKey, chunkOf, splitPolylineByChunk } from "./chunking.ts";

/** Chunk + manifest schema. 2 = binary chunks (`chunks/<i>_<j>.bin`, src/binary.ts). */
export const SCHEMA_VERSION = 2;
export const ATTRIBUTION = "© OpenStreetMap contributors";

export interface RegionConfig {
  id: string;
  name: string;
  bbox: { south: number; west: number; north: number; east: number };
  chunk_size_m: number;
  simplify_tolerance_m: number;
  min_footprint_area_m2: number;
}

export interface BuildingDoc {
  id: string; cat: Category; h: number; lv: number | null;
  outer: Pt[]; holes?: Pt[][]; name?: string; addr?: string;
}
export interface RoadDoc { id: string; cls: string; w: number; name?: string; pts: Pt[] }
export interface ChunkDoc { schema: number; chunk: [number, number]; buildings: BuildingDoc[]; roads: RoadDoc[] }

export interface BuildStats {
  buildings: number; roads: number; chunks: number;
  dropped: { unresolved: number; outside_bbox: number; too_small: number; degenerate: number };
  self_intersecting: number;
  height_source: Record<HeightSource, number>;
  categories: Record<Category, number>;
  vertices_in: number; vertices_out: number;
  max_buildings_per_chunk: number; max_footprint_vertices_per_chunk: number;
}

export interface Manifest {
  schema: number; region: string; name: string;
  origin: { lat: number; lon: number };
  bbox: RegionConfig["bbox"];
  bounds_m: { min_x: number; min_z: number; max_x: number; max_z: number };
  chunk_size_m: number;
  /** Chunk file format: "bin" (src/binary.ts). */
  format: "bin";
  chunks: Array<{ i: number; j: number; buildings: number; roads: number; bytes?: number }>;
  source: { osm_base: string | null; snapshot: string };
  attribution: string;
  stats: BuildStats;
}

function projectRing(r: LatLonRing): Ring {
  return openAndDedupe(r.map(([lat, lon]) => project(lat, lon)));
}

/** Builds all chunk documents and the manifest for a region. Deterministic. */
export function buildRegion(raw: OverpassResponse, cfg: RegionConfig, snapshotName: string): { manifest: Manifest; chunks: Map<string, ChunkDoc> } {
  const idx = new OsmIndex(raw);
  const { polygons, dropped: unresolved } = extractBuildings(idx);
  const size = cfg.chunk_size_m, tol = cfg.simplify_tolerance_m;

  const [minX, maxZ] = project(cfg.bbox.south, cfg.bbox.west);
  const [maxX, minZ] = project(cfg.bbox.north, cfg.bbox.east);
  const bboxRing: Ring = [[minX, minZ], [maxX, minZ], [maxX, maxZ], [minX, maxZ]];

  const stats: BuildStats = {
    buildings: 0, roads: 0, chunks: 0,
    dropped: { unresolved, outside_bbox: 0, too_small: 0, degenerate: 0 },
    self_intersecting: 0,
    height_source: { height: 0, levels: 0, default: 0 },
    categories: Object.fromEntries(CATEGORIES.map((c) => [c, 0])) as Record<Category, number>,
    vertices_in: 0, vertices_out: 0, max_buildings_per_chunk: 0, max_footprint_vertices_per_chunk: 0,
  };

  const chunks = new Map<string, ChunkDoc>();
  const getChunk = (c: [number, number]) => {
    const k = chunkKey(c);
    let doc = chunks.get(k);
    if (!doc) { doc = { schema: SCHEMA_VERSION, chunk: c, buildings: [], roads: [] }; chunks.set(k, doc); }
    return doc;
  };

  for (const poly of polygons) {
    // A multipolygon with several outers becomes several buildings sharing tags.
    poly.outers.forEach((outerLL, oi) => {
      const id = poly.outers.length > 1 ? `${poly.id}_${oi}` : poly.id;
      let outer = projectRing(outerLL);
      stats.vertices_in += outer.length;
      if (outer.length < 3) { stats.dropped.degenerate++; return; }
      const c = centroid(outer);
      if (!pointInRing(c, bboxRing)) { stats.dropped.outside_bbox++; return; }
      if (Math.abs(signedArea(outer)) < cfg.min_footprint_area_m2) { stats.dropped.too_small++; return; }
      outer = roundRing(withWinding(simplifyRing(outer, tol), true));
      if (outer.length < 3 || Math.abs(signedArea(outer)) < cfg.min_footprint_area_m2) { stats.dropped.degenerate++; return; }
      if (isSelfIntersecting(outer)) stats.self_intersecting++;

      const holes: Ring[] = [];
      for (const innerLL of poly.inners) {
        let h = projectRing(innerLL);
        if (h.length < 3 || !pointInRing(h[0], outer)) continue;
        h = roundRing(withWinding(simplifyRing(h, tol), false));
        if (h.length >= 3 && Math.abs(signedArea(h)) >= cfg.min_footprint_area_m2) holes.push(h);
      }

      const cat = classify(poly.tags);
      const { h, lv, src } = resolveHeight(poly.id, poly.tags, cat);
      const doc: BuildingDoc = { id, cat, h, lv, outer };
      if (holes.length) doc.holes = holes;
      const name = poly.tags["name"]; if (name) doc.name = name;
      const addr = formatAddress(poly.tags); if (addr) doc.addr = addr;

      stats.vertices_out += outer.length + holes.reduce((s, r) => s + r.length, 0);
      stats.categories[cat]++;
      stats.height_source[src]++;
      stats.buildings++;
      getChunk(chunkOf(c, size)).buildings.push(doc);
    });
  }

  for (const road of extractRoads(idx)) {
    const pts = simplifyLine(road.points.map(([lat, lon]) => project(lat, lon)), tol);
    const cls = road.tags.highway;
    let kept = false;
    for (const piece of splitPolylineByChunk(pts, size)) {
      const mid = piece.pts[Math.floor(piece.pts.length / 2)];
      if (!pointInRing(mid, bboxRing)) continue;
      const r2p = piece.pts.map(([x, z]) => [Math.round(x * 100) / 100, Math.round(z * 100) / 100] as Pt);
      const doc: RoadDoc = { id: road.id, cls, w: ROAD_WIDTHS_M[cls], pts: r2p };
      if (road.tags.name) doc.name = road.tags.name;
      getChunk(piece.chunk).roads.push(doc);
      kept = true;
    }
    if (kept) stats.roads++;
  }

  const byId = (a: { id: string }, b: { id: string }) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  const sorted = new Map([...chunks.entries()].sort(([, a], [, b]) => a.chunk[0] - b.chunk[0] || a.chunk[1] - b.chunk[1]));
  for (const doc of sorted.values()) {
    doc.buildings.sort(byId);
    doc.roads.sort((a, b) => byId(a, b) || a.pts[0][0] - b.pts[0][0] || a.pts[0][1] - b.pts[0][1]);
    stats.max_buildings_per_chunk = Math.max(stats.max_buildings_per_chunk, doc.buildings.length);
    const v = doc.buildings.reduce((s, b) => s + b.outer.length + (b.holes ?? []).reduce((t, r) => t + r.length, 0), 0);
    stats.max_footprint_vertices_per_chunk = Math.max(stats.max_footprint_vertices_per_chunk, v);
  }
  stats.chunks = sorted.size;

  const r2 = (x: number) => Math.round(x * 100) / 100;
  const manifest: Manifest = {
    schema: SCHEMA_VERSION, region: cfg.id, name: cfg.name,
    origin: { lat: WORLD_ORIGIN.lat, lon: WORLD_ORIGIN.lon },
    bbox: cfg.bbox,
    bounds_m: { min_x: r2(minX), min_z: r2(minZ), max_x: r2(maxX), max_z: r2(maxZ) },
    chunk_size_m: size,
    format: "bin",
    chunks: [...sorted.values()].map((d) => ({ i: d.chunk[0], j: d.chunk[1], buildings: d.buildings.length, roads: d.roads.length })),
    source: { osm_base: raw.osm3s?.timestamp_osm_base ?? null, snapshot: snapshotName },
    attribution: ATTRIBUTION,
    stats,
  };
  return { manifest, chunks: sorted };
}

/** Overpass QL for a region's buildings and roads. */
export function overpassQuery(cfg: RegionConfig): string {
  const { south, west, north, east } = cfg.bbox;
  const bb = `(${south},${west},${north},${east})`;
  return `[out:json][timeout:120];(way["building"]${bb};relation["building"]["type"="multipolygon"]${bb};way["highway"]${bb};);out body;>;out skel qt;`;
}

export { unproject };
