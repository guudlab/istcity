import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { createApp } from "../../src/app.ts";
import { loadConfig } from "../../src/config.ts";
import { parseExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { assignProperties } from "../../src/identity/apply.ts";
import { curateRegion } from "../../src/curation/apply.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { openCost } from "../../src/economy/business.ts";
import { claims, makeKey, NOW, signToken, staticResolver, type TestKey } from "../helpers.ts";
import { fixtureExport } from "./fixture.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const A = "00000000-0000-4000-8000-00000000000a";
const B = "00000000-0000-4000-8000-00000000000b";

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let key: TestKey;
let app: (r: Request) => Promise<Response>;
const auth: Record<string, Record<string, string>> = {};
let pid = "";
let n = 0;
const k = () => `api-key-${++n}-${Date.now()}`;

type J = Record<string, any>;
const get = (path: string, who = "A", headers: Record<string, string> = {}) => app(new Request(`http://x/api${path}`, { headers: { ...auth[who], ...headers } }));
const post = (path: string, body: unknown, who = "A") =>
  app(new Request(`http://x/api${path}`, { method: "POST", headers: { ...auth[who], "content-type": "application/json" }, body: JSON.stringify(body) }));

before(async () => {
  if (skip) return;
  db = await freshDatabase("business_api");
  sql = db.sql;
  const text = fixtureExport();
  await loadExport(sql, parseExport(text), text, "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  await curateRegion(sql, "test", [{ zone_id: "z", region: "test", name: "Sultanahmet", state: "open", opened_at: "2026-12-14", target_share: 0.49, mahalle_keys: ["SULTANAHMET"] }], new Map(), economy);
  for (const u of [A, B]) await sql`insert into auth.users (id) values (${u})`;
  key = await makeKey("ES256", "k");
  app = createApp({ config, keys: staticResolver([key]), db: sql, now: () => NOW });
  auth.A = { authorization: `Bearer ${await signToken(key, claims({ sub: A }))}` };
  auth.B = { authorization: `Bearer ${await signToken(key, claims({ sub: B }))}` };
  await get("/v1/me");
  // Buy a for-sale building; top up through the ledger for the tests.
  const rows = await sql`select c.property_id::text as property_id, pp.price, pb.building_id from game.property_curation c
    join game.property_prices pp using (property_id, run_id)
    join game.property_buildings pb using (property_id)
    where c.listing = 'for_sale' order by pp.price limit 1`;
  assert.ok(rows.length === 1, "fixture has a for-sale building");
  pid = rows[0].property_id;
  // The fixture's for-sale building is residential; make it a shop so the kafe tests apply.
  await sql`update map.buildings set category = 'commercial' where building_id = ${rows[0].building_id}`;
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${A}, 'admin', 'topup', (select max(economy_version) from game.economy_versions)) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + A}, 5000000), (${t.tx_id}, 'system:admin', -5000000)`;
    await tx`update game.wallets set balance = balance + 5000000 where user_id = ${A}`;
  });
  const r = await post(`/v1/properties/${pid}/purchase`, { expected_price: Number(rows[0].price), idempotency_key: k() });
  assert.equal(r.status, 200, await r.text());
});
after(async () => { if (!skip) await db.drop(); });

test("catalog: public, ETag by economy version, no blocked-word list", { skip }, async () => {
  const r = await get("/v1/catalog/businesses");
  assert.equal(r.status, 200);
  const c = await r.json() as J;
  assert.equal(c.economy_version, 5);
  assert.equal(c.types.length, 6);
  assert.deepEqual(c.name, { min: 2, max: 24 });
  const again = await get("/v1/catalog/businesses", "A", { "if-none-match": r.headers.get("etag")! });
  assert.equal(again.status, 304);
});

test("property detail before a business: allowed types, open cost, default name", { skip }, async () => {
  const d = await (await get(`/v1/me/properties/${pid}`)).json() as J;
  assert.equal(d.business, null);
  assert.ok(d.allowed_types.includes("kafe"));
  assert.equal(d.costs.open, openCost(economy.businesses!, d.price_paid));
  assert.equal(d.costs.level, null);
  assert.equal(typeof d.default_name, "string");
  assert.equal(d.events_daily_limit, 8);
  assert.equal((await get(`/v1/me/properties/${pid}`, "B")).status, 403);
  assert.equal((await get(`/v1/me/properties/not-a-uuid`)).status, 404);
});

test("open business: validation, bad name, price_changed, success, replay", { skip }, async () => {
  const d = await (await get(`/v1/me/properties/${pid}`)).json() as J;
  const base = { type: "kafe", name: "Sur Kahvesi", expected_cost: d.costs.open };
  assert.equal((await post(`/v1/me/properties/${pid}/business`, { ...base })).status, 400, "no key");
  assert.equal((await post(`/v1/me/properties/${pid}/business`, { ...base, type: "Kafe!", idempotency_key: k() })).status, 400);
  const bad = await post(`/v1/me/properties/${pid}/business`, { ...base, name: "amk kafe", idempotency_key: k() });
  assert.equal(bad.status, 422);
  assert.equal((await bad.json() as J).error.code, "bad_name");
  const brand = await post(`/v1/me/properties/${pid}/business`, { ...base, name: "Starbucks Sirkeci", idempotency_key: k() });
  assert.equal(brand.status, 422);
  assert.equal((await brand.json() as J).error.code, "brand_name");
  const changed = await post(`/v1/me/properties/${pid}/business`, { ...base, expected_cost: base.expected_cost + 1, idempotency_key: k() });
  assert.equal(changed.status, 409);
  assert.equal((await changed.json() as J).error.price, base.expected_cost);
  const kk = k();
  const ok = await post(`/v1/me/properties/${pid}/business`, { ...base, name: "  Sur   Kahvesi ", idempotency_key: kk });
  assert.equal(ok.status, 200);
  const body = await ok.json() as J;
  assert.deepEqual(body.business, { type: "kafe", name: "Sur Kahvesi", level: 1, upgrades: [] });
  assert.equal(body.wallet.balance, body.balance);
  const replay = await (await post(`/v1/me/properties/${pid}/business`, { ...base, name: "  Sur   Kahvesi ", idempotency_key: kk })).json() as J;
  assert.equal(replay.replayed, true);
  assert.equal((await post(`/v1/me/properties/${pid}/business`, { ...base, idempotency_key: k() })).status, 409);
});

test("detail with a business: level and upgrade costs; buying them", { skip }, async () => {
  const d = await (await get(`/v1/me/properties/${pid}`)).json() as J;
  assert.equal(d.business.level, 1);
  assert.deepEqual(Object.keys(d.costs.upgrades).sort(), ["cini_tabela", "espresso_makinesi", "teras_kati"]);
  const lv = await post(`/v1/me/properties/${pid}/upgrade`, { upgrade: "level", expected_cost: d.costs.level, idempotency_key: k() });
  assert.equal(lv.status, 200, await lv.clone().text());
  assert.equal((await lv.json() as J).business.level, 2);
  const up = await post(`/v1/me/properties/${pid}/upgrade`, { upgrade: "cini_tabela", expected_cost: d.costs.upgrades.cini_tabela, idempotency_key: k() });
  assert.equal(up.status, 200);
  const again = await post(`/v1/me/properties/${pid}/upgrade`, { upgrade: "cini_tabela", expected_cost: d.costs.upgrades.cini_tabela, idempotency_key: k() });
  assert.equal(again.status, 409);
  assert.equal((await again.json() as J).error.code, "already_bought");
  const d2 = await (await get(`/v1/me/properties/${pid}`)).json() as J;
  assert.deepEqual(Object.keys(d2.costs.upgrades).sort(), ["espresso_makinesi", "teras_kati"]);
  assert.equal(d2.cap_hours, 9);
});

test("list shows business and the open event; event start and complete through the API", { skip }, async () => {
  const list = await (await get("/v1/me/properties")).json() as J;
  const mine = list.properties.find((p: J) => p.property_id === pid);
  assert.equal(mine.business.name, "Sur Kahvesi");
  assert.equal(mine.event.status, "offered");
  const ev = mine.event;
  const s = await post(`/v1/me/events/${ev.event_id}/start`, { idempotency_key: k() });
  assert.equal(s.status, 200);
  const tooFast = await post(`/v1/me/events/${ev.event_id}/complete`, { idempotency_key: k() });
  assert.equal(tooFast.status, 409);
  assert.equal((await tooFast.json() as J).error.code, "too_fast");
  await sql`update game.business_events set started_at = now() - interval '30 seconds' where event_id = ${ev.event_id}`;
  const done = await post(`/v1/me/events/${ev.event_id}/complete`, { idempotency_key: k() });
  assert.equal(done.status, 200);
  const body = await done.json() as J;
  assert.ok(body.reward > 0);
  assert.equal(body.events_today, 1);
  assert.equal((await post(`/v1/me/events/${ev.event_id}/start`, {}, "B")).status, 404);
});

test("collect one property", { skip }, async () => {
  await sql`update game.ownership set last_collected_at = now() - interval '2 hours' where property_id = ${pid}`;
  const r = await post(`/v1/me/properties/${pid}/collect`, { idempotency_key: k() });
  assert.equal(r.status, 200);
  const body = await r.json() as J;
  assert.equal(body.properties, 1);
  assert.ok(body.collected > 0);
  assert.equal((await post(`/v1/me/properties/${pid}/collect`, { idempotency_key: k() }, "B")).status, 403);
  assert.equal(healthy(await ledgerCheck(sql, 20)), true);
});
