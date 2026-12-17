/**
 * Pure pipeline: Overpass JSON + region config -> chunk documents + manifest.
 * No I/O here so it can be tested end to end on fixtures.
 */
import { project, unproject, WORLD_ORIGIN } from "./geo.ts";
import {
  centroid, clipRingToRect, isSelfIntersecting, openAndDedupe, pointInRing, roundRing, signedArea,
  simplifyLine, simplifyRing, withWinding, type Pt, type Ring,
} from "./geometry.ts";
import {
  OsmIndex, extractPolygons, extractBuildings, extractRoads, extractAreas, extractPoints, extractCoastlines, extractPois, ROAD_WIDTHS_M,
  type OverpassResponse, type LatLonRing, type AreaKind, type PointKind,
} from "./osm.ts";
import { classify, formatAddress, formOf, resolveHeight, LEVEL_HEIGHT_M, ROOF_ALLOWANCE_M, CATEGORIES, type Category, type Form, type HeightSource } from "./classify.ts";
import { chunkKey, chunkOf, splitPolylineByChunk } from "./chunking.ts";
import { landmarkSpec, type LandmarkTable } from "./landmarks.ts";
import { joinChains, seaRings, type Rect } from "./coast.ts";
import { normName, floorsFor, districtAt, type District, type FloorCounts } from "./districts.ts";
import { useOf, isEligible, keepsName, frontage, nearestDistance, SegmentGrid, MAIN_ROADS, type Use } from "./property.ts";
import { extractSites, siteAt, siteQuery } from "./sites.ts";

/** Chunk + manifest schema. 2 = binary chunks; 3 = + ground areas and point features (src/binary.ts). */
export const SCHEMA_VERSION = 5;
/** Categories whose default height may come from neighbourhood floor statistics (§13.9). */
export const DISTRICT_HEIGHT_CATEGORIES = new Set<Category>(["residential", "commercial", "office", "retail", "hotel", "other"]);
/** Smaller footprints (kiosks, sheds) keep the plain default height. */
export const MIN_DISTRICT_HEIGHT_AREA_M2 = 40;
/** Simplification tolerance for ground areas (metres); they are flat fills. */
export const AREA_TOLERANCE_M = 0.5;
/** Ground area pieces smaller than this (after clipping to a chunk) are dropped. */
export const MIN_AREA_M2 = 4;
/** Buildings reaching further than this from their chunk centre are dropped: chunk
 * coordinates are int16 cm (±327 m, §13.2). Only wall-like giants hit it (the land walls
 * mapped as one building); real landmarks get models in step 2.7. */
export const MAX_BUILDING_REACH_M = 320;
/** Road classes that carry traffic: they get sidewalks and crossings (§13.6.2). */
export const VEHICLE_ROADS = new Set(["motorway", "trunk", "primary", "secondary", "tertiary", "residential", "unclassified", "living_street", "service"]);
export const ATTRIBUTION = "© OpenStreetMap contributors";
/** Added when İBB floor statistics set heights (İBB Açık Veri Lisansı 1.0 asks for attribution). */
export const IBB_ATTRIBUTION = "İBB Açık Veri";
/** The client's ground shader holds at most this many mask points (§13.11). */
export const MAX_MASK_POINTS = 32;

export interface RegionConfig {
  id: string;
  name: string;
  bbox: { south: number; west: number; north: number; east: number };
  chunk_size_m: number;
  simplify_tolerance_m: number;
  min_footprint_area_m2: number;
  /** Optional region outline as [lat, lon] pairs (§13.1): features whose centroid, road
   * midpoint or position lies outside it are dropped, like those outside the bbox. */
  mask?: Array<[number, number]>;
  /** Optional surrounding area drawn dimmed and not selectable (§13.11). It has its own,
   *  lighter snapshot (raw/<id>.context.osm.json.gz, src/context.ts). */
  context?: { bbox: { south: number; west: number; north: number; east: number } };
  /** İBB district (ilçe) whose neighbourhood floor statistics set default heights (§13.9), e.g. "FATİH". */
  ibb_district?: string;
}

