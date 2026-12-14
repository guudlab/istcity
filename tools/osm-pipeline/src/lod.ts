/**
 * Far LOD tiles (TECHNICAL_ARCHITECTURE.md §13.4): one simple mesh source per 1 km tile
 * (4×4 chunks). Each building becomes a prism on a simplified convex hull (≤ 8 vertices,
 * 4 for small ones); roads and props are left out; green and water areas stay. Every
 * record carries its sub-chunk index (0..15) so the client can hide the part of a tile
 * that a loaded near chunk already draws.
 *
 * Binary layout, little-endian:
 *   magic "ICL1" | u16 schema=1 | i16 I | i16 J | u16 chunk_size_m | u8 tile_chunks
 *   u16 string_count | per string: u8 byte_len, UTF-8 bytes   (categories, area kinds)
 *   u32 building_count | per building:
 *     u32 id_hash (FNV-1a of the id) | u8 cat | u8 sub | u16 height_dm | u8 flags (1 = holes)
 *     u8 n | n × (i16 x_dm, i16 z_dm)
 *   u32 area_count | per area: u8 kind | u8 sub | u16 n | n × (i16 x_dm, i16 z_dm)
 * Coordinates are decimetres relative to the tile centre (±3.2 km).
 */
import { Writer } from "./binary.ts";
import { fnv1a } from "./classify.ts";
import { signedArea, simplifyRing, type Pt, type Ring } from "./geometry.ts";
import type { ChunkDoc } from "./pipeline.ts";

export const LOD_MAGIC = "ICL1";
export const LOD_SCHEMA = 1;
/** Chunks per tile edge: 4 × 250 m = 1 km tiles. */
export const TILE_CHUNKS = 4;
/** Hull vertex limits: big buildings keep 8 corners, small ones become quads. */
export const MAX_HULL_VERTICES = 8;
export const SMALL_HULL_VERTICES = 4;
export const SMALL_AREA_M2 = 300;
/** Buildings under this footprint are dropped from far tiles first. */
export const MIN_LOD_AREA_M2 = 25;
/** Building triangle budget per tile: the whole peninsula (28 tiles) stays ≈ 300 k (§13.4). */
export const MAX_TILE_TRIANGLES = 20_000;
/** Area outlines are simplified with this tolerance (metres). */
export const LOD_AREA_TOLERANCE_M = 3;
const LOD_AREA_KINDS = new Set(["park", "cemetery", "water"]);

export interface LodBuilding { hash: number; cat: string; sub: number; h: number; holes: boolean; ring: Ring }
export interface LodArea { kind: string; sub: number; ring: Ring }
export interface LodTile { tile: [number, number]; buildings: LodBuilding[]; areas: LodArea[]; dropped: number; triangles: number; tileChunks?: number }

/** Tile that holds chunk (i, j); tiles are `n` × `n` chunks. */
export function tileOf(chunk: [number, number], n: number = TILE_CHUNKS): [number, number] {
  return [Math.floor(chunk[0] / n), Math.floor(chunk[1] / n)];
}

/** Index 0..n²−1 of a chunk inside its tile (row-major over j). */
export function subIndex(chunk: [number, number], n: number = TILE_CHUNKS): number {
  const [ti, tj] = tileOf(chunk, n);
  return (chunk[1] - tj * n) * n + (chunk[0] - ti * n);
}

/** Convex hull (Andrew's monotone chain), counter-clockwise in x/z, no repeated point. */
export function convexHull(pts: Pt[]): Ring {
  const p = [...pts].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  if (p.length < 3) return p;
  const cross = (o: Pt, a: Pt, b: Pt) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const lower: Pt[] = [];
  for (const q of p) {
    while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], q) <= 0) lower.pop();
    lower.push(q);
  }
  const upper: Pt[] = [];
  for (let k = p.length - 1; k >= 0; k--) {
    const q = p[k];
    while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], q) <= 0) upper.pop();
    upper.push(q);
  }
  return lower.slice(0, -1).concat(upper.slice(0, -1));
}

