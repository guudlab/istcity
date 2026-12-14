/**
 * Sea polygons from OSM coastlines (TECHNICAL_ARCHITECTURE.md §13.1, step 2.6).
 *
 * OSM draws `natural=coastline` ways with the land on the LEFT and the water on the
 * RIGHT (in a north-up view). We join the ways into chains, cut each chain to the
 * region rectangle and close the water side along the rectangle edge, so the sea
 * becomes ordinary `water` areas. Pure functions on node ids and projected metres.
 */

import type { Pt, Ring } from "./geometry.ts";

/** Axis-aligned rectangle in projected metres (z grows to the south). */
export interface Rect { minX: number; minZ: number; maxX: number; maxZ: number }

/**
 * Joins open ways (node-id lists, all running in their own direction) into the
 * longest chains: a way whose first node is another's last node is appended to it.
 * Coastline ways are never reversed: their direction says where the water is.
 */
export function joinChains(ways: number[][]): number[][] {
  const chains: number[][] = ways.filter((w) => w.length >= 2).map((w) => [...w]);
  let merged = true;
  while (merged) {
    merged = false;
    const byStart = new Map<number, number>();
    chains.forEach((c, i) => { if (c[0] !== c[c.length - 1]) byStart.set(c[0], i); });
    for (let i = 0; i < chains.length; i++) {
      const c = chains[i];
      if (c.length === 0 || c[0] === c[c.length - 1]) continue;
      const j = byStart.get(c[c.length - 1]);
      if (j === undefined || j === i || chains[j].length === 0) continue;
      c.push(...chains[j].slice(1));
      chains[j] = [];
      merged = true;
      break;
    }
  }
  return chains.filter((c) => c.length >= 2);
}

/** Position of a boundary point along the rectangle edge, clockwise in a north-up view. */
function perimeterT(p: Pt, r: Rect): number {
  // North-up clockwise from the north-west corner: north edge west→east, east edge
  // north→south, south edge east→west, west edge south→north. North is min z.
  const w = r.maxX - r.minX, h = r.maxZ - r.minZ, eps = 1e-6;
  const [x, z] = p;
  if (Math.abs(z - r.minZ) < eps) return x - r.minX;
  if (Math.abs(x - r.maxX) < eps) return w + (z - r.minZ);
  if (Math.abs(z - r.maxZ) < eps) return w + h + (r.maxX - x);
  return 2 * w + h + (r.maxZ - z);
}

/** Rectangle corners with their perimeter positions, in clockwise order. */
function corners(r: Rect): Array<{ t: number; p: Pt }> {
  const w = r.maxX - r.minX, h = r.maxZ - r.minZ;
  return [
    { t: 0, p: [r.minX, r.minZ] },
    { t: w, p: [r.maxX, r.minZ] },
    { t: w + h, p: [r.maxX, r.maxZ] },
    { t: 2 * w + h, p: [r.minX, r.maxZ] },
  ];
}

/** Liang–Barsky: the part of segment a→b inside the rectangle, or null. */
function clipSegment(a: Pt, b: Pt, r: Rect): [Pt, Pt, number, number] | null {
  let t0 = 0, t1 = 1;
  const dx = b[0] - a[0], dz = b[1] - a[1];
  const checks: Array<[number, number]> = [
    [-dx, a[0] - r.minX], [dx, r.maxX - a[0]], [-dz, a[1] - r.minZ], [dz, r.maxZ - a[1]],
  ];
  for (const [p, q] of checks) {
    if (p === 0) { if (q < 0) return null; continue; }
    const t = q / p;
    if (p < 0) { if (t > t1) return null; if (t > t0) t0 = t; }
    else { if (t < t0) return null; if (t < t1) t1 = t; }
  }
  // Keep the original vertices where the segment is not cut, so pieces join exactly.
  return [t0 > 0 ? [a[0] + dx * t0, a[1] + dz * t0] : a, t1 < 1 ? [a[0] + dx * t1, a[1] + dz * t1] : b, t0, t1];
}

/**
 * Cuts a polyline into the pieces that run inside the rectangle. Every piece starts
 * and ends on the rectangle edge, unless the polyline itself starts or ends inside.
 */
export function clipPolyline(pts: Pt[], r: Rect): Pt[][] {
  const out: Pt[][] = [];
  let cur: Pt[] | null = null;
  for (let k = 0; k + 1 < pts.length; k++) {
    const seg = clipSegment(pts[k], pts[k + 1], r);
    if (!seg) { if (cur) { out.push(cur); cur = null; } continue; }
    const [s, e, , t1] = seg;
    if (!cur) cur = [s];
    else if (s[0] !== cur[cur.length - 1][0] || s[1] !== cur[cur.length - 1][1]) cur.push(s);
    const last = cur[cur.length - 1];
    if (e[0] !== last[0] || e[1] !== last[1]) cur.push(e);
    // Leaving the rectangle inside this segment ends the piece.
    if (t1 < 1) { out.push(cur); cur = null; }
  }
  if (cur) out.push(cur);
  return out.filter((p) => p.length >= 2);
}

/**
 * Water polygons inside [param r] from coastline chains in projected metres. Pieces
 * that do not start and end on the rectangle edge (an island, a broken coastline)
 * are skipped. Returns rings with positive winding (the pipeline's outer rings).
 */
export function seaRings(chains: Pt[][], r: Rect): Ring[] {
  const perim = 2 * ((r.maxX - r.minX) + (r.maxZ - r.minZ));
  const onEdge = (p: Pt) => {
    const eps = 1e-6;
    return Math.abs(p[0] - r.minX) < eps || Math.abs(p[0] - r.maxX) < eps ||
      Math.abs(p[1] - r.minZ) < eps || Math.abs(p[1] - r.maxZ) < eps;
  };
  const pieces = chains.flatMap((c) => clipPolyline(c, r))
    .filter((p) => onEdge(p[0]) && onEdge(p[p.length - 1]))
    .map((pts) => ({ pts, tIn: perimeterT(pts[0], r), tOut: perimeterT(pts[pts.length - 1], r), used: false }));
  const cw = (from: number, to: number) => ((to - from) % perim + perim) % perim;
  const rings: Ring[] = [];
  for (const start of pieces) {
    if (start.used) continue;
    const ring: Pt[] = [];
    let piece = start;
    for (let guard = 0; guard <= pieces.length; guard++) {
      piece.used = true;
      ring.push(...piece.pts);
      // Water is on the right: follow the edge clockwise to the next coast entry.
      let next = start, best = cw(piece.tOut, start.tIn);
      for (const q of pieces) {
        if (q.used) continue;
        const d = cw(piece.tOut, q.tIn);
        if (d < best) { best = d; next = q; }
      }
      for (const c of corners(r).map((c) => ({ ...c, d: cw(piece.tOut, c.t) })).sort((a, b) => a.d - b.d)) {
        if (c.d > 0 && c.d < best) ring.push(c.p);
      }
      if (next === start) break;
      piece = next;
    }
    if (ring.length >= 3) rings.push(ring);
  }
  // Clockwise in a north-up view is positive shoelace over (x, z) with z south.
  return rings;
}
