import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import type { ExportBuilding, ParsedExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { assignProperties } from "../../src/identity/apply.ts";
import { curateRegion } from "../../src/curation/apply.ts";
import type { Zone } from "../../src/curation/rules.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;

function rect(i: number, over: Partial<ExportBuilding> = {}): ExportBuilding {
  const u = 1e-4, lon = 28.97 + (i % 20) * 2 * u, lat = 41.0 + Math.floor(i / 20) * 2 * u;
  const ring: Array<[number, number]> = [[lon, lat], [lon + u, lat], [lon + u, lat + u], [lon, lat + u], [lon, lat]];
  return { id: `w${i}`, polygon: [ring], centroid: [lon + u / 2, lat + u / 2], area_m2: 90, cat: "other", use: "other", fr: 0, ld: 200, h: 9.6, el: true, mahalle: i < 30 ? "A" : "B", chunk: [0, 0], ...over };
}

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
before(async () => { if (!skip) { db = await freshDatabase("curation"); sql = db.sql; } });
after(async () => { if (!skip) await db.drop(); });

test("curation stores listings per property, syncs zones and overrides, and skips identical reruns", { skip }, async () => {
  const buildings = Array.from({ length: 40 }, (_, i) => rect(i, i === 0 ? { use: "landmark", el: false } : {}));
  const parsed: ParsedExport = {
    header: { format: "icitylive-buildings", version: 1, region: "test", name: "T", snapshot: "s", osm_timestamp: "2026-12-01T00:00:00Z", chunk_size_m: 250, buildings: 40, mahalleler: 0 },
    mahalleler: [], buildings,
  };
  await loadExport(sql, parsed, JSON.stringify(parsed), "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  const zones: Zone[] = [
    { zone_id: "za", region: "test", name: "A", state: "open", opened_at: "2026-12-14", target_share: 0.4, mahalle_keys: ["A"] },
    { zone_id: "zb", region: "test", name: "B", state: "closed", opened_at: null, target_share: 0.3, mahalle_keys: ["B"] },
    { zone_id: "other", region: "elsewhere", name: "X", state: "open", opened_at: "2026-12-14", target_share: 0.3, mahalle_keys: ["X"] },
  ];
  const r1 = await curateRegion(sql, "test", zones, new Map());
  assert.equal(r1.skipped, false);
  assert.deepEqual(r1.listings, { landmark: 1, for_sale: 12, not_for_sale: 17, zone_closed: 10 });
  assert.deepEqual(r1.by_mahalle.A, { buildings: 30, for_sale: 12, share: 0.4 });

  const rows = await sql`select b.building_id, c.listing, c.zone_id from game.property_curation c
    join game.property_buildings pb using (property_id) join map.buildings b using (snapshot_id, building_id) order by 1`;
  assert.equal(rows.length, 40);
  assert.equal(rows.find((r) => r.building_id === "w0")!.listing, "landmark");
  assert.deepEqual((await sql`select zone_id from game.zones order by 1`).map((r) => r.zone_id), ["za", "zb"], "only this region's zones");

  const r2 = await curateRegion(sql, "test", zones, new Map());
  assert.deepEqual([r2.skipped, r2.run_id], [true, r1.run_id]);

  // An override is a rule change: curation runs again and the override wins.
  const r3 = await curateRegion(sql, "test", zones, new Map([["w35", "for_sale"]]));
  assert.equal(r3.skipped, false);
  const [w35] = await sql`select c.listing, c.reason from game.property_curation c join game.property_buildings pb using (property_id) where pb.building_id = 'w35'`;
  assert.deepEqual([w35.listing, w35.reason], ["for_sale", "override"]);
  assert.deepEqual((await sql`select building_id, force from game.curation_overrides`).map((r) => [r.building_id, r.force]), [["w35", "for_sale"]]);
  const [n] = await sql`select count(*)::int as n from game.property_curation`;
  assert.equal(n.n, 40, "old run's rows are replaced, not added");

  await assert.rejects(curateRegion(sql, "nowhere", zones, new Map()), /no current snapshot/);
});