/** Reduces a convex ring to at most `max` vertices by dropping the vertex whose removal
 * loses the least area (Visvalingam–Whyatt). Keeps the ring convex. */
export function reduceRing(ring: Ring, max: number): Ring {
  const r = [...ring];
  const tri = (a: Pt, b: Pt, c: Pt) => Math.abs((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])) / 2;
  while (r.length > Math.max(3, max)) {
    let best = 0;
    let bestArea = Infinity;
    for (let k = 0; k < r.length; k++) {
      const a = tri(r[(k + r.length - 1) % r.length], r[k], r[(k + 1) % r.length]);
      if (a < bestArea) { bestArea = a; best = k; }
    }
    r.splice(best, 1);
  }
  return r;
}

/** Triangles a prism with an n-gon roof costs: 2 per wall + (n − 2) on top. */
export const prismTriangles = (n: number) => 2 * n + (n - 2);

/** Builds every LOD tile from the near chunks. Deterministic; drops the smallest buildings
 * of a tile until it fits `maxTriangles` (default [MAX_TILE_TRIANGLES]). */
export function buildLodTiles(chunks: Map<string, ChunkDoc>, maxTriangles: number = MAX_TILE_TRIANGLES,
    tileChunks: number = TILE_CHUNKS): Map<string, LodTile> {
  const tiles = new Map<string, LodTile>();
  const get = (t: [number, number]) => {
    const key = `${t[0]}_${t[1]}`;
    let tile = tiles.get(key);
    if (!tile) {
      tile = { tile: t, buildings: [], areas: [], dropped: 0, triangles: 0, ...(tileChunks !== TILE_CHUNKS ? { tileChunks } : {}) };
      tiles.set(key, tile);
    }
    return tile;
  };
  const candidates = new Map<string, Array<{ b: LodBuilding; area: number }>>();
  const keys = [...chunks.keys()].sort();
  for (const key of keys) {
    const doc = chunks.get(key)!;
    const tile = get(tileOf(doc.chunk, tileChunks));
    const sub = subIndex(doc.chunk, tileChunks);
    const list = candidates.get(`${tile.tile[0]}_${tile.tile[1]}`) ?? [];
    for (const b of doc.buildings) {
      const area = Math.abs(signedArea(b.outer));
      if (area < MIN_LOD_AREA_M2) { tile.dropped++; continue; }
      const hull = reduceRing(convexHull(b.outer), area < SMALL_AREA_M2 ? SMALL_HULL_VERTICES : MAX_HULL_VERTICES);
      if (hull.length < 3) { tile.dropped++; continue; }
      // Far view: a landmark is drawn as its hall (the dome and minarets are near detail).
      const hall = b.lm ? Number(/hall=([\d.]+)/.exec(b.lm)?.[1] ?? b.h) : b.h;
      list.push({ b: { hash: fnv1a(b.id), cat: b.cat, sub, h: hall, holes: (b.holes?.length ?? 0) > 0, ring: hull }, area });
    }
    candidates.set(`${tile.tile[0]}_${tile.tile[1]}`, list);
    for (const a of doc.areas) {
      if (!LOD_AREA_KINDS.has(a.kind)) continue;
      const ring = simplifyRing(a.ring, LOD_AREA_TOLERANCE_M);
      if (ring.length >= 3) tile.areas.push({ kind: a.kind, sub, ring });
    }
  }
  for (const [key, list] of candidates) {
    const tile = tiles.get(key)!;
    // Largest first, ties by hash: stable and independent of chunk order.
    list.sort((x, y) => y.area - x.area || x.b.hash - y.b.hash);
    for (const { b } of list) {
      const t = prismTriangles(b.ring.length);
      if (tile.triangles + t > maxTriangles) { tile.dropped++; continue; }
      tile.triangles += t;
      tile.buildings.push(b);
    }
    for (const a of tile.areas) tile.triangles += a.ring.length - 2;
  }
  return tiles;
}

