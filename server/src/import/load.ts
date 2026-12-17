/**
 * Loads a parsed building export into map.* (architecture §14.4). One
 * transaction: snapshot row, mahalleler, buildings, then it becomes the
 * region's current snapshot. Importing the same content again is a no-op.
 * Runs with the project's database owner (not the API role): it is an
 * operator tool started from GitHub Actions, never by players.
 */
import type { Sql, Tx } from "../db/client.ts";
import { contentHash, type ParsedExport } from "./parse.ts";

/** Rows per INSERT batch. */
export const BATCH = 1000;

/** Result of an import. */
export interface LoadResult { snapshotId: number; created: boolean; buildings: number; mahalleler: number; after?: unknown }

/** Work that runs in the same transaction after a new snapshot is loaded (identity, curation). */
export type AfterLoad = (tx: Tx, snapshotId: number, previousSnapshotId: number | null) => Promise<unknown>;

/** Imports `parsed` (whose raw text is `text`); returns the snapshot id and whether it was new. */
export async function loadExport(sql: Sql, parsed: ParsedExport, text: string, pipelineVersion: string, after?: AfterLoad): Promise<LoadResult> {
  const hash = await contentHash(text);
  const h = parsed.header;
  return (await sql.begin(async (tx) => {
    const existing = await tx`select snapshot_id from map.snapshots where region = ${h.region} and content_hash = ${hash}`;
    if (existing.length > 0) {
      return { snapshotId: Number(existing[0].snapshot_id), created: false, buildings: parsed.buildings.length, mahalleler: parsed.mahalleler.length };
    }
    const stats = { buildings: parsed.buildings.length, mahalleler: parsed.mahalleler.length, source_snapshot: h.snapshot, name: h.name };
    const [s] = await tx`
      insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, stats)
      values (${h.region}, ${h.osm_timestamp ?? new Date(0).toISOString()}, ${pipelineVersion}, ${hash}, ${tx.json(stats)})
      returning snapshot_id`;
    const sid = Number(s.snapshot_id);

    for (let i = 0; i < parsed.mahalleler.length; i += BATCH) {
      const rows = parsed.mahalleler.slice(i, i + BATCH).map((m) => ({
        mahalle_key: m.key, name: m.name, osm_id: m.osm_id,
        geojson: JSON.stringify({ type: "MultiPolygon", coordinates: m.polygons }),
      }));
      await tx`
        insert into map.mahalleler (snapshot_id, mahalle_key, name, osm_id, geom)
        select ${sid}, r.mahalle_key, r.name, r.osm_id,
               extensions.st_multi(extensions.st_collectionextract(extensions.st_makevalid(extensions.st_setsrid(extensions.st_geomfromgeojson(r.geojson), 4326)), 3))
        from jsonb_to_recordset(${tx.json(rows)}) as r(mahalle_key text, name text, osm_id text, geojson text)`;
    }

    for (let i = 0; i < parsed.buildings.length; i += BATCH) {
      const rows = parsed.buildings.slice(i, i + BATCH).map((b) => ({
        building_id: b.id,
        geojson: JSON.stringify({ type: "MultiPolygon", coordinates: [b.polygon] }),
        lon: b.centroid[0], lat: b.centroid[1], area_m2: b.area_m2, category: b.cat, use: b.use,
        frontage_m: b.fr > 0 ? b.fr : null, landmark_dist_m: b.ld, height_m: b.h, eligible: b.el,
        mahalle_key: b.mahalle, chunk_i: b.chunk[0], chunk_j: b.chunk[1], // §22.1: sellable buildings never carry a real OSM name (the pipeline drops it too).
        name: b.el ? null : b.name ?? null, address: b.addr ?? null,
      }));
      await tx`
        insert into map.buildings (snapshot_id, building_id, geom, centroid, area_m2, category, use, frontage_m, landmark_dist_m,
                                   height_m, eligible, mahalle_key, chunk_i, chunk_j, name, address)
        select ${sid}, r.building_id,
               extensions.st_multi(extensions.st_setsrid(extensions.st_geomfromgeojson(r.geojson), 4326)),
               extensions.st_setsrid(extensions.st_point(r.lon, r.lat), 4326),
               r.area_m2, r.category, r.use, r.frontage_m, r.landmark_dist_m, r.height_m, r.eligible,
               r.mahalle_key, r.chunk_i, r.chunk_j, r.name, r.address
        from jsonb_to_recordset(${tx.json(rows)}) as r(building_id text, geojson text, lon float8, lat float8, area_m2 real,
             category text, use text, frontage_m real, landmark_dist_m real, height_m real, eligible boolean,
             mahalle_key text, chunk_i int, chunk_j int, name text, address text)`;
    }

    // Fresh statistics so identity matching gets a sane plan on the new rows.
    await tx`analyze map.buildings`;
    await tx`analyze map.mahalleler`;
    const prev = await tx`select snapshot_id from map.snapshots where region = ${h.region} and is_current`;
    const prevSid = prev.length > 0 ? Number(prev[0].snapshot_id) : null;
    await tx`update map.snapshots set is_current = false where region = ${h.region} and is_current`;
    await tx`update map.snapshots set is_current = true where snapshot_id = ${sid}`;
    const extra = after ? await after(tx, sid, prevSid) : undefined;
    return { snapshotId: sid, created: true, buildings: parsed.buildings.length, mahalleler: parsed.mahalleler.length, after: extra };
  })) as LoadResult;
}