export interface BuildingDoc {
  id: string; cat: Category; h: number; lv: number | null;
  outer: Pt[]; holes?: Pt[][]; name?: string; addr?: string;
  /** Architectural form for special shapes (mosque, church, …); omitted for ordinary buildings. */
  form?: Form;
  /** Landmark spec (src/landmarks.ts); present only for buildings in landmarks.json. */
  lm?: string;
  /** Descriptive property facts (§13.8): use class, main-road frontage (m), metres to the
   *  nearest landmark (null: none in the region) and GDD §3 eligibility. */
  use: Use; fr: number; ld: number | null; el: boolean;
}
export interface RoadDoc { id: string; cls: string; w: number; name?: string; pts: Pt[] }
/** Flat ground fill, already clipped to its chunk. */
export interface AreaDoc { id: string; kind: AreaKind; ring: Pt[] }
/** Point feature. Crossings carry the road direction `a` (radians, 0..π) and road width `w`. */
export interface PointDoc { kind: PointKind; p: Pt; a?: number; w?: number }
export interface ChunkDoc {
  schema: number; chunk: [number, number]; buildings: BuildingDoc[]; roads: RoadDoc[];
  areas: AreaDoc[]; points: PointDoc[];
}

export interface BuildStats {
  buildings: number; roads: number; chunks: number;
  areas: Record<AreaKind, number>; points: Record<PointKind, number>;
  forms: Partial<Record<Form, number>>;
  /** Landmark ids found in this region (sorted), from landmarks.json (§13.5). */
  landmarks: string[];
  /** Sea rings built from coastlines and the chunk pieces they were cut into. */
  sea: { rings: number; pieces: number };
  /** Buildings per use class and how many GDD §3 lets be sold (§13.8). */
  uses: Record<Use, number>; eligible: number; with_frontage: number;
  /** OSM names dropped from sellable buildings (§22.1: no real business or owner names on them). */
  names_dropped: number;
  /** Neighbourhoods whose İBB floor statistics set heights (normalised names, sorted). */
  districts_used: string[];
  /** Buildings whose "other" category came from a shop/office/hotel node inside them (§13.9). */
  poi_categorised: number;
  /** Buildings that became landmarks because they stand inside landmark grounds (src/sites.ts). */
  in_site: number;
  dropped: { unresolved: number; outside_bbox: number; outside_mask: number; too_small: number; degenerate: number; oversize: number };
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
  /** Region mask in projected metres [x, z] (§13.11: the client dims the ground outside it). */
  mask_m?: Array<[number, number]>;
  chunk_size_m: number;
  /** Chunk file format: "bin" (src/binary.ts). */
  format: "bin";
  chunks: Array<{ i: number; j: number; buildings: number; roads: number; areas: number; points: number; bytes?: number }>;
  source: { osm_base: string | null; snapshot: string };
  attribution: string;
  stats: BuildStats;
  /** Far LOD tiles (src/lod.ts, §13.4); filled by build.ts. */
  lod?: { tile_chunks: number; tiles: Array<{ i: number; j: number; buildings: number; dropped: number; triangles: number; bytes: number }> };
  /** Context tiles around the region (src/context.ts, §13.11); filled by build.ts when the
   *  region has a context snapshot. Same ICL1 format as `lod`, in context/<i>_<j>.bin. */
  context?: {
    tile_chunks: number; bbox: RegionConfig["bbox"]; bounds_m: Manifest["bounds_m"]; source: { osm_base: string | null; snapshot: string };
    buildings: number; tiles: Array<{ i: number; j: number; buildings: number; dropped: number; triangles: number; bytes: number }>;
  };
}

function projectRing(r: LatLonRing): Ring {
  return openAndDedupe(r.map(([lat, lon]) => project(lat, lon)));
}

