import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import type { ExportBuilding, ParsedExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { assignProperties } from "../../src/identity/apply.ts";
import { curateRegion } from "../../src/curation/apply.ts";
import type { Zone } from "../../src/curation/rules.ts";
import { readFileSync } from "node:fs";
import { validateEconomy } from "../../src/economy/config.ts";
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

test("with an economy config, curation stores it and prices every for-sale property; owned ones stay listed; retired owned ones go to review", { skip }, async () => {
  const economy = validateEconomy(JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")));
  const zones: Zone[] = [{ zone_id: "za", region: "test", name: "A", state: "open", opened_at: "2026-12-14", target_share: 0.4, mahalle_keys: ["A"], price_factor: 1.5 }];
  const r = await curateRegion(sql, "test", zones, new Map(), economy);
  assert.equal(r.skipped, false);
  assert.equal(r.priced, r.listings.for_sale);
  const [ev] = await sql`select economy_version, config->>'starting_grant' as g from game.economy_versions`;
  assert.deepEqual([ev.economy_version, ev.g], [economy.economy_version, "50000"]);
  // 90 m², no frontage, landmark 200 m → 100 × 90 × 1 × (1 + 0.5 × 100/270) × 1.5 = 16 000 (3 digits); other → 0.8 × 0.5 %.
  const prices = await sql`select pp.price, pp.income_per_hour from game.property_prices pp where pp.run_id = ${r.run_id}`;
  assert.ok(prices.length > 0);
  for (const p of prices) assert.deepEqual([Number(p.price), Number(p.income_per_hour)], [16_000, 64]);

  // Someone owns a building that is not for sale now; the next run keeps it listed with a price.
  const [np] = await sql`select c.property_id from game.property_curation c where c.listing = 'not_for_sale' limit 1`;
  await sql`insert into auth.users (id) values ('00000000-0000-4000-8000-000000000001')`;
  await sql`insert into game.players (user_id) values ('00000000-0000-4000-8000-000000000001')`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, economy_version) values ('30000000-0000-4000-8000-000000000000', '00000000-0000-4000-8000-000000000001', 'admin', 'seed', ${economy.economy_version})`;
    await tx`insert into game.ownership (property_id, owner_id, price_paid, income_per_hour, purchase_tx) values (${np.property_id}, '00000000-0000-4000-8000-000000000001', 1, 1, '30000000-0000-4000-8000-000000000000')`;
  });
  const r2 = await curateRegion(sql, "test", [{ ...zones[0], price_factor: 1.0 }], new Map(), economy);
  assert.equal(r2.skipped, false);
  const [own] = await sql`select c.listing, c.reason, pp.price from game.property_curation c join game.property_prices pp on pp.property_id = c.property_id and pp.run_id = c.run_id where c.property_id = ${np.property_id}`;
  assert.deepEqual([own.listing, own.reason, Number(own.price)], ["for_sale", "owned", 10_700]);
  assert.equal(r2.listings.for_sale, r.listings.for_sale, "the owned property takes a slot of the share");

  // A changed config without a new version is refused.
  await assert.rejects(curateRegion(sql, "test", zones, new Map(), { ...economy, starting_grant: 1 }), /bump it/);

  // The owned property is retired by a re-import: it goes to review once.
  await sql`update game.properties set retired_snapshot = created_snapshot, retired_reason = 'demolished' where property_id = ${np.property_id}`;
  const r3 = await curateRegion(sql, "test", zones, new Map(), economy);
  assert.equal(r3.retired_owned, 1);
  const r4 = await curateRegion(sql, "test", zones, new Map([["w39", "not_for_sale"]]), economy);
  assert.equal(r4.retired_owned, 0);
  const evs = await sql`select event, note from game.ownership_events where property_id = ${np.property_id}`;
  assert.deepEqual(evs.map((e) => [e.event, e.note]), [["retired_review", "demolished"]]);
});
