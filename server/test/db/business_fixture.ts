/**
 * Test fixture for Phase 5 (businesses, events): 8 for-sale properties in an open zone,
 * property n priced 10 000 × n Akçe with rent 50 × n per hour; 1–6 "other" 100 m²,
 * 7 "office", 8 "hotel" 400 m²; players U1 and U2 (no wallets yet); economy version 2.
 */
import type { Sql } from "../../src/db/client.ts";
import type { EconomyConfig } from "../../src/economy/config.ts";

/** Fills a fresh database with the world above. */
export async function seedBusinessWorld(sql: Sql, economy: EconomyConfig): Promise<void> {
  const [s] = await sql`insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, is_current)
    values ('test', now(), 't', 'h1', true) returning snapshot_id`;
  const sid = s.snapshot_id;
  const sq = "extensions.st_multi(extensions.st_geomfromtext('POLYGON((28.97 41.0,28.9701 41.0,28.9701 41.0001,28.97 41.0))', 4326))";
  const pt = "extensions.st_setsrid(extensions.st_point(28.97, 41.0), 4326)";
  await sql.unsafe(`insert into map.buildings (snapshot_id, building_id, geom, centroid, area_m2, category, use, height_m, eligible, chunk_i, chunk_j)
    select $1, 'w' || n, ${sq}, ${pt}, case when n = 8 then 400 else 100 end,
      case when n = 7 then 'office' when n = 8 then 'hotel' else 'other' end, 'other', 10, true, 0, 0
    from generate_series(1, 8) n`, [sid]);
  await sql.unsafe(`insert into game.properties (property_id, region, geom, created_snapshot)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'test', ${sq}, $1 from generate_series(1, 8) n`, [sid]);
  await sql.unsafe(`insert into game.property_buildings (property_id, snapshot_id, building_id, match)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 'w' || n, 'new' from generate_series(1, 8) n`, [sid]);
  await sql`insert into game.zones (zone_id, region, name, mahalle_keys, state, opened_at) values ('open1', 'test', 'O', '{A}', 'open', now())`;
  const [{ run_id }] = await sql`insert into game.curation_runs (snapshot_id, rules_hash) values (${sid}, 'r') returning run_id`;
  await sql.unsafe(`insert into game.property_curation (property_id, run_id, zone_id, listing, reason)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 'open1', 'for_sale', 'x' from generate_series(1, 8) n`, [run_id]);
  await sql`insert into game.economy_versions (economy_version, config) values (2, ${sql.json(economy as never)})`;
  await sql.unsafe(`insert into game.property_prices (property_id, run_id, price, income_per_hour, economy_version)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 10000 * n, 50 * n, 2 from generate_series(1, 8) n`, [run_id]);
  for (const u of ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002"]) {
    await sql`insert into auth.users (id) values (${u})`;
    await sql`insert into game.players (user_id) values (${u})`;
  }
}