/** Builds all chunk documents and the manifest for a region. Deterministic. */
export function buildRegion(raw: OverpassResponse, cfg: RegionConfig, snapshotName: string, landmarks: LandmarkTable = {},
    floors: Map<string, FloorCounts> = new Map()): { manifest: Manifest; chunks: Map<string, ChunkDoc> } {
  const idx = new OsmIndex(raw);
  const { polygons, dropped: unresolved } = extractBuildings(idx);
  const size = cfg.chunk_size_m, tol = cfg.simplify_tolerance_m;

  const [minX, maxZ] = project(cfg.bbox.south, cfg.bbox.west);
  const [maxX, minZ] = project(cfg.bbox.north, cfg.bbox.east);
  const bboxRing: Ring = [[minX, minZ], [maxX, minZ], [maxX, maxZ], [minX, maxZ]];
  const maskRing: Ring | null = cfg.mask ? cfg.mask.map(([lat, lon]) => project(lat, lon)) : null;
  if (maskRing && maskRing.length > MAX_MASK_POINTS) throw new Error(`region mask has ${maskRing.length} points; the client takes at most ${MAX_MASK_POINTS}`);
  /** "bbox" / "mask" when p is outside the region, "" when inside. */
  const outside = (p: Pt): "" | "bbox" | "mask" =>
    !pointInRing(p, bboxRing) ? "bbox" : maskRing && !pointInRing(p, maskRing) ? "mask" : "";

  const stats: BuildStats = {
    buildings: 0, roads: 0, chunks: 0,
    areas: { park: 0, square: 0, cemetery: 0, water: 0 },
    points: { tree: 0, lamp: 0, bench: 0, crossing: 0 },
    forms: {},
    landmarks: [],
    sea: { rings: 0, pieces: 0 },
    uses: { residential: 0, retail: 0, office: 0, landmark: 0, other: 0 }, eligible: 0, with_frontage: 0, names_dropped: 0, poi_categorised: 0, in_site: 0,
    dropped: { unresolved, outside_bbox: 0, outside_mask: 0, too_small: 0, degenerate: 0, oversize: 0 },
    self_intersecting: 0,
    height_source: { height: 0, levels: 0, default: 0, district: 0 },
    districts_used: [],
    categories: Object.fromEntries(CATEGORIES.map((c) => [c, 0])) as Record<Category, number>,
    vertices_in: 0, vertices_out: 0, max_buildings_per_chunk: 0, max_footprint_vertices_per_chunk: 0,
  };

  // Neighbourhood outlines from OSM that have İBB floor statistics (§13.9).
  const districts: District[] = [];
  if (floors.size > 0) {
    const { polygons: adm } = extractPolygons(idx, (t) =>
      t.boundary === "administrative" && ["8", "9", "10"].includes(t.admin_level ?? "") && !!t.name);
    for (const a of adm) {
      const name = normName(a.tags.name);
      if (floors.has(name)) for (const o of a.outers) districts.push({ name, ring: projectRing(o) });
    }
  }
  const districtNames = new Set<string>();

  const chunks = new Map<string, ChunkDoc>();
  const getChunk = (c: [number, number]) => {
    const k = chunkKey(c);
    let doc = chunks.get(k);
    if (!doc) { doc = { schema: SCHEMA_VERSION, chunk: c, buildings: [], roads: [], areas: [], points: [] }; chunks.set(k, doc); }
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
      const out = outside(c);
      if (out === "bbox") { stats.dropped.outside_bbox++; return; }
      if (out === "mask") { stats.dropped.outside_mask++; return; }
      if (Math.abs(signedArea(outer)) < cfg.min_footprint_area_m2) { stats.dropped.too_small++; return; }
      outer = roundRing(withWinding(simplifyRing(outer, tol), true));
      if (outer.length < 3 || Math.abs(signedArea(outer)) < cfg.min_footprint_area_m2) { stats.dropped.degenerate++; return; }
      {
        const [ccx, ccz] = chunkOf(c, size).map((v) => (v + 0.5) * size);
        if (outer.some(([x, z]) => Math.abs(x - ccx) > MAX_BUILDING_REACH_M || Math.abs(z - ccz) > MAX_BUILDING_REACH_M)) {
          stats.dropped.oversize++; return;
        }
      }
      if (isSelfIntersecting(outer)) stats.self_intersecting++;

      const holes: Ring[] = [];
      for (const innerLL of poly.inners) {
        let h = projectRing(innerLL);
        if (h.length < 3 || !pointInRing(h[0], outer)) continue;
        h = roundRing(withWinding(simplifyRing(h, tol), false));
        if (h.length >= 3 && Math.abs(signedArea(h)) >= cfg.min_footprint_area_m2) holes.push(h);
      }

      const cat = classify(poly.tags);
      let { h, lv, src } = resolveHeight(poly.id, poly.tags, cat);
      if (src === "default" && districts.length > 0 && DISTRICT_HEIGHT_CATEGORIES.has(cat) &&
          Math.abs(signedArea(outer)) >= MIN_DISTRICT_HEIGHT_AREA_M2) {
        const d = districtAt(c, districts);
        if (d) {
          h = Math.round((floorsFor(id, floors.get(d.name)!) * LEVEL_HEIGHT_M + ROOF_ALLOWANCE_M) * 10) / 10;
          src = "district";
          districtNames.add(d.name);
        }
      }
      const doc: BuildingDoc = { id, cat, h, lv, outer, use: useOf(cat, !!landmarks[id]), fr: 0, ld: null, el: false };
      if (holes.length) doc.holes = holes;
      const name = poly.tags["name"]; if (name) doc.name = name;
      const addr = formatAddress(poly.tags); if (addr) doc.addr = addr;
      const lm = landmarks[id];
      let form = formOf(poly.tags);
      if (lm) {
        doc.lm = landmarkSpec(lm);
        // Height = top of hall and dome, so picking and the info panel see the whole building.
        doc.h = Math.max(lm.hall, lm.dome ? lm.dome[1] : 0);
        if (lm.name) doc.name = lm.name;
        if (lm.form !== undefined) form = lm.form;
        stats.landmarks.push(id);
      }
      if (form) { doc.form = form; stats.forms[form] = (stats.forms[form] ?? 0) + 1; }

      stats.vertices_out += outer.length + holes.reduce((s, r) => s + r.length, 0);
      stats.categories[cat]++;
      stats.height_source[src]++;
      stats.buildings++;
      getChunk(chunkOf(c, size)).buildings.push(doc);
    });
  }

  const mainRoads = new SegmentGrid(size);
  for (const road of extractRoads(idx)) {
    const pts = simplifyLine(road.points.map(([lat, lon]) => project(lat, lon)), tol);
    const cls = road.tags.highway;
    if (MAIN_ROADS.has(cls)) for (let k = 0; k + 1 < pts.length; k++) mainRoads.add({ a: pts[k], b: pts[k + 1], w: ROAD_WIDTHS_M[cls] });
    let kept = false;
    for (const piece of splitPolylineByChunk(pts, size)) {
      const mid = piece.pts[Math.floor(piece.pts.length / 2)];
      if (outside(mid)) continue;
      const r2p = piece.pts.map(([x, z]) => [Math.round(x * 100) / 100, Math.round(z * 100) / 100] as Pt);
      const doc: RoadDoc = { id: road.id, cls, w: ROAD_WIDTHS_M[cls], pts: r2p };
      if (road.tags.name) doc.name = road.tags.name;
      getChunk(piece.chunk).roads.push(doc);
      kept = true;
    }
    if (kept) stats.roads++;
  }

  stats.districts_used = [...districtNames].sort();

  // Categories from business POIs (§13.9): a plain building=yes ("other") that holds a
  // shop, office, café or hotel node takes that category. Tagged buildings keep theirs.
  {
    for (const poi of extractPois(idx)) {
      const cat = classify({ ...poi.tags, building: "yes" });
      if (cat === "other" || cat === "religious" || cat === "public" || cat === "historic") continue;
      const p = project(poi.lat, poi.lon);
      const [ci, cj] = chunkOf(p, size);
      let found: BuildingDoc | null = null;
      for (let di = -1; di <= 1 && !found; di++) for (let dj = -1; dj <= 1 && !found; dj++) {
        for (const b of chunks.get(chunkKey([ci + di, cj + dj]))?.buildings ?? []) {
          if (pointInRing(p, b.outer) && !(b.holes ?? []).some((h) => pointInRing(p, h))) { found = b; break; }
        }
      }
      if (!found || found.cat !== "other") continue;
      stats.categories.other--;
      stats.categories[cat]++;
      found.cat = cat;
      if (found.use !== "landmark") found.use = useOf(cat, false);
      stats.poi_categorised++;
    }
  }

  // Buildings inside landmark grounds (palace, museum, külliye, school, hospital areas)
  // belong to the landmark: never for sale (§14.6).
  {
    const sites = extractSites(idx);
    if (sites.length > 0) {
      for (const c of chunks.values()) for (const b of c.buildings) {
        if (b.use === "landmark") continue;
        if (siteAt(centroid(b.outer), sites)) { b.use = "landmark"; stats.in_site++; }
      }
    }
  }

  // Descriptive property facts (§13.8), once every building and main road is known.
  {
    const all = [...chunks.values()].flatMap((c) => c.buildings);
    const marks = all.filter((b) => b.use === "landmark").map((b) => centroid(b.outer));
    for (const b of all) {
      b.el = isEligible(b.use, b.cat);
      b.fr = frontage(b.outer, mainRoads.near(b.outer));
      b.ld = b.use === "landmark" ? 0 : nearestDistance(centroid(b.outer), marks);
      stats.uses[b.use]++;
      if (b.el) stats.eligible++;
      if (b.name !== undefined && !keepsName(b.el)) { delete b.name; stats.names_dropped++; }
      if (b.fr > 0) stats.with_frontage++;
    }
  }

  // Ground areas: outer rings only, clipped to every chunk they touch.
  for (const area of extractAreas(idx).polygons) {
    let kept = false;
    area.outers.forEach((outerLL, oi) => {
      const id = area.outers.length > 1 ? `${area.id}_${oi}` : area.id;
      let ring = projectRing(outerLL);
      if (ring.length < 3) return;
      ring = withWinding(simplifyRing(ring, AREA_TOLERANCE_M), true);
      let x0 = Infinity, z0 = Infinity, x1 = -Infinity, z1 = -Infinity;
      for (const [x, z] of ring) { x0 = Math.min(x0, x); z0 = Math.min(z0, z); x1 = Math.max(x1, x); z1 = Math.max(z1, z); }
      x0 = Math.max(x0, minX); z0 = Math.max(z0, minZ); x1 = Math.min(x1, maxX); z1 = Math.min(z1, maxZ);
      for (let i = Math.floor(x0 / size); i * size < x1; i++) {
        for (let j = Math.floor(z0 / size); j * size < z1; j++) {
          const cx0 = Math.max(i * size, minX), cz0 = Math.max(j * size, minZ);
          const cx1 = Math.min((i + 1) * size, maxX), cz1 = Math.min((j + 1) * size, maxZ);
          const piece = roundRing(clipRingToRect(ring, cx0, cz0, cx1, cz1));
          if (piece.length < 3 || Math.abs(signedArea(piece)) < MIN_AREA_M2) continue;
          if (maskRing && outside(centroid(piece))) continue;
          getChunk([i, j]).areas.push({ id, kind: area.kind, ring: withWinding(piece, true) });
          kept = true;
        }
      }
    });
    if (kept) stats.areas[area.kind]++;
  }

  // Sea (§13.1): coastlines closed along the region rectangle become water areas. The
  // mask does not apply: the sea is what lies outside it.
  {
    const rect: Rect = { minX, minZ, maxX, maxZ };
    const chains = extractCoastlines(idx, joinChains).map((c) => c.map(([lat, lon]) => project(lat, lon)));
    seaRings(chains, rect).forEach((sea, si) => {
      const ring = withWinding(simplifyRing(sea, AREA_TOLERANCE_M), true);
      const id = `sea${si}`;
      let pieces = 0;
      for (let i = Math.floor(minX / size); i * size < maxX; i++) {
        for (let j = Math.floor(minZ / size); j * size < maxZ; j++) {
          const cx0 = Math.max(i * size, minX), cz0 = Math.max(j * size, minZ);
          const cx1 = Math.min((i + 1) * size, maxX), cz1 = Math.min((j + 1) * size, maxZ);
          const piece = roundRing(clipRingToRect(ring, cx0, cz0, cx1, cz1));
          if (piece.length < 3 || Math.abs(signedArea(piece)) < MIN_AREA_M2) continue;
          getChunk([i, j]).areas.push({ id, kind: "water", ring: withWinding(piece, true) });
          pieces++;
        }
      }
      if (pieces) { stats.sea.rings++; stats.sea.pieces += pieces; }
    });
  }

  // Point features; crossings take the direction and width of the road through them.
  const roadAt = roadsByNode(idx);
  for (const pt of extractPoints(idx)) {
    const p = project(pt.lat, pt.lon);
    if (outside(p)) continue;
    const doc: PointDoc = { kind: pt.kind, p: [Math.round(p[0] * 100) / 100, Math.round(p[1] * 100) / 100] };
    if (pt.kind === "crossing") {
      const road = roadAt.get(Number(pt.id.slice(1)));
      if (!road) continue; // a crossing on no drawn vehicle road has nothing to mark
      const a = project(road.prev[0], road.prev[1]), b = project(road.next[0], road.next[1]);
      let ang = Math.atan2(b[1] - a[1], b[0] - a[0]);
      if (ang < 0) ang += Math.PI;
      if (ang >= Math.PI) ang -= Math.PI;
      doc.a = Math.round(ang * 1000) / 1000;
      doc.w = road.width;
    }
    getChunk(chunkOf(p, size)).points.push(doc);
    stats.points[pt.kind]++;
  }

  const byId = (a: { id: string }, b: { id: string }) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  const sorted = new Map([...chunks.entries()].sort(([, a], [, b]) => a.chunk[0] - b.chunk[0] || a.chunk[1] - b.chunk[1]));
  for (const doc of sorted.values()) {
    doc.buildings.sort(byId);
    doc.roads.sort((a, b) => byId(a, b) || a.pts[0][0] - b.pts[0][0] || a.pts[0][1] - b.pts[0][1]);
    doc.areas.sort((a, b) => byId(a, b) || a.ring[0][0] - b.ring[0][0] || a.ring[0][1] - b.ring[0][1]);
    doc.points.sort((a, b) => (a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : 0) || a.p[0] - b.p[0] || a.p[1] - b.p[1]);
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
    ...(maskRing ? { mask_m: maskRing.map(([x, z]) => [r2(x), r2(z)] as [number, number]) } : {}),
    chunk_size_m: size,
    format: "bin",
    chunks: [...sorted.values()].map((d) => ({ i: d.chunk[0], j: d.chunk[1], buildings: d.buildings.length, roads: d.roads.length, areas: d.areas.length, points: d.points.length })),
    source: { osm_base: raw.osm3s?.timestamp_osm_base ?? null, snapshot: snapshotName },
    attribution: districtNames.size > 0 ? `${ATTRIBUTION} · ${IBB_ATTRIBUTION}` : ATTRIBUTION,
    stats,
  };
  return { manifest, chunks: sorted };
}

