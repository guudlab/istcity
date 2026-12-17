import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, migrationFiles, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;

before(async () => {
  if (skip) return;
  db = await freshDatabase("schema");
  sql = db.sql;
  // One snapshot, building, property and player to read back.
  const [s] = await sql`insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, is_current)
    values ('test', now(), 't', 'h1', true) returning snapshot_id`;
  await sql`insert into map.buildings (snapshot_id, building_id, geom, centroid, area_m2, category, use, height_m, eligible, chunk_i, chunk_j)
    values (${s.snapshot_id}, 'w1', extensions.st_multi(extensions.st_geomfromtext('POLYGON((28.97 41.0,28.9701 41.0,28.9701 41.0001,28.97 41.0))', 4326)),
            extensions.st_setsrid(extensions.st_point(28.97005, 41.00005), 4326), 100, 'other', 'other', 9.6, true, 0, 0)`;
  await sql`insert into auth.users (id) values ('00000000-0000-4000-8000-000000000001')`;
});

after(async () => { if (!skip) await db.drop(); });

test("migrations apply on a fresh database and are named in order", { skip }, async () => {
  const files = migrationFiles();
  assert.ok(files.length >= 1);
  for (const f of files) assert.match(f, /^\d{14}_[a-z0-9_]+\.sql$/);
  const tables = await sql`select schemaname || '.' || tablename as t from pg_tables where schemaname in ('map','game') order by 1`;
  assert.deepEqual(tables.map((r) => r.t), [
    "game.achievement_claims", "game.business_events", "game.business_upgrades", "game.businesses", "game.chat_messages", "game.curation_overrides", "game.curation_runs",
    "game.daily_bonus", "game.daily_tasks",
    "game.economy_versions", "game.ledger_postings", "game.ledger_tx", "game.likes", "game.listings", "game.notifications", "game.offers",
    "game.ownership", "game.ownership_events", "game.players", "game.properties", "game.property_buildings",
    "game.property_curation", "game.property_prices", "game.rate_counters", "game.reports", "game.share_events", "game.share_listings", "game.shares", "game.streak_claims", "game.streaks",
    "game.wallets", "game.zones",
    "map.buildings", "map.mahalleler", "map.snapshots",
  ]);
  const rls = await sql`select count(*)::int as n from pg_tables where schemaname in ('map','game') and not rowsecurity`;
  assert.equal(rls[0].n, 0, "every table has RLS enabled");
});

for (const role of ["anon", "authenticated"]) {
  test(`${role} cannot read or write map/game tables`, { skip }, async () => {
    for (const q of [
      "select * from map.buildings",
      "select * from game.properties",
      "select * from game.players",
      "insert into game.curation_overrides (building_id, force) values ('w9', 'for_sale')",
      "update game.zones set state = 'open'",
      "delete from map.snapshots",
    ]) {
      await assert.rejects(
        sql.begin(async (tx) => { await tx.unsafe(`set local role ${role}`); await tx.unsafe(q); }),
        /permission denied/, `${role}: ${q}`,
      );
    }
  });
}

test("icitylive_api reads map and game but writes only players.last_seen_at", { skip }, async () => {
  const rows = await asApi(sql, (tx) => tx`select building_id from map.buildings`);
  assert.deepEqual(rows.map((r) => r.building_id), ["w1"]);
  await asApi(sql, (tx) => tx`insert into game.players (user_id) values ('00000000-0000-4000-8000-000000000001')`);
  await asApi(sql, (tx) => tx`update game.players set last_seen_at = now() where user_id = '00000000-0000-4000-8000-000000000001'`);
  for (const q of [
    "update game.players set display_name = 'x'",
    "insert into map.buildings (snapshot_id, building_id) values (1, 'w2')",
    "update game.zones set state = 'open'",
    "insert into game.property_curation (property_id, run_id, listing, reason) values (gen_random_uuid(), 1, 'for_sale', 'x')",
    "delete from game.players",
  ]) {
    await assert.rejects(asApi(sql, (tx) => tx.unsafe(q)), /permission denied/, q);
  }
});

test("constraints: one current snapshot per region, building id format, zone share under half", { skip }, async () => {
  await assert.rejects(sql`insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, is_current) values ('test', now(), 't', 'h2', true)`, /snapshots_one_current/);
  await assert.rejects(sql`insert into game.curation_overrides (building_id, force) values ('n5', 'for_sale')`, /check/);
  // Multipolygon parts are split into ids like r5_1 by the pipeline.
  await sql`insert into game.curation_overrides (building_id, force) values ('r5_1', 'not_for_sale')`;
  await assert.rejects(sql`insert into game.curation_overrides (building_id, force) values ('w5_', 'for_sale')`, /check/);
  await assert.rejects(sql`insert into game.zones (zone_id, region, name, mahalle_keys, target_share) values ('z', 'test', 'Z', '{}', 0.5)`, /check/);
  await assert.rejects(sql`insert into game.zones (zone_id, region, name, mahalle_keys, state) values ('z', 'test', 'Z', '{}', 'open')`, /check/);
});
