/**
 * Planar polygon helpers in projected (x, z) metres.
 *
 * Winding convention: the shoelace sum over (x, z) is POSITIVE for outer rings
 * and NEGATIVE for holes. Rings are stored open (first point not repeated).
 */

export type Pt = [number, number];
export type Ring = Pt[];

/** Signed shoelace area over (x, z). */
export function signedArea(ring: Ring): number {
  let s = 0;
  for (let i = 0, n = ring.length; i < n; i++) {
    const [x1, z1] = ring[i];
    const [x2, z2] = ring[(i + 1) % n];
    s += x1 * z2 - x2 * z1;
  }
  return s / 2;
}

/** Area-weighted centroid; falls back to the vertex mean for degenerate rings. */
export function centroid(ring: Ring): Pt {
  let a = 0, cx = 0, cz = 0;
  for (let i = 0, n = ring.length; i < n; i++) {
    const [x1, z1] = ring[i];
    const [x2, z2] = ring[(i + 1) % n];
    const c = x1 * z2 - x2 * z1;
    a += c; cx += (x1 + x2) * c; cz += (z1 + z2) * c;
  }
  if (Math.abs(a) < 1e-9) {
    const m = ring.reduce((acc, p) => [acc[0] + p[0], acc[1] + p[1]] as Pt, [0, 0] as Pt);
    return [m[0] / ring.length, m[1] / ring.length];
  }
  return [cx / (3 * a), cz / (3 * a)];
}

/** Removes a repeated closing point and consecutive duplicates (within eps). */
export function openAndDedupe(ring: Ring, eps = 1e-6): Ring {
  const out: Ring = [];
  for (const p of ring) {
    const last = out[out.length - 1];
    if (!last || Math.abs(last[0] - p[0]) > eps || Math.abs(last[1] - p[1]) > eps) out.push(p);
  }
  while (out.length > 1) {
    const a = out[0], b = out[out.length - 1];
    if (Math.abs(a[0] - b[0]) <= eps && Math.abs(a[1] - b[1]) <= eps) out.pop(); else break;
  }
  return out;
}

/** Returns the ring wound so that its signed area has the requested sign. */
export function withWinding(ring: Ring, positive: boolean): Ring {
  const a = signedArea(ring);
  return (a >= 0) === positive ? ring : [...ring].reverse();
}

function perpDist(p: Pt, a: Pt, b: Pt): number {
  const dx = b[0] - a[0], dz = b[1] - a[1];
  const len2 = dx * dx + dz * dz;
  if (len2 === 0) return Math.hypot(p[0] - a[0], p[1] - a[1]);
  const t = Math.max(0, Math.min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dz) / len2));
  return Math.hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dz));
}

/** Douglas-Peucker on an open polyline; keeps both endpoints. */
export function simplifyLine(pts: Pt[], tol: number): Pt[] {
  if (pts.length <= 2) return pts.slice();
  const keep = new Uint8Array(pts.length);
  keep[0] = 1; keep[pts.length - 1] = 1;
  const stack: Array<[number, number]> = [[0, pts.length - 1]];
  while (stack.length) {
    const [s, e] = stack.pop()!;
    let maxD = -1, idx = -1;
    for (let i = s + 1; i < e; i++) {
      const d = perpDist(pts[i], pts[s], pts[e]);
      if (d > maxD) { maxD = d; idx = i; }
    }
    if (idx !== -1 && maxD > tol) {
      keep[idx] = 1;
      stack.push([s, idx], [idx, e]);
    }
  }
  return pts.filter((_, i) => keep[i] === 1);
}

/**
 * Douglas-Peucker for a closed ring: anchors at vertex 0 and the vertex
 * farthest from it, simplifies both halves, then drops near-collinear points.
 */
export function simplifyRing(ring: Ring, tol: number): Ring {
  if (ring.length <= 3) return ring.slice();
  let far = 0, farD = -1;
  for (let i = 1; i < ring.length; i++) {
    const d = Math.hypot(ring[i][0] - ring[0][0], ring[i][1] - ring[0][1]);
    if (d > farD) { farD = d; far = i; }
  }
  const a = simplifyLine(ring.slice(0, far + 1), tol);
  const b = simplifyLine([...ring.slice(far), ring[0]], tol);
  const merged = [...a, ...b.slice(1, -1)];
  return removeCollinear(merged, tol);
}

