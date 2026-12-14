/**
 * Runs curation for a region's current snapshot and stores the result
 * (architecture §14.6). Syncs game.zones and game.curation_overrides from the
 * committed files first. Skips when the same rules already ran on the same snapshot.
 */
import type { Sql } from "../db/client.ts";
import { contentHash } from "../import/parse.ts";
import { curate, shareReport, validateZones, type CurationInput, type OverrideForce, type Zone } from "./rules.ts";

/** Bump when rules.ts changes behaviour, so the next import re-runs curation. */
export const RULES_VERSION = 1;

/** What a curation run did. */
export interface CurationReport {
  skipped: boolean; run_id: number | null; snapshot_id: number;
  listings: Record<string, number>; by_mahalle: ReturnType<typeof shareReport>;
}

/** Curates `region` (zones for other regions are ignored). */
export async function curateRegion(sql: Sql, region: string, allZones: readonly Zone[], overrides: ReadonlyMap<string, OverrideForce>): Promise<CurationReport> {
  validateZones(allZones);
  const zones = allZones.filter((z) => z.region === region);
  const rulesHash = await contentHash(JSON.stringify({ v: RULES_VERSION, zones, overrides: [...overrides].sort() }));
  return (await sql.begin(async (tx) => {
    const cur = await tx`select snapshot_id from map.snapshots where region = ${region} and is_current`;
    if (cur.length === 0) throw new Error(`no current snapshot for region ${region}; import one first`);
    const sid = Number(cur[0].snapshot_id);
    const last = await tx`select run_id, rules_hash, report from game.curation_runs where snapshot_id = ${sid} order by run_id desc limit 1`;
    if (last.length > 0 && last[0].rules_hash === rulesHash) {
      const r = last[0].report as { listings: Record<string, number>; by_mahalle: ReturnType<typeof shareReport> };
      return { skipped: true, run_id: Number(last[0].run_id), snapshot_id: sid, listings: r.listings, by_mahalle: r.by_mahalle };
    }

    const inputs = (await tx`
      select p.property_id::text as property_id, pb.building_id, b.use, b.area_m2, b.frontage_m, b.landmark_dist_m, b.eligible, b.mahalle_key
      from game.property_buildings pb
      join game.properties p using (property_id)
      join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
      where pb.snapshot_id = ${sid} and p.retired_snapshot is null`).map((r) => ({
        property_id: r.property_id as string, building_id: r.building_id as string, use: r.use as string,
        area_m2: Number(r.area_m2), frontage_m: r.frontage_m === null ? null : Number(r.frontage_m),
        landmark_dist_m: r.landmark_dist_m === null ? null : Number(r.landmark_dist_m),
        eligible: r.eligible as boolean, mahalle_key: r.mahalle_key as string | null,
      } satisfies CurationInput));
    const outputs = curate(inputs, zones, overrides);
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
    return { skipped: false, run_id: runId, snapshot_id: sid, listings, by_mahalle };
  })) as CurationReport;
}
