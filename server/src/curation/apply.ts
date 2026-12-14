/**
 * Runs curation for a region's current snapshot and stores the result
 * (architecture §14.6). Syncs game.zones and game.curation_overrides from the
 * committed files first. Skips when the same rules already ran on the same snapshot.
 */
import type { Sql } from "../db/client.ts";
import { contentHash } from "../import/parse.ts";
import { curate, shareReport, validateZones, type CurationInput, type OverrideForce, type Zone } from "./rules.ts";
import type { EconomyConfig } from "../economy/config.ts";
import { incomePerHour, listPrice } from "../economy/price.ts";

/** Bump when rules.ts changes behaviour, so the next import re-runs curation. */
export const RULES_VERSION = 2;

/** What a curation run did. */
export interface CurationReport {
  skipped: boolean; run_id: number | null; snapshot_id: number;
  listings: Record<string, number>; by_mahalle: ReturnType<typeof shareReport>;
  /** Prices written in this run (Phase 4, §15.2); 0 when skipped or without an economy config. */
  priced: number;
  /** Owned properties newly put on the manual-review list because they were retired. */
  retired_owned: number;
}

/**
 * Curates `region` (zones for other regions are ignored). With `economy`, also stores that
 * config in game.economy_versions and writes list prices for every for-sale property (§15.2).
 * Owned properties always stay `for_sale` (reason `owned`) and keep a price row.
 */