/** Drops vertices whose distance to the line through their neighbours is below tol. */
export function removeCollinear(ring: Ring, tol: number): Ring {
  let cur = ring.slice();
  let changed = true;
  while (changed && cur.length > 3) {
    changed = false;
    for (let i = 0; i < cur.length && cur.length > 3; i++) {
      const prev = cur[(i - 1 + cur.length) % cur.length];
      const next = cur[(i + 1) % cur.length];
      if (perpDist(cur[i], prev, next) < tol * 0.5) { cur.splice(i, 1); changed = true; i--; }
    }
  }
  return cur;
}

function segmentsIntersect(p1: Pt, p2: Pt, p3: Pt, p4: Pt): boolean {
  const d = (a: Pt, b: Pt, c: Pt) => (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
  const d1 = d(p3, p4, p1), d2 = d(p3, p4, p2), d3 = d(p1, p2, p3), d4 = d(p1, p2, p4);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

/** True if any two non-adjacent edges properly cross. O(n^2), fine for footprints. */
export function isSelfIntersecting(ring: Ring): boolean {
  const n = ring.length;
  for (let i = 0; i < n; i++) {
    for (let j = i + 2; j < n; j++) {
      if (i === 0 && j === n - 1) continue;
      if (segmentsIntersect(ring[i], ring[(i + 1) % n], ring[j], ring[(j + 1) % n])) return true;
    }
  }
  return false;
}

/** Point-in-polygon (even-odd), used for bbox/centroid tests. */
export function pointInRing(p: Pt, ring: Ring): boolean {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, zi] = ring[i], [xj, zj] = ring[j];
    if ((zi > p[1]) !== (zj > p[1]) && p[0] < ((xj - xi) * (p[1] - zi)) / (zj - zi) + xi) inside = !inside;
  }
  return inside;
}

/** Rounds every coordinate to `decimals` places (default centimetres). */
export function roundRing(ring: Ring, decimals = 2): Ring {
  const f = 10 ** decimals;
  return ring.map(([x, z]) => [Math.round(x * f) / f, Math.round(z * f) / f] as Pt);
}

/**
 * Clips a ring to an axis-aligned rectangle (Sutherland–Hodgman). Concave rings may
 * produce zero-width bridges along the rectangle edges, which is harmless for flat
 * ground fills. Returns an empty ring when nothing is inside.
 */
export function clipRingToRect(ring: Ring, minX: number, minZ: number, maxX: number, maxZ: number): Ring {
  type Edge = { inside: (p: Pt) => boolean; cut: (a: Pt, b: Pt) => Pt };
  const lerpAt = (a: Pt, b: Pt, axis: 0 | 1, v: number): Pt => {
    const t = (v - a[axis]) / (b[axis] - a[axis]);
    return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
  };
  const edges: Edge[] = [
    { inside: (p) => p[0] >= minX, cut: (a, b) => lerpAt(a, b, 0, minX) },
    { inside: (p) => p[0] <= maxX, cut: (a, b) => lerpAt(a, b, 0, maxX) },
    { inside: (p) => p[1] >= minZ, cut: (a, b) => lerpAt(a, b, 1, minZ) },
    { inside: (p) => p[1] <= maxZ, cut: (a, b) => lerpAt(a, b, 1, maxZ) },
  ];
  let out: Ring = ring;
  for (const e of edges) {
    const input = out;
    out = [];
    for (let i = 0; i < input.length; i++) {
      const cur = input[i], prev = input[(i + input.length - 1) % input.length];
      const ci = e.inside(cur), pi = e.inside(prev);
      if (ci) {
        if (!pi) out.push(e.cut(prev, cur));
        out.push(cur);
      } else if (pi) out.push(e.cut(prev, cur));
    }
    if (out.length === 0) break;
  }
  return openAndDedupe(out);
}
