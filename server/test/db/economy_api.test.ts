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
import { validateEconomy } from "../../src/economy/config.ts";
import { claims, makeKey, NOW, signToken, staticResolver, type TestKey } from "../helpers.ts";
import { fixtureExport } from "./fixture.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
const economy = validateEconomy(JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")));
const A = "00000000-0000-4000-8000-00000000000a";
const B = "00000000-0000-4000-8000-00000000000b";

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let key: TestKey;
let app: (r: Request) => Promise<Response>;
const auth: Record<string, Record<string, string>> = {};
let forSale: Array<{ building_id: string; property_id: string }> = [];

before(async () => {
  if (skip) return;
  db = await freshDatabase("economy_api");
  sql = db.sql;
  const text = fixtureExport();
  await loadExport(sql, parseExport(text), text, "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  await curateRegion(sql, "test", [{ zone_id: "z", region: "test", name: "Sultanahmet", state: "open", opened_at: "2026-12-14", target_share: 0.49, mahalle_keys: ["SULTANAHMET"] }], new Map(), economy);
  for (const u of [A, B]) await sql`insert into auth.users (id) values (${u})`;
  key = await makeKey("ES256", "k");
  app = createApp({ config, keys: staticResolver([key]), db: sql, now: () => NOW });
  auth.A = { authorization: `Bearer ${await signToken(key, claims({ sub: A }))}` };
  auth.B = { authorization: `Bearer ${await signToken(key, claims({ sub: B }))}` };
  forSale = (await sql`select pb.building_id, c.property_id::text as property_id from game.property_curation c
    join game.property_buildings pb using (property_id) where c.listing = 'for_sale' order by pb.building_id`) as unknown as typeof forSale;
});
after(async () => { if (!skip) await db.drop(); });

const get = (path: string, who = "A", headers: Record<string, string> = {}) => app(new Request(`http://x/api${path}`, { headers: { ...auth[who], ...headers } }));
const post = (path: string, body: unknown, who = "A") =>
  app(new Request(`http://x/api${path}`, { method: "POST", headers: { ...auth[who], "content-type": "application/json" }, body: typeof body === "string" ? body : JSON.stringify(body) }));
const priceOf = async (pid: string) => (await (await get(`/v1/properties/${pid}`)).json() as { price: number }).price;

test("/v1/me opens a wallet with the starting grant, once", { skip }, async () => {
  assert.ok(forSale.length >= 1, "fixture has a for-sale building");
  const me = await (await get("/v1/me")).json() as { wallet: { balance: number } };
  assert.equal(me.wallet.balance, 50_000);
  const again = await (await get("/v1/me")).json() as { wallet: { balance: number } };
  assert.equal(again.wallet.balance, 50_000);
  const w = await (await get("/v1/me/wallet", "B")).json() as Record<string, unknown>;
  assert.deepEqual({ ...w, server_time: "x" }, { balance: 50_000, pending: 0, income_per_hour: 0, cap_hours: 8, properties: 0, partnerships: 0, full_at: null, server_time: "x" });
});

test("property info shows the list price and hourly income of a for-sale building", { skip }, async () => {
  const info = await (await get(`/v1/properties/${forSale[0].property_id}`)).json() as { listing: string; price: number; income_per_hour: number; owner: unknown };
  assert.equal(info.listing, "for_sale");
  assert.ok(Number.isSafeInteger(info.price) && info.price > 0);
  assert.ok(info.income_per_hour > 0);
  assert.equal(info.owner, null);
});

test("purchase: validation, price_changed, success, replay, already_owned", { skip }, async () => {
  const pid = forSale[0].property_id;
  const price = await priceOf(pid);
  const k1 = "buy-aaaaaaaa-0001";
  for (const [body, why] of [["nope", "not JSON"], [{ expected_price: price }, "no key"], [{ expected_price: 1.5, idempotency_key: k1 }, "fraction"], [{ expected_price: price, idempotency_key: "short" }, "short key"]] as const) {
    const r = await post(`/v1/properties/${pid}/purchase`, body);
    assert.equal(r.status, 400, why);
  }
  const changed = await post(`/v1/properties/${pid}/purchase`, { expected_price: price + 1, idempotency_key: "buy-aaaaaaaa-0000" });
  assert.equal(changed.status, 409);
  assert.deepEqual(await changed.json(), { error: { price, code: "price_changed", message: "price changed" } });

  const ok = await post(`/v1/properties/${pid}/purchase`, { expected_price: price, idempotency_key: k1 });
  assert.equal(ok.status, 200);
  const body = await ok.json() as { property: { owner: { is_me: boolean } }; wallet: { balance: number }; replayed: boolean };
  assert.deepEqual([body.property.owner, body.wallet.balance, body.replayed], [{ is_me: true }, 50_000 - price, false]);
  const replay = await (await post(`/v1/properties/${pid}/purchase`, { expected_price: price, idempotency_key: k1 })).json() as { replayed: boolean; wallet: { balance: number } };
  assert.deepEqual([replay.replayed, replay.wallet.balance], [true, 50_000 - price]);

  const taken = await post(`/v1/properties/${pid}/purchase`, { expected_price: price, idempotency_key: "buy-bbbbbbbb-0001" }, "B");
  assert.equal(taken.status, 409);
  assert.equal((await taken.json() as { error: { code: string } }).error.code, "already_owned");
  assert.equal((await post(`/v1/properties/00000000-0000-4000-8000-00000000dead/purchase`, { expected_price: 1, idempotency_key: "buy-x-00000001" })).status, 404);
});

test("owned shows in property info and in the overlay (mine for the buyer only), and the ETag changes", { skip }, async () => {
  const pid = forSale[0].property_id;
  const a = await (await get(`/v1/properties/${pid}`)).json() as Record<string, unknown>;
  const b = await (await get(`/v1/properties/${pid}`, "B")).json() as Record<string, unknown>;
  assert.deepEqual([a.listing, a.owner, a.price], ["owned", { is_me: true }, null]);
  assert.deepEqual(b.owner, { is_me: false });
  const [{ chunk_i, chunk_j }] = await sql`select chunk_i, chunk_j from map.buildings where building_id = ${forSale[0].building_id}`;
  const path = `/v1/regions/test/chunks/${chunk_i}_${chunk_j}`;
  const oa = await (await get(path)).json() as { items: Array<{ property_id: string; listing: string; mine?: boolean }> };
  const ob = await (await get(path, "B")).json() as typeof oa;
  assert.deepEqual(oa.items.find((x) => x.property_id === pid), { building_id: forSale[0].building_id, property_id: pid, listing: "owned", mine: true });
  assert.equal(ob.items.find((x) => x.property_id === pid)!.mine, false);
  const etag = (await get(path)).headers.get("etag")!;
  assert.match(etag, /-1\.[0-9a-z]+-/, "one owner in the ETag");
});

test("wallet, properties and Topla: income accrues by server time up to the cap and is paid once", { skip }, async () => {
  const pid = forSale[0].property_id;
  await sql`update game.ownership set last_collected_at = now() - interval '2 hours' where property_id = ${pid}`;
  const w = await (await get("/v1/me/wallet")).json() as { pending: number; income_per_hour: number; properties: number; full_at: string };
  assert.equal(w.properties, 1);
  assert.equal(w.pending, w.income_per_hour * 2);
  const props = await (await get("/v1/me/properties")).json() as { properties: Array<{ property_id: string; pending: number; building_id: string; chunk: number[] }> };
  assert.deepEqual(props.properties.map((p) => [p.property_id, p.pending, p.building_id]), [[pid, w.pending, forSale[0].building_id]]);

  const before = (await (await get("/v1/me")).json() as { wallet: { balance: number } }).wallet.balance;
  const c = await (await post("/v1/me/collect", { idempotency_key: "collect-0000-0001" })).json() as { collected: number; wallet: { balance: number } };
  assert.equal(c.collected, w.pending);
  assert.equal(c.wallet.balance, before + w.pending);
  const again = await (await post("/v1/me/collect", { idempotency_key: "collect-0000-0002" })).json() as { collected: number };
  assert.equal(again.collected, 0);
  assert.equal((await post("/v1/me/collect", {})).status, 400);
  assert.equal((await post("/v1/me/collect", { idempotency_key: "buy-aaaaaaaa-0001" })).status, 409, "a purchase key is not a collect key");
});

test("insufficient funds is 402 with the price and balance", { skip }, async () => {
  if (forSale.length < 2) return;
  await sql`update game.property_prices set price = 9000000 where property_id = ${forSale[1].property_id}`;
  const r = await post(`/v1/properties/${forSale[1].property_id}/purchase`, { expected_price: 9_000_000, idempotency_key: "buy-bbbbbbbb-0009" }, "B");
  assert.equal(r.status, 402);
  const e = (await r.json() as { error: { code: string; price: number; balance: number } }).error;
  assert.deepEqual([e.code, e.price, e.balance], ["insufficient_funds", 9_000_000, 50_000]);
});

test("economy endpoints need a token", { skip }, async () => {
  for (const r of [await app(new Request("http://x/api/v1/me/wallet")), await app(new Request("http://x/api/v1/me/collect", { method: "POST", body: "{}" }))]) assert.equal(r.status, 401);
});