export async function curateRegion(sql: Sql, region: string, allZones: readonly Zone[], overrides: ReadonlyMap<string, OverrideForce>, economy: EconomyConfig | null = null): Promise<CurationReport> {
  validateZones(allZones);
  const zones = allZones.filter((z) => z.region === region);
  const rulesHash = await contentHash(JSON.stringify({ v: RULES_VERSION, zones, overrides: [...overrides].sort(), economy }));
  return (await sql.begin(async (tx) => {
    const cur = await tx`select snapshot_id from map.snapshots where region = ${region} and is_current`;
    if (cur.length === 0) throw new Error(`no current snapshot for region ${region}; import one first`);
    const sid = Number(cur[0].snapshot_id);
    const last = await tx`select run_id, rules_hash, report from game.curation_runs where snapshot_id = ${sid} order by run_id desc limit 1`;
    if (last.length > 0 && last[0].rules_hash === rulesHash) {
      const r = last[0].report as { listings: Record<string, number>; by_mahalle: ReturnType<typeof shareReport> };
      return { skipped: true, run_id: Number(last[0].run_id), snapshot_id: sid, listings: r.listings, by_mahalle: r.by_mahalle, priced: 0, retired_owned: 0 };
    }

    if (economy !== null) {
      // The config file is the source; a changed file must carry a new economy_version.
      const known = await tx`select config from game.economy_versions where economy_version = ${economy.economy_version}`;
      if (known.length === 0) await tx`insert into game.economy_versions (economy_version, config) values (${economy.economy_version}, ${tx.json(economy as unknown as Record<string, unknown>)})`;
      else if (!sameJson(known[0].config, economy))
        throw new Error(`economy config changed but economy_version is still ${economy.economy_version}; bump it`);
    }
    const owned = new Set((await tx`
      select o.property_id::text as property_id from game.ownership o join game.properties p using (property_id) where p.region = ${region}`).map((r) => r.property_id as string));
    // Owned properties that a re-import retired go to manual review (§14.5, §15.4); once each.
    const review = await tx`
      insert into game.ownership_events (property_id, owner_id, event, note)
      select o.property_id, o.owner_id, 'retired_review', coalesce(p.retired_reason, '')
      from game.ownership o join game.properties p using (property_id)
      where p.region = ${region} and p.retired_snapshot is not null
        and not exists (select 1 from game.ownership_events e where e.property_id = o.property_id and e.event = 'retired_review')
      returning property_id`;
    const category = new Map<string, string>();
    const inputs = (await tx`
      select p.property_id::text as property_id, pb.building_id, b.category, b.use, b.area_m2, b.frontage_m, b.landmark_dist_m, b.eligible, b.mahalle_key
      from game.property_buildings pb
      join game.properties p using (property_id)
      join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
      where pb.snapshot_id = ${sid} and p.retired_snapshot is null`).map((r) => (category.set(r.property_id as string, r.category as string), {
        property_id: r.property_id as string, building_id: r.building_id as string, use: r.use as string,
        area_m2: Number(r.area_m2), frontage_m: r.frontage_m === null ? null : Number(r.frontage_m),
        landmark_dist_m: r.landmark_dist_m === null ? null : Number(r.landmark_dist_m),
        eligible: r.eligible as boolean, mahalle_key: r.mahalle_key as string | null,
      } satisfies CurationInput));
    const outputs = curate(inputs, zones, overrides, owned);
    const listings: Record<string, number> = {};
    for (const o of outputs) listings[o.listing] = (listings[o.listing] ?? 0) + 1;
    const by_mahalle = shareReport(inputs, outputs);

    // Replace this region's curation, zones and the overrides with the committed ones.
    await tx`delete from game.property_curation c using game.properties p where p.property_id = c.property_id and p.region = ${region}`;
    await tx`delete from game.zones where region = ${region}`;
    if (zones.length > 0) {
      await tx`
        insert into game.zones (zone_id, region, name, mahalle_keys, state, opened_at, target_share)
        select r.zone_id, r.region, r.name, r.mahalle_keys, r.state, r.opened_at, r.target_share
        from jsonb_to_recordset(${tx.json(zones as unknown as Record<string, unknown>[])})
          as r(zone_id text, region text, name text, mahalle_keys text[], state text, opened_at timestamptz, target_share real)`;
    }
    await tx`delete from game.curation_overrides`;
    if (overrides.size > 0) {
      const rows = [...overrides].map(([building_id, force]) => ({ building_id, force }));
      await tx`insert into game.curation_overrides (building_id, force) select r.building_id, r.force from jsonb_to_recordset(${tx.json(rows)}) as r(building_id text, force text)`;
    }
    const [run] = await tx`insert into game.curation_runs (snapshot_id, rules_hash, report) values (${sid}, ${rulesHash}, ${tx.json({ listings, by_mahalle })}) returning run_id`;
    const runId = Number(run.run_id);
    for (let i = 0; i < outputs.length; i += 2000) {
      await tx`
        insert into game.property_curation (property_id, run_id, zone_id, listing, score, reason)
        select r.property_id, ${runId}, r.zone_id, r.listing, r.score, r.reason
        from jsonb_to_recordset(${tx.json(outputs.slice(i, i + 2000) as unknown as Record<string, unknown>[])})
          as r(property_id uuid, zone_id text, listing text, score real, reason text)`;
    }
    let priced = 0;
    if (economy !== null) {
      const factor = new Map(zones.map((z) => [z.zone_id, z.price_factor ?? 1]));
      const byId = new Map(inputs.map((b) => [b.property_id, b]));
      const prices = outputs.filter((o) => o.listing === "for_sale").map((o) => {
        const price = listPrice(byId.get(o.property_id)!, economy, o.zone_id === null ? 1 : factor.get(o.zone_id) ?? 1);
        return { property_id: o.property_id, price, income_per_hour: incomePerHour(price, category.get(o.property_id) ?? "other", economy) };
      });
      for (let i = 0; i < prices.length; i += 2000) {
        await tx`
          insert into game.property_prices (property_id, run_id, price, income_per_hour, economy_version)
          select r.property_id, ${runId}, r.price, r.income_per_hour, ${economy.economy_version}
          from jsonb_to_recordset(${tx.json(prices.slice(i, i + 2000))}) as r(property_id uuid, price bigint, income_per_hour bigint)`;
      }
      priced = prices.length;
    }
    return { skipped: false, run_id: runId, snapshot_id: sid, listings, by_mahalle, priced, retired_owned: review.length };
  })) as CurationReport;
}

/** Deep equality of two JSON values, ignoring key order (jsonb reorders keys). */
export function sameJson(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (typeof a !== "object" || typeof b !== "object" || a === null || b === null) return false;
  if (Array.isArray(a) !== Array.isArray(b)) return false;
  const ka = Object.keys(a).sort(), kb = Object.keys(b).sort();
  if (ka.length !== kb.length || ka.some((k, i) => k !== kb[i])) return false;
  return ka.every((k) => sameJson((a as Record<string, unknown>)[k], (b as Record<string, unknown>)[k]));
}
