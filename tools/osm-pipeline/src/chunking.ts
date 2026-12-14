/** Chunk grid math (TECHNICAL_ARCHITECTURE.md §4.2). Mirrors client/src/geo/chunk_coord.gd. */
import type { Pt } from "./geometry.ts";

/** Chunk key for a projected point. */
export function chunkOf(p: Pt, size: number): [number, number] {
  return [Math.floor(p[0] / size), Math.floor(p[1] / size)];
}

export const chunkKey = (c: [number, number]) => `${c[0]}_${c[1]}`;

/** Inserts points where segment a-b crosses chunk grid lines (x or z = k * size). */
export function splitSegmentAtGrid(a: Pt, b: Pt, size: number): Pt[] {
  const ts: number[] = [];
  for (const axis of [0, 1] as const) {
    const lo = Math.min(a[axis], b[axis]), hi = Math.max(a[axis], b[axis]);
    const d = b[axis] - a[axis];
    if (d === 0) continue;
    for (let k = Math.floor(lo / size) + 1; k * size < hi; k++) ts.push((k * size - a[axis]) / d);
  }
  ts.sort((x, y) => x - y);
  return [a, ...ts.map((t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t] as Pt), b];
}

/**
 * Splits a polyline into per-chunk pieces. Segments are first cut at chunk
 * grid lines, then each sub-segment goes to the chunk of its midpoint;
 * consecutive sub-segments in the same chunk stay one polyline.
 */
export function splitPolylineByChunk(pts: Pt[], size: number): Array<{ chunk: [number, number]; pts: Pt[] }> {
  const out: Array<{ chunk: [number, number]; pts: Pt[] }> = [];
  for (let i = 0; i + 1 < pts.length; i++) {
    const sub = splitSegmentAtGrid(pts[i], pts[i + 1], size);
    for (let k = 0; k + 1 < sub.length; k++) {
      const a = sub[k], b = sub[k + 1];
      if (a[0] === b[0] && a[1] === b[1]) continue; // grid corner: zero-length piece
      const c = chunkOf([(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], size);
      const last = out[out.length - 1];
      if (last && last.chunk[0] === c[0] && last.chunk[1] === c[1]) last.pts.push(b);
      else out.push({ chunk: c, pts: [a, b] });
    }
  }
  return out;
}
