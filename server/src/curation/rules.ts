/**
 * Curation rules: which buildings are for sale (architecture §14.6, GDD §3). Pure and deterministic.
 *
 * Order: owned (Phase 4: an owned property always stays listed, reason `owned`) →
 * overrides → landmark → zone (closed or none) → type/size exclusions →
 * per-mahalle ranking, where the top `target_share` of ALL buildings in the
 * mahalle (landmarks included in the count) go on sale; owned properties use up
 * their mahalle's quota first.
 */

/** Listing states the API shows. */
export type Listing = "for_sale" | "not_for_sale" | "landmark" | "zone_closed";

/** Facts curation reads for one live property (its building in the current snapshot). */
export interface CurationInput {
  property_id: string; building_id: string; use: string; area_m2: number;
  frontage_m: number | null; landmark_dist_m: number | null; eligible: boolean; mahalle_key: string | null;
}
/** One zone (from curation/zones.json). */
export interface Zone { zone_id: string; region: string; name: string; state: "open" | "closed"; opened_at: string | null; target_share: number; mahalle_keys: string[]; price_factor?: number }
/** A manual decision for one building. */
export type OverrideForce = "for_sale" | "not_for_sale" | "landmark";
/** Curation result for one property. */
export interface CurationOutput { property_id: string; zone_id: string | null; listing: Listing; score: number | null; reason: string }

export const MIN_AREA_M2 = 40;
export const MAX_AREA_M2 = 5000;
/** The GDD limit: always less than half for sale. */
export const MAX_SHARE = 0.5;