/** Overpass QL for a region's buildings, roads, ground areas and point features. */
export function overpassQuery(cfg: RegionConfig): string {
  const { south, west, north, east } = cfg.bbox;
  const bb = `(${south},${west},${north},${east})`;
  return `[out:json][timeout:300];(` +
    `way["building"]${bb};relation["building"]["type"="multipolygon"]${bb};way["highway"]${bb};` +
    `way["leisure"~"^(park|garden|playground|pitch)$"]${bb};relation["leisure"~"^(park|garden)$"]${bb};` +
    `way["landuse"~"^(grass|recreation_ground|village_green|forest|meadow|cemetery)$"]${bb};` +
    `relation["landuse"~"^(grass|cemetery|forest)$"]${bb};` +
    `way["natural"~"^(water|wood|scrub|grassland|coastline)$"]${bb};relation["natural"="water"]${bb};` +
    `way["amenity"="grave_yard"]${bb};way["place"="square"]${bb};way["area:highway"="pedestrian"]${bb};` +
    `relation["boundary"="administrative"]["admin_level"~"^(8|9|10)$"]${bb};` +
    siteQuery(bb) +
    `node["shop"]${bb};node["office"]${bb};node["tourism"~"^(hotel|hostel|guest_house|motel|apartment)$"]${bb};` +
    `node["amenity"~"^(restaurant|cafe|bank|pharmacy|fast_food|bar|pub|marketplace)$"]${bb};` +
    `node["natural"="tree"]${bb};node["highway"~"^(street_lamp|crossing)$"]${bb};node["amenity"="bench"]${bb};` +
    `);out body;>;out skel qt;`;
}

/** Vehicle road through each node: the neighbouring points (lat, lon) and width. Widest road wins. */
export function roadsByNode(idx: OsmIndex): Map<number, { prev: [number, number]; next: [number, number]; width: number }> {
  const out = new Map<number, { prev: [number, number]; next: [number, number]; width: number }>();
  for (const w of idx.ways.values()) {
    const cls = w.tags?.highway;
    if (!cls || !VEHICLE_ROADS.has(cls) || w.tags!.area === "yes") continue;
    const width = ROAD_WIDTHS_M[cls];
    for (let k = 0; k < w.nodes.length; k++) {
      const prevN = idx.nodes.get(w.nodes[Math.max(k - 1, 0)]), nextN = idx.nodes.get(w.nodes[Math.min(k + 1, w.nodes.length - 1)]);
      if (!prevN || !nextN || prevN === nextN) continue;
      const cur = out.get(w.nodes[k]);
      if (cur && cur.width >= width) continue;
      out.set(w.nodes[k], { prev: [prevN.lat, prevN.lon], next: [nextN.lat, nextN.lon], width });
    }
  }
  return out;
}

export { unproject };
