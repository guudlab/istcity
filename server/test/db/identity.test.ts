import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import type { ExportBuilding, ParsedExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { assignProperties } from "../../src/identity/apply.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;

/** Rectangle building at grid cell (x, y) with width w and height h in 1e-4 degree units (~8-11 m). */
function rect(id: string, x: number, y: number, w = 1, h = 1): ExportBuilding {
  const u = 1e-4, lon = 28.97 + x * u, lat = 41.0 + y * u;
  const ring: Array<[number, number]> = [[lon, lat], [lon + w * u, lat], [lon + w * u, lat + h * u], [lon, lat + h * u], [lon, lat]];
  return { id, polygon: [ring], centroid: [lon + (w * u) / 2, lat + (h * u) / 2], area_m2: 80 * w * h, cat: "other", use: "other", fr: 0, ld: null, h: 9.6, el: true, mahalle: null, chunk: [0, 0] };
}
function snapshot(buildings: ExportBuilding[], tag: string): { parsed: ParsedExport; text: string } {
  const parsed: ParsedExport = {
    header: { format: "icitylive-buildings", version: 1, region: "test", name: "Test", snapshot: tag, osm_timestamp: "2026-12-01T00:00:00Z", chunk_size_m: 250, buildings: buildings.length, mahalleler: 0 },
    mahalleler: [], buildings,
  };
  return { parsed, text: JSON.stringify(parsed) };
}

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
before(async () => { if (!skip) { db = await freshDatabase("identity"); sql = db.sql; } });
after(async () => { if (!skip) await db.drop(); });

const load = (s: { parsed: ParsedExport; text: string }) =>
  loadExport(sql, s.parsed, s.text, "test", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));

async function propertyOf(sid: number, building: string): Promise<string | null> {
  const r = await sql`select property_id::text as p from game.property_buildings where snapshot_id = ${sid} and building_id = ${building}`;
  return r.length ? (r[0].p as string) : null;
}

test("property ids survive unchanged, edited and redrawn buildings; splits, merges and demolitions retire", { skip }, async () => {
  const s1 = await load(snapshot([
    rect("w1", 0, 0),           // unchanged
    rect("w2", 3, 0),           // redrawn with a new id (w20)
    rect("w3", 6, 0, 2, 1),     // split into w30 + w31
    rect("w4", 10, 0),          // merged with w5 into w45
    rect("w5", 11, 0),
    rect("w6", 14, 0),          // demolished
    rect("w7", 17, 0),          // slightly edited, same id
  ], "s1"));
  assert.deepEqual(s1.after, { same_id: 0, geometry: 0, new: 7, retired: {} });
  const p = Object.fromEntries(await Promise.all(["w1", "w2", "w3", "w4", "w5", "w6", "w7"].map(async (b) => [b, await propertyOf(s1.snapshotId, b)])));

  const s2 = await load(snapshot([
    rect("w1", 0, 0),
    rect("w20", 3, 0),
    rect("w30", 6, 0), rect("w31", 7, 0),
    rect("w45", 10, 0, 2, 1),
    { ...rect("w7", 17, 0), polygon: [[[28.9717, 41.0], [28.97181, 41.0], [28.97181, 41.0001], [28.9717, 41.0001], [28.9717, 41.0]]] },
    rect("w8", 20, 0),          // brand new
  ], "s2"));
  assert.deepEqual(s2.after, { same_id: 2, geometry: 1, new: 4, retired: { split: 1, merged: 2, demolished: 1 } });
  assert.equal(await propertyOf(s2.snapshotId, "w1"), p.w1);
  assert.equal(await propertyOf(s2.snapshotId, "w20"), p.w2, "redrawn building keeps its property");
  assert.equal(await propertyOf(s2.snapshotId, "w7"), p.w7, "small edit keeps the property");
  for (const b of ["w30", "w31", "w45", "w8"]) assert.ok(![p.w3, p.w4, p.w5].includes(await propertyOf(s2.snapshotId, b)), b);

  const retired = await sql`select property_id::text as p, retired_reason as r, retired_snapshot as s from game.properties where retired_snapshot is not null order by 1`;
  const reasons = Object.fromEntries(retired.map((r) => [r.p, r.r]));
  assert.deepEqual([reasons[p.w3], reasons[p.w4], reasons[p.w5], reasons[p.w6]], ["split", "merged", "merged", "demolished"]);
  assert.ok(retired.every((r) => Number(r.s) === s2.snapshotId));

  // Running identity again for the same snapshot changes nothing.
  const again = await sql.begin((tx) => assignProperties(tx, "test", s2.snapshotId, s1.snapshotId));
  assert.deepEqual(again, { same_id: 0, geometry: 0, new: 0, retired: {} });
  const [n] = await sql`select count(*)::int as n from game.properties`;
  assert.equal(n.n, 11);
});