/** 32-bit FNV-1a; the same hash family the pipeline uses for deterministic choices. */
export function fnv1a(s: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

/**
 * Playability score in [0, 1.25]: main-street frontage, near (not on) a landmark,
 * a mid-size footprint, plus a deterministic jitter so the pick looks natural.
 */
export function score(b: Pick<CurationInput, "building_id" | "area_m2" | "frontage_m" | "landmark_dist_m">): number {
  let s = 0;
  if (b.frontage_m !== null && b.frontage_m > 0) s += 0.35 + (Math.min(b.frontage_m, 30) / 30) * 0.15;
  const ld = b.landmark_dist_m;
  if (ld !== null) {
    if (ld < 30) s += 0.1;
    else if (ld <= 300) s += 0.25 * (1 - (ld - 30) / 270);
  }
  s += b.area_m2 >= 80 && b.area_m2 <= 1500 ? 0.2 : 0.05;
  s += (fnv1a(`${b.building_id}#curation`) % 10000) / 10000 * 0.25;
  return Math.round(s * 10000) / 10000;
}

/** Throws when a zone list breaks the rules (share ≥ 0.5, duplicate ids or mahalleler in two zones). */
export function validateZones(zones: readonly Zone[]): void {
  const ids = new Set<string>(), keys = new Map<string, string>();
  for (const z of zones) {
    if (!/^[a-z0-9_]+$/.test(z.zone_id)) throw new Error(`bad zone id ${z.zone_id}`);
    if (ids.has(z.zone_id)) throw new Error(`duplicate zone ${z.zone_id}`);
    ids.add(z.zone_id);
    if (!(z.target_share >= 0 && z.target_share < MAX_SHARE)) throw new Error(`zone ${z.zone_id}: target_share must be in [0, ${MAX_SHARE})`);
    if (z.price_factor !== undefined && !(z.price_factor > 0 && z.price_factor <= 5)) throw new Error(`zone ${z.zone_id}: price_factor must be in (0, 5]`);
    if (z.state !== "open" && z.state !== "closed") throw new Error(`zone ${z.zone_id}: bad state`);
    if (z.state === "open" && !z.opened_at) throw new Error(`zone ${z.zone_id}: open zones need opened_at`);
    for (const k of z.mahalle_keys) {
      const other = keys.get(k);
      if (other) throw new Error(`mahalle ${k} is in zones ${other} and ${z.zone_id}`);
      keys.set(k, z.zone_id);
    }
  }
}

/** Decides the listing of every property. Output sorted by property id. */
export function curate(inputs: readonly CurationInput[], zones: readonly Zone[], overrides: ReadonlyMap<string, OverrideForce>, owned: ReadonlySet<string> = new Set()): CurationOutput[] {
  validateZones(zones);
  const zoneOf = new Map<string, Zone>();
  for (const z of zones) for (const k of z.mahalle_keys) zoneOf.set(k, z);
  const out = new Map<string, CurationOutput>();
  const candidates = new Map<string, Array<{ b: CurationInput; s: number }>>();
  const totals = new Map<string, number>();
  const ownedIn = new Map<string, number>();

  for (const b of inputs) {
    const zone = b.mahalle_key !== null ? zoneOf.get(b.mahalle_key) ?? null : null;
    const zid = zone?.zone_id ?? null;
    const set = (listing: Listing, reason: string, s: number | null = null) =>
      out.set(b.property_id, { property_id: b.property_id, zone_id: zid, listing, score: s, reason });
    if (zone?.state === "open" && b.mahalle_key !== null) totals.set(b.mahalle_key, (totals.get(b.mahalle_key) ?? 0) + 1);

    if (owned.has(b.property_id)) {
      set("for_sale", "owned");
      if (b.mahalle_key !== null) ownedIn.set(b.mahalle_key, (ownedIn.get(b.mahalle_key) ?? 0) + 1);
      continue;
    }
    const force = overrides.get(b.building_id);
    if (force) { set(force, "override"); continue; }
    if (b.use === "landmark") { set("landmark", "landmark"); continue; }
    if (zone === null) { set("zone_closed", "no_zone"); continue; }
    if (zone.state !== "open") { set("zone_closed", "zone_closed"); continue; }
    if (!b.eligible) { set("not_for_sale", "type"); continue; }
    if (b.area_m2 < MIN_AREA_M2) { set("not_for_sale", "too_small"); continue; }
    if (b.area_m2 > MAX_AREA_M2) { set("not_for_sale", "too_large"); continue; }
    const list = candidates.get(b.mahalle_key!) ?? [];
    list.push({ b, s: score(b) });
    candidates.set(b.mahalle_key!, list);
  }

  for (const [key, list] of candidates) {
    const zone = zoneOf.get(key)!;
    const quota = Math.max(0, Math.floor(zone.target_share * (totals.get(key) ?? 0)) - (ownedIn.get(key) ?? 0));
    list.sort((x, y) => y.s - x.s || (x.b.building_id < y.b.building_id ? -1 : 1));
    list.forEach(({ b, s }, i) => {
      const sale = i < quota;
      out.set(b.property_id, { property_id: b.property_id, zone_id: zone.zone_id, listing: sale ? "for_sale" : "not_for_sale", score: s, reason: sale ? "ranked" : "below_share" });
    });
  }
  return [...out.values()].sort((a, b) => (a.property_id < b.property_id ? -1 : 1));
}

/** Parses curation/overrides.csv (`building_id,force,note`, header first). */
export function parseOverrides(text: string): Map<string, OverrideForce> {
  const out = new Map<string, OverrideForce>();
  const lines = text.replace(/^﻿/, "").split(/\r?\n/).map((l) => l.trim()).filter((l) => l !== "" && !l.startsWith("#"));
  if (lines.length === 0) return out;
  if (!/^building_id,force/.test(lines[0])) throw new Error("overrides.csv: header must be building_id,force,note");
  for (const [i, line] of lines.slice(1).entries()) {
    const [id, force] = line.split(",").map((s) => s.trim());
    if (!/^[wr][0-9]+(_[0-9]+)?$/.test(id)) throw new Error(`overrides.csv line ${i + 2}: bad building id ${id}`);
    if (force !== "for_sale" && force !== "not_for_sale" && force !== "landmark") throw new Error(`overrides.csv line ${i + 2}: bad force ${force}`);
    if (out.has(id)) throw new Error(`overrides.csv line ${i + 2}: ${id} listed twice`);
    out.set(id, force);
  }
  return out;
}

/** Per-mahalle counts for the import report and the < 50 % check. */
export function shareReport(inputs: readonly CurationInput[], outputs: readonly CurationOutput[]): Record<string, { buildings: number; for_sale: number; share: number }> {
  const byProperty = new Map(outputs.map((o) => [o.property_id, o]));
  const rep: Record<string, { buildings: number; for_sale: number; share: number }> = {};
  for (const b of inputs) {
    const o = byProperty.get(b.property_id);
    if (!o || o.zone_id === null) continue;
    const k = b.mahalle_key ?? "?";
    const r = (rep[k] ??= { buildings: 0, for_sale: 0, share: 0 });
    r.buildings++;
    if (o.listing === "for_sale") r.for_sale++;
  }
  for (const r of Object.values(rep)) r.share = r.buildings ? Math.round((r.for_sale / r.buildings) * 1000) / 1000 : 0;
  return rep;
}
