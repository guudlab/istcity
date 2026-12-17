/**
 * Descriptive property facts per building (TECHNICAL_ARCHITECTURE.md §13.8, GDD §3).
 *
 * Map facts only: the server decides what is for sale and at what price (Phase 3/4).
 * Pure functions on projected metres.
 */

import type { Category } from "./classify.ts";
import type { Pt } from "./geometry.ts";

/** What a building is used for, as the server import will read it. */
export type Use = "residential" | "retail" | "office" | "landmark" | "other";

/** Road classes that count as a main road for frontage. */
export const MAIN_ROADS = new Set(["trunk", "primary", "secondary", "tertiary"]);
/** A footprint edge fronts a road when its midpoint is within half the road width plus
 *  this margin (sidewalk + mapping slack) of the road centreline … */
export const FRONTAGE_MARGIN_M = 8;
/** … and it runs within this angle of the road (degrees). */
export const FRONTAGE_MAX_ANGLE_DEG = 25;
/** Landmark distances are capped here (and 65535 in the chunk means "none"). */
export const LANDMARK_DIST_CAP_M = 5000;

/**
 * Use class from the category (GDD §3): religious, historic and public buildings and
 * every landmarks.json entry are landmarks; commercial, retail and hotel are retail;
 * industrial and unknown stay "other".
 */
export function useOf(cat: Category, isLandmark: boolean): Use {
  if (isLandmark || cat === "religious" || cat === "historic" || cat === "public") return "landmark";
  if (cat === "residential") return "residential";
  if (cat === "commercial" || cat === "retail" || cat === "hotel") return "retail";
  if (cat === "office") return "office";
  return "other";
}

/**
 * Whether GDD §3 lets this kind of building be sold: residential, retail and office,
 * plus the generic "other" lot (`building=yes`). Landmarks and industry never.
 * The server keeps the final say.
 */
export function isEligible(use: Use, cat: Category): boolean {
  if (use === "residential" || use === "retail" || use === "office") return true;
  return use === "other" && cat === "other";
}

/**
 * Whether a building's OSM `name` may ship in the chunks and the server import (§22.1).
 * Names of sellable buildings are real shops, hotels, banks, offices and apartment blocks
 * ("Akbank", "DoubleTree by Hilton", "Şükür Apt."): showing them on a building players buy
 * would suggest a link with the real owner or brand, so only landmarks and other buildings
 * that can never be sold keep their name. Addresses stay (public street data).
 */
export function keepsName(eligible: boolean): boolean {
  return !eligible;
}

/** A main-road segment with its width (m). */
export interface RoadSeg { a: Pt; b: Pt; w: number }

/** Distance from p to segment a–b. */
export function distToSegment(p: Pt, a: Pt, b: Pt): number {
  const dx = b[0] - a[0], dz = b[1] - a[1];
  const len2 = dx * dx + dz * dz;
  const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dz) / len2));
  return Math.hypot(p[0] - (a[0] + dx * t), p[1] - (a[1] + dz * t));
}

/**
 * Frontage: length of the longest footprint edge that runs along a main road (its
 * midpoint near the centreline, its direction within the angle limit). 0 if none.
 */
export function frontage(outer: Pt[], roads: RoadSeg[]): number {
  const cosMax = Math.cos((FRONTAGE_MAX_ANGLE_DEG * Math.PI) / 180);
  let best = 0;
  for (let i = 0, n = outer.length; i < n; i++) {
    const p = outer[i], q = outer[(i + 1) % n];
    const ex = q[0] - p[0], ez = q[1] - p[1];
    const len = Math.hypot(ex, ez);
    if (len <= best || len < 1e-6) continue;
    const mid: Pt = [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2];
    for (const r of roads) {
      const rx = r.b[0] - r.a[0], rz = r.b[1] - r.a[1];
      const rl = Math.hypot(rx, rz);
      if (rl < 1e-6) continue;
      if (Math.abs((ex * rx + ez * rz) / (len * rl)) < cosMax) continue;
      if (distToSegment(mid, r.a, r.b) <= r.w / 2 + FRONTAGE_MARGIN_M) { best = len; break; }
    }
  }
  return Math.round(best * 10) / 10;
}

/**
 * Uniform grid over road segments so frontage only tests nearby roads.
 */
export class SegmentGrid {
  private readonly cells = new Map<string, RoadSeg[]>();
  readonly cell: number;
  constructor(cell: number) { this.cell = cell; }

  /** Adds a segment to every cell its bounding box (plus reach) touches. */
  add(s: RoadSeg): void {
    const reach = s.w / 2 + FRONTAGE_MARGIN_M;
    const x0 = Math.floor((Math.min(s.a[0], s.b[0]) - reach) / this.cell), x1 = Math.floor((Math.max(s.a[0], s.b[0]) + reach) / this.cell);
    const z0 = Math.floor((Math.min(s.a[1], s.b[1]) - reach) / this.cell), z1 = Math.floor((Math.max(s.a[1], s.b[1]) + reach) / this.cell);
    for (let i = x0; i <= x1; i++) for (let j = z0; j <= z1; j++) {
      const k = `${i},${j}`;
      let l = this.cells.get(k);
      if (!l) { l = []; this.cells.set(k, l); }
      l.push(s);
    }
  }

  /** Segments whose cells overlap the bounding box of [pts]. */
  near(pts: Pt[]): RoadSeg[] {
    let x0 = Infinity, z0 = Infinity, x1 = -Infinity, z1 = -Infinity;
    for (const [x, z] of pts) { x0 = Math.min(x0, x); z0 = Math.min(z0, z); x1 = Math.max(x1, x); z1 = Math.max(z1, z); }
    const out = new Set<RoadSeg>();
    for (let i = Math.floor(x0 / this.cell); i <= Math.floor(x1 / this.cell); i++)
      for (let j = Math.floor(z0 / this.cell); j <= Math.floor(z1 / this.cell); j++)
        for (const s of this.cells.get(`${i},${j}`) ?? []) out.add(s);
    return [...out];
  }
}

/** Distance (m, rounded) from p to the nearest of [landmarks], capped; null when there are none. */
export function nearestDistance(p: Pt, landmarks: Pt[]): number | null {
  let best = Infinity;
  for (const q of landmarks) {
    const d = (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2;
    if (d < best) best = d;
  }
  if (!Number.isFinite(best)) return null;
  return Math.min(LANDMARK_DIST_CAP_M, Math.round(Math.sqrt(best)));
}
