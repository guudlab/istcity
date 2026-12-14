/**
 * Minimal Overpass JSON reader: resolves ways to coordinates and assembles
 * multipolygon relations into rings. No projection or game logic here.
 */

export type Tags = Record<string, string>;
export interface OsmNode { type: "node"; id: number; lat: number; lon: number; tags?: Tags }
export interface OsmWay { type: "way"; id: number; nodes: number[]; tags?: Tags }
export interface OsmMember { type: "node" | "way" | "relation"; ref: number; role: string }
export interface OsmRelation { type: "relation"; id: number; members: OsmMember[]; tags?: Tags }
export type OsmElement = OsmNode | OsmWay | OsmRelation;
export interface OverpassResponse { osm3s?: { timestamp_osm_base?: string }; elements: OsmElement[] }

/** A ring as WGS84 [lat, lon] pairs, open (first point not repeated). */
export type LatLonRing = Array<[number, number]>;

/** A polygon feature with OSM identity, tags and lat/lon rings. */
export interface OsmPolygon { id: string; tags: Tags; outers: LatLonRing[]; inners: LatLonRing[] }

/** A polyline feature (roads). */
export interface OsmLine { id: string; tags: Tags; points: LatLonRing }

/** Indexed view over an Overpass response. */
export class OsmIndex {
  readonly nodes = new Map<number, OsmNode>();
  readonly ways = new Map<number, OsmWay>();
  readonly relations = new Map<number, OsmRelation>();

  constructor(data: OverpassResponse) {
    for (const el of data.elements) {
      if (el.type === "node") {
        // A tagged node (crossing, lamp) is listed again untagged by "out skel" as part of
        // its way; keep the tagged copy.
        const prev = this.nodes.get(el.id);
        if (!prev || (!prev.tags && el.tags)) this.nodes.set(el.id, el);
      } else if (el.type === "way") {
        // "out body" and "out skel" can both list a way; keep the tagged one.
        const prev = this.ways.get(el.id);
        if (!prev || (!prev.tags && el.tags)) this.ways.set(el.id, el);
      } else if (el.type === "relation") this.relations.set(el.id, el);
    }
  }

  /** Coordinates of a node-id list; null if any node is missing. */
  coords(nodeIds: number[]): LatLonRing | null {
    const out: LatLonRing = [];
    for (const id of nodeIds) {
      const n = this.nodes.get(id);
      if (!n) return null;
      out.push([n.lat, n.lon]);
    }
    return out;
  }
}

/**
 * Joins open way segments (node-id lists) into closed rings by matching
 * endpoints. Segments that cannot be closed are returned in `unclosed`.
 */
export function assembleRings(segments: number[][]): { rings: number[][]; unclosed: number } {
  const pool = segments.filter((s) => s.length >= 2).map((s) => s.slice());
  const rings: number[][] = [];
  let unclosed = 0;
  while (pool.length) {
    let ring = pool.shift()!;
    let progress = true;
    while (ring[0] !== ring[ring.length - 1] && progress) {
      progress = false;
      const end = ring[ring.length - 1];
      for (let i = 0; i < pool.length; i++) {
        const s = pool[i];
        if (s[0] === end) ring = ring.concat(s.slice(1));
        else if (s[s.length - 1] === end) ring = ring.concat(s.slice(0, -1).reverse());
        else continue;
        pool.splice(i, 1);
        progress = true;
        break;
      }
    }
    if (ring[0] === ring[ring.length - 1] && ring.length >= 4) rings.push(ring);
    else unclosed++;
  }
  return { rings, unclosed };
}

/** Extracts polygons (closed ways + multipolygon relations) whose tags pass `accept`. */
export function extractPolygons(idx: OsmIndex, accept: (t: Tags) => boolean): { polygons: OsmPolygon[]; dropped: number } {
  const polygons: OsmPolygon[] = [];
  let dropped = 0;
  const ok = (t?: Tags) => !!t && accept(t);

  for (const w of idx.ways.values()) {
    if (!ok(w.tags)) continue;
    if (w.nodes.length < 4 || w.nodes[0] !== w.nodes[w.nodes.length - 1]) { dropped++; continue; }
    const ring = idx.coords(w.nodes);
    if (!ring) { dropped++; continue; }
    polygons.push({ id: `w${w.id}`, tags: w.tags!, outers: [ring], inners: [] });
  }

  for (const r of idx.relations.values()) {
    if (!ok(r.tags) || (r.tags!.type !== "multipolygon" && r.tags!.type !== "boundary")) continue;
    const outerSegs: number[][] = [], innerSegs: number[][] = [];
    let missing = false;
    for (const m of r.members) {
      if (m.type !== "way") continue;
      const w = idx.ways.get(m.ref);
      if (!w) { missing = true; continue; }
      (m.role === "inner" ? innerSegs : outerSegs).push(w.nodes);
    }
    const outer = assembleRings(outerSegs), inner = assembleRings(innerSegs);
    const toCoords = (rings: number[][]) => rings.map((r) => idx.coords(r)).filter((c): c is LatLonRing => c !== null);
    const outers = toCoords(outer.rings);
    if (outers.length === 0 || missing) { dropped++; continue; }
    polygons.push({ id: `r${r.id}`, tags: r.tags!, outers, inners: toCoords(inner.rings) });
  }
  return { polygons, dropped };
}