/** Tile centre in local metres (origin of the quantised coordinates). */
export function tileCentre(tile: [number, number], chunkSize: number, n: number = TILE_CHUNKS): Pt {
  const s = chunkSize * n;
  return [(tile[0] + 0.5) * s, (tile[1] + 0.5) * s];
}

function q(v: number, centre: number): number {
  const d = Math.round((v - centre) * 10);
  if (d > 32767 || d < -32767) throw new RangeError(`LOD coordinate ${v} out of range`);
  return d;
}

/** Encodes one tile (format in the file header). */
export function encodeLodTile(tile: LodTile, chunkSize: number): Buffer {
  const strings: string[] = [];
  const idx = (s: string) => { let k = strings.indexOf(s); if (k < 0) { k = strings.length; strings.push(s); } return k; };
  for (const b of tile.buildings) idx(b.cat);
  for (const a of tile.areas) idx(a.kind);
  const n = tile.tileChunks ?? TILE_CHUNKS;
  const [cx, cz] = tileCentre(tile.tile, chunkSize, n);
  const w = new Writer();
  w.bytes(Buffer.from(LOD_MAGIC, "ascii"));
  w.u16(LOD_SCHEMA); w.i16(tile.tile[0]); w.i16(tile.tile[1]); w.u16(chunkSize); w.u8(n);
  w.u16(strings.length);
  for (const s of strings) { const b = Buffer.from(s, "utf8"); w.u8(b.length); w.bytes(b); }
  const ring = (r: Ring) => { for (const p of r) { w.i16(q(p[0], cx)); w.i16(q(p[1], cz)); } };
  w.u32(tile.buildings.length);
  for (const b of tile.buildings) {
    w.u32(b.hash >>> 0); w.u8(idx(b.cat)); w.u8(b.sub);
    w.u16(Math.max(0, Math.min(65535, Math.round(b.h * 10)))); w.u8(b.holes ? 1 : 0);
    w.u8(b.ring.length); ring(b.ring);
  }
  w.u32(tile.areas.length);
  for (const a of tile.areas) {
    w.u8(idx(a.kind)); w.u8(a.sub); w.u16(a.ring.length); ring(a.ring);
  }
  return w.done();
}

/** Decodes a tile (tests and tools). Coordinates come back in metres, rounded to dm. */
export function decodeLodTile(buf: Buffer): { tile: [number, number]; chunkSize: number; tileChunks: number; buildings: LodBuilding[]; areas: LodArea[] } {
  let o = 0;
  const u8 = () => buf.readUInt8(o++);
  const u16 = () => { const v = buf.readUInt16LE(o); o += 2; return v; };
  const i16 = () => { const v = buf.readInt16LE(o); o += 2; return v; };
  const u32 = () => { const v = buf.readUInt32LE(o); o += 4; return v; };
  if (buf.toString("ascii", 0, 4) !== LOD_MAGIC) throw new Error("not an ICL1 tile");
  o = 4;
  if (u16() !== LOD_SCHEMA) throw new Error("unsupported LOD schema");
  const tile: [number, number] = [i16(), i16()];
  const chunkSize = u16();
  const n = u8();
  const strings: string[] = [];
  for (let n = u16(); n > 0; n--) { const len = u8(); strings.push(buf.toString("utf8", o, o + len)); o += len; }
  const [cx, cz] = tileCentre(tile, chunkSize, n);
  const ring = (len: number) => { const r: Pt[] = []; for (let k = 0; k < len; k++) r.push([i16() / 10 + cx, i16() / 10 + cz]); return r; };
  const buildings: LodBuilding[] = [];
  for (let n = u32(); n > 0; n--) {
    const hash = u32(); const cat = strings[u8()]; const sub = u8(); const h = u16() / 10; const holes = u8() === 1;
    buildings.push({ hash, cat, sub, h, holes, ring: ring(u8()) });
  }
  const areas: LodArea[] = [];
  for (let n = u32(); n > 0; n--) { const kind = strings[u8()]; const sub = u8(); areas.push({ kind, sub, ring: ring(u16()) }); }
  return { tile, chunkSize, tileChunks: n, buildings, areas };
}
