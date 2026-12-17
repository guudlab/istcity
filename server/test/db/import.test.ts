import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import { parseExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
// The real pipeline produces the fixture, so ids and facts are exactly what the client chunks carry.
import { fixtureExport } from "./fixture.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
before(async () => { if (!skip) { db = await freshDatabase("import"); sql = db.sql; } });
after(async () => { if (!skip) await db.drop(); });

test("imports buildings and mahalleler with real geometry; re-import is a no-op; a new snapshot becomes current", { skip }, async () => {
  const text = fixtureExport();
  const parsed = parseExport(text);
  const r1 = await loadExport(sql, parsed, text, "test");
  assert.equal(r1.created, true);
  assert.equal(r1.buildings, 4);

  const rows = await sql`
    select building_id, use, eligible, mahalle_key, chunk_i, chunk_j, area_m2,
           extensions.st_isvalid(geom) as valid, extensions.st_area(geom::extensions.geography) as geo_area,
           extensions.st_contains(geom, centroid) as has_centroid
    from map.buildings where snapshot_id = ${r1.snapshotId} order by building_id`;
  assert.deepEqual(rows.map((r) => r.building_id), ["r301", "w101", "w102", "w106"]);
  for (const r of rows) {
    // Projected-plane area vs geodesic area: within 1 % at this latitude.
    assert.ok(Math.abs(r.geo_area - r.area_m2) / r.area_m2 < 0.01, `${r.building_id} area ${r.area_m2} vs ${r.geo_area}`);
  }
  const w101 = rows.find((r) => r.building_id === "w101")!;
  assert.equal(w101.mahalle_key, "SULTANAHMET");
  assert.deepEqual([w101.chunk_i, w101.chunk_j], [0, -1]);
  assert.equal(rows.find((r) => r.building_id === "r301")!.mahalle_key, null);

  const [m] = await sql`select mahalle_key, extensions.st_isvalid(geom) as valid from map.mahalleler where snapshot_id = ${r1.snapshotId}`;
  assert.deepEqual([m.mahalle_key, m.valid], ["SULTANAHMET", true]);
  // Building centroids fall inside their mahalle in PostGIS too.
  const [inside] = await sql`select count(*)::int as n from map.buildings b join map.mahalleler m using (snapshot_id, mahalle_key)
    where b.snapshot_id = ${r1.snapshotId} and extensions.st_contains(m.geom, b.centroid)`;
  assert.equal(inside.n, rows.filter((r) => r.mahalle_key !== null).length);
  assert.ok(inside.n >= 2);

  const r2 = await loadExport(sql, parsed, text, "test");
  assert.deepEqual([r2.created, r2.snapshotId], [false, r1.snapshotId]);
  const [count] = await sql`select count(*)::int as n from map.snapshots`;
  assert.equal(count.n, 1);

  // An OSM edit (the mosque r301 renamed) is a new snapshot and becomes current.
  const edited = fixtureExport((els) => {
    const r = els.find((e) => e.type === "relation" && e.id === 301)!;
    r.tags = { ...(r.tags as Record<string, string>), name: "Yeni Ad" };
  });
  const r3 = await loadExport(sql, parseExport(edited), edited, "test");
  assert.equal(r3.created, true);
  const cur = await sql`select snapshot_id from map.snapshots where region = 'test' and is_current`;
  assert.deepEqual(cur.map((r) => Number(r.snapshot_id)), [r3.snapshotId]);
  const [nm] = await sql`select name from map.buildings where snapshot_id = ${r3.snapshotId} and building_id = 'r301'`;
  assert.equal(nm.name, "Yeni Ad");
  // §22.1: sellable buildings carry no real name, even when the export has one.
  const named = await sql`select count(*)::int as n from map.buildings where eligible and name is not null`;
  assert.equal(named[0].n, 0);
});
