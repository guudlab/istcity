/**
 * Applies property identity matching (match.ts) to a freshly loaded snapshot
 * (architecture §14.5). Runs inside the import transaction, as the database owner.
 */
import type { Tx } from "../db/client.ts";
import { matchProperties, type MatchResult } from "./match.ts";

/** Counts reported by the import. */
export interface IdentityReport { same_id: number; geometry: number; new: number; retired: Record<string, number> }

/** Links every building of snapshot `sid` to a property, using `prevSid` (or none) for continuity. Idempotent. */
export async function assignProperties(tx: Tx, region: string, sid: number, prevSid: number | null): Promise<IdentityReport> {
  const report: IdentityReport = { same_id: 0, geometry: 0, new: 0, retired: {} };
  const [done] = await tx`select count(*)::int as n from game.property_buildings where snapshot_id = ${sid}`;
  if (done.n > 0) return report;

  const newIds = (await tx`select building_id from map.buildings where snapshot_id = ${sid}`).map((r) => r.building_id as string);
  let prev: Array<{ property_id: string; building_id: string }> = [];
  let overlaps: Array<{ property_id: string; building_id: string; iou: number }> = [];
  if (prevSid !== null) {
    prev = (await tx`
      select pb.property_id::text as property_id, pb.building_id
      from game.property_buildings pb join game.properties p using (property_id)
      where pb.snapshot_id = ${prevSid} and p.retired_snapshot is null`) as unknown as typeof prev;
    // IoU in lon/lat degrees: a ratio, so the projection cancels out at building scale.
    // Identical footprints (most of them between snapshots) skip the geometry maths.
    overlaps = (await tx`
      with o as (
        select pb.property_id, nb.building_id, extensions.st_orderingequals(ob.geom, nb.geom) as same,
               ob.geom as a, nb.geom as b
        from game.property_buildings pb
        join game.properties p using (property_id)
        join map.buildings ob on ob.snapshot_id = pb.snapshot_id and ob.building_id = pb.building_id
        join map.buildings nb on nb.snapshot_id = ${sid} and extensions.st_intersects(ob.geom, nb.geom)
        where pb.snapshot_id = ${prevSid} and p.retired_snapshot is null)
      select property_id::text as property_id, building_id,
             case when same then 1.0 else
               extensions.st_area(extensions.st_intersection(extensions.st_makevalid(a), extensions.st_makevalid(b)))
               / nullif(extensions.st_area(extensions.st_union(extensions.st_makevalid(a), extensions.st_makevalid(b))), 0) end as iou
      from o`)
      .map((r) => ({ property_id: r.property_id as string, building_id: r.building_id as string, iou: Number(r.iou ?? 0) }))
      .filter((r) => r.iou > 0);
  }

  const result: MatchResult = matchProperties(prev, newIds, overlaps);
  const links = result.links.map((l) => ({ ...l, property_id: l.property_id ?? crypto.randomUUID() }));
  const created = links.filter((l, i) => result.links[i].property_id === null);
  for (const l of links) report[l.match]++;
  for (const r of result.retired) report.retired[r.reason] = (report.retired[r.reason] ?? 0) + 1;

  const BATCH = 2000;
  for (let i = 0; i < created.length; i += BATCH) {
    const rows = created.slice(i, i + BATCH).map((l) => ({ property_id: l.property_id, building_id: l.building_id }));
    await tx`
      insert into game.properties (property_id, region, geom, created_snapshot)
      select r.property_id, ${region}, b.geom, ${sid}
      from jsonb_to_recordset(${tx.json(rows)}) as r(property_id uuid, building_id text)
      join map.buildings b on b.snapshot_id = ${sid} and b.building_id = r.building_id`;
  }
  for (let i = 0; i < links.length; i += BATCH) {
    const rows = links.slice(i, i + BATCH);
    await tx`
      insert into game.property_buildings (property_id, snapshot_id, building_id, match, iou)
      select r.property_id, ${sid}, r.building_id, r.match, r.iou
      from jsonb_to_recordset(${tx.json(rows)}) as r(property_id uuid, building_id text, match text, iou real)`;
  }
  if (result.retired.length > 0) {
    await tx`
      update game.properties p set retired_snapshot = ${sid}, retired_reason = r.reason
      from jsonb_to_recordset(${tx.json(result.retired)}) as r(property_id uuid, reason text)
      where p.property_id = r.property_id`;
  }
  return report;
}