/** Extracts building polygons (closed ways + multipolygon relations). */
export function extractBuildings(idx: OsmIndex): { polygons: OsmPolygon[]; dropped: number } {
  return extractPolygons(idx, (t) => !!t.building && t.building !== "no");
}

/** Ground area kinds drawn under buildings (TECHNICAL_ARCHITECTURE.md §13.6.2). */
export type AreaKind = "park" | "square" | "cemetery" | "water";

/** Maps tags to a ground area kind, or null. Buildings are never areas. */
export function areaKind(t: Tags): AreaKind | null {
  if (t.building) return null;
  if (t.natural === "water" || t.water || t.waterway === "riverbank") return "water";
  if (t.landuse === "cemetery" || t.amenity === "grave_yard") return "cemetery";
  if (["park", "garden", "playground", "pitch"].includes(t.leisure ?? "")) return "park";
  if (["grass", "recreation_ground", "village_green", "forest", "meadow"].includes(t.landuse ?? "")) return "park";
  if (t.natural === "wood" || t.natural === "scrub" || t.natural === "grassland") return "park";
  if (t.place === "square" || (t.highway === "pedestrian" && t.area === "yes") || t["area:highway"] === "pedestrian") return "square";
  return null;
}

/** Extracts ground areas (parks, squares, cemeteries, water). */
export function extractAreas(idx: OsmIndex): { polygons: Array<OsmPolygon & { kind: AreaKind }>; dropped: number } {
  const { polygons, dropped } = extractPolygons(idx, (t) => areaKind(t) !== null);
  return { polygons: polygons.map((p) => ({ ...p, kind: areaKind(p.tags)! })), dropped };
}

/** Point feature kinds (TECHNICAL_ARCHITECTURE.md §13.6.2). */
export type PointKind = "tree" | "lamp" | "bench" | "crossing";

export interface OsmPoint { id: string; kind: PointKind; lat: number; lon: number; tags: Tags }

/** Maps node tags to a point kind, or null. */
export function pointKind(t: Tags): PointKind | null {
  if (t.natural === "tree") return "tree";
  if (t.highway === "street_lamp") return "lamp";
  if (t.amenity === "bench" || t.leisure === "picnic_table") return "bench";
  if (t.highway === "crossing" || t.railway === "crossing") return "crossing";
  return null;
}

/** Extracts tagged point features from nodes. */
export function extractPoints(idx: OsmIndex): OsmPoint[] {
  const out: OsmPoint[] = [];
  for (const n of idx.nodes.values()) {
    const k = n.tags ? pointKind(n.tags) : null;
    if (k) out.push({ id: `n${n.id}`, kind: k, lat: n.lat, lon: n.lon, tags: n.tags! });
  }
  return out;
}

/**
 * Business points of interest (§13.9): untagged-building categories come from the
 * shops, offices and hotels mapped as nodes inside them. Building nodes are skipped.
 */
export function extractPois(idx: OsmIndex): Array<{ id: string; lat: number; lon: number; tags: Tags }> {
  const out: Array<{ id: string; lat: number; lon: number; tags: Tags }> = [];
  for (const n of idx.nodes.values()) {
    const t = n.tags;
    if (!t || t.building || t.entrance) continue;
    if (t.shop || t.office || t.tourism || t.amenity) out.push({ id: `n${n.id}`, lat: n.lat, lon: n.lon, tags: t });
  }
  return out;
}

/** Road classes kept for rendering (TECHNICAL_ARCHITECTURE.md §4.3). */
export const ROAD_WIDTHS_M: Record<string, number> = {
  motorway: 14, trunk: 12, primary: 10, secondary: 8, tertiary: 7,
  residential: 5, unclassified: 5, living_street: 4, service: 3.5,
  pedestrian: 5, footway: 2, path: 1.5, steps: 2, cycleway: 2,
};

/** Extracts drawable road polylines. Areas (area=yes) and unknown classes are skipped. */
export function extractRoads(idx: OsmIndex): OsmLine[] {
  const out: OsmLine[] = [];
  for (const w of idx.ways.values()) {
    const hw = w.tags?.highway;
    if (!hw || !(hw in ROAD_WIDTHS_M) || w.tags!.area === "yes") continue;
    const pts = idx.coords(w.nodes);
    if (pts && pts.length >= 2) out.push({ id: `w${w.id}`, tags: w.tags!, points: pts });
  }
  return out;
}

/**
 * Coastline chains (TECHNICAL_ARCHITECTURE.md §13.1): `natural=coastline` ways joined
 * end to start, as lat/lon polylines in OSM direction (land left, water right).
 */
export function extractCoastlines(idx: OsmIndex, join: (ways: number[][]) => number[][]): LatLonRing[] {
  const ways: number[][] = [];
  for (const w of idx.ways.values()) if (w.tags?.natural === "coastline") ways.push(w.nodes);
  return join(ways).map((c) => idx.coords(c)).filter((c): c is LatLonRing => c !== null && c.length >= 2);
}
