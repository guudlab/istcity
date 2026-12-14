/**
 * Default heights from neighbourhood floor statistics (TECHNICAL_ARCHITECTURE.md §13.9).
 *
 * İBB open data gives, per mahalle, how many buildings have 1–4, 5–9 and 9–19 floors
 * (2017). A building without a height or levels tag draws its floor count from its
 * neighbourhood's distribution, deterministically from its id, so each mahalle keeps
 * its real mix of low and tall buildings. The mahalle outlines come from OSM.
 * Pure functions; no I/O.
 */

import { fnv1a } from "./classify.ts";
import { pointInRing, type Pt, type Ring } from "./geometry.ts";

/** Floor bands of the İBB table. The source says "9-19"; we read it as 10–19 so the bands do not overlap. */
export const FLOOR_BANDS: ReadonlyArray<[number, number]> = [[1, 4], [5, 9], [10, 19]];

/** Building counts per floor band for one neighbourhood. */
export type FloorCounts = [number, number, number];

/** Neighbourhood outline from OSM with its normalised name. */
export interface District { name: string; ring: Ring }

/** Matching key: "Sultanahmet Mahallesi", "SULTAN AHMET" and "sultanahmet mah." all become
 *  "SULTANAHMET" (Turkish upper case, suffix, spaces and punctuation removed). */
export function normName(s: string): string {
  return s.toLocaleUpperCase("tr-TR").trim()
    .replace(/\s+MAHALLES[İI]$/u, "").replace(/\s+MAH\.?$/u, "")
    .replace(/[^\p{L}\p{N}]/gu, "");
}

/** Splits one CSV line on [sep], honouring double quotes. */
function splitCsv(line: string, sep: string): string[] {
  const out: string[] = [];
  let cur = "", quoted = false;
  for (const ch of line) {
    if (ch === '"') quoted = !quoted;
    else if (ch === sep && !quoted) { out.push(cur); cur = ""; }
    else cur += ch;
  }
  out.push(cur);
  return out.map((v) => v.trim());
}

/**
 * Reads the İBB "mahalle bazlı bina analiz" CSV (comma or semicolon separated, header
 * row with ilce_adi, mahalle_adi and the three floor-band columns). Only rows of
 * [district] (e.g. "FATİH") are kept, keyed by normalised mahalle name.
 */
export function parseFloorCsv(text: string, district: string): Map<string, FloorCounts> {
  const lines = text.replace(/^﻿/, "").split(/\r?\n/).filter((l) => l.trim() !== "");
  if (lines.length < 2) return new Map();
  const sep = (lines[0].match(/;/g)?.length ?? 0) > (lines[0].match(/,/g)?.length ?? 0) ? ";" : ",";
  const head = splitCsv(lines[0], sep).map((h) => h.toLowerCase().replace(/\s+/g, ""));
  const col = (re: RegExp) => head.findIndex((h) => re.test(h));
  const ilce = col(/^ilce_adi$/), mah = col(/^mahalle_adi$/);
  const bands = [col(/^1-4kat/), col(/^5-9kat/), col(/^9-19kat/)];
  if (ilce < 0 || mah < 0 || bands.some((b) => b < 0)) throw new Error(`unexpected İBB CSV header: ${lines[0]}`);
  const want = normName(district);
  const out = new Map<string, FloorCounts>();
  for (const line of lines.slice(1)) {
    const v = splitCsv(line, sep);
    if (normName(v[ilce] ?? "") !== want) continue;
    const n = bands.map((b) => Math.max(0, parseInt(v[b] ?? "0", 10) || 0)) as FloorCounts;
    if (n[0] + n[1] + n[2] > 0) out.set(normName(v[mah] ?? ""), n);
  }
  return out;
}

/**
 * Floor count for building [id] drawn from [counts]: the band by its share of the
 * neighbourhood's buildings, the floor uniformly inside the band. Deterministic.
 */
export function floorsFor(id: string, counts: FloorCounts): number {
  const total = counts[0] + counts[1] + counts[2];
  if (total <= 0) return 0;
  const u = (fnv1a(`${id}#floors`) % 100000) / 100000 * total;
  const band = u < counts[0] ? 0 : u < counts[0] + counts[1] ? 1 : 2;
  const [lo, hi] = FLOOR_BANDS[band];
  return lo + (fnv1a(`${id}#band`) % (hi - lo + 1));
}

/** The district whose outline contains [p], or null. */
export function districtAt(p: Pt, districts: District[]): District | null {
  for (const d of districts) if (pointInRing(p, d.ring)) return d;
  return null;
}
