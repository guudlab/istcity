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
import { claims, makeKey, NOW, signToken, staticResolver, type TestKey } from "../helpers.ts";
import { fixtureExport } from "./fixture.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const A = "00000000-0000-4000-8000-0000000000a1";
const B = "00000000-0000-4000-8000-0000000000b1";
const G = "00000000-0000-4000-8000-0000000000c1";

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let key: TestKey;
let app: (r: Request) => Promise<Response>;
const auth: Record<string, Record<string, string>> = {};
let pid = "";
let price = 0;
let n = 0;
const k = () => `soc-key-${++n}-${Date.now()}`;
type J = Record<string, any>;
const get = (path: string, who = "A") => app(new Request(`http://x/api${path}`, { headers: auth[who] }));
const post = (path: string, body: unknown, who = "A") =>
  app(new Request(`http://x/api${path}`, { method: "POST", headers: { ...auth[who], "content-type": "application/json" }, body: JSON.stringify(body) }));
const code = async (r: Response) => ((await r.json()) as J).error?.code;

before(async () => {
  if (skip) return;
  db = await freshDatabase("social_api");
  sql = db.sql;
  const text = fixtureExport();
  await loadExport(sql, parseExport(text), text, "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  await curateRegion(sql, "test", [{ zone_id: "z", region: "test", name: "Sultanahmet", state: "open", opened_at: "2026-12-14", target_share: 0.49, mahalle_keys: ["SULTANAHMET"] }], new Map(), economy);
  for (const u of [A, B, G]) await sql`insert into auth.users (id) values (${u})`;
  key = await makeKey("ES256", "k");
  app = createApp({ config, keys: staticResolver([key]), db: sql, now: () => NOW });
  auth.A = { authorization: `Bearer ${await signToken(key, claims({ sub: A, is_anonymous: false }))}` };
  auth.B = { authorization: `Bearer ${await signToken(key, claims({ sub: B, is_anonymous: false }))}` };
  auth.G = { authorization: `Bearer ${await signToken(key, claims({ sub: G, is_anonymous: true }))}` };
  for (const w of ["A", "B", "G"]) await get("/v1/me", w);
  const rows = await sql`select c.property_id::text as property_id, pp.price from game.property_curation c
    join game.property_prices pp using (property_id, run_id) where c.listing = 'for_sale' order by pp.price limit 1`;
  pid = rows[0].property_id;
  price = Number(rows[0].price);
  assert.equal((await post(`/v1/properties/${pid}/purchase`, { expected_price: price, idempotency_key: k() })).status, 200);
});
after(async () => { if (!skip) await db.drop(); });

test("profile: guest name first, then a chosen name; bad and taken names", { skip }, async () => {
  const p0 = await (await get("/v1/me/profile")).json() as J;
  assert.equal(p0.display_name, null);
  assert.match(p0.name, /^Misafir \d{4}$/);
  assert.equal(p0.linked, true);
  assert.equal(p0.buildings, 1);
  assert.equal(p0.level, 1 + Math.floor(Math.sqrt(price / 100 / 50)));
  assert.equal(await code(await post("/v1/me/profile", { display_name: "x" })), "bad_name");
  assert.equal(await code(await post("/v1/me/profile", { display_name: "Burger King" })), "brand_name");
  const p1 = await (await post("/v1/me/profile", { display_name: "  Kaan  " })).json() as J;
  assert.equal(p1.name, "Kaan");
  assert.equal(await code(await post("/v1/me/profile", { display_name: "KAAN" }, "B")), "name_taken");
  assert.equal((await post("/v1/me/profile", { display_name: "Ayşe" }, "B")).status, 200);
  const pub = await (await get(`/v1/players/${A}`, "B")).json() as J;
  assert.equal(pub.name, "Kaan");
});

test("visit: public card, like with tip, guests cannot like without a name", { skip }, async () => {
  const card = await (await get(`/v1/properties/${pid}/public`, "B")).json() as J;
  assert.equal(card.owner.name, "Kaan");
  assert.equal(card.owner.is_me, false);
  assert.equal(card.likes, 0);
  assert.deepEqual(card.offer_bounds, { min: Math.ceil(price / 2), max: price * 10 });
  assert.equal(await code(await post(`/v1/properties/${pid}/like`, {}, "G")), "needs_name");
  assert.equal(await code(await post(`/v1/properties/${pid}/like`, {}, "A")), "own_building");
  const l = await (await post(`/v1/properties/${pid}/like`, {}, "B")).json() as J;
  assert.equal(l.likes, 1);
  assert.ok(l.tip >= 1);
  assert.equal(((await (await get(`/v1/properties/${pid}/public`, "B")).json()) as J).liked_today, true);
});

test("offer → incoming list → accept moves the building; guests need a linked account", { skip }, async () => {
  await post("/v1/me/profile", { display_name: "Misafir Oyuncu" }, "G");
  assert.equal(await code(await post(`/v1/properties/${pid}/offers`, { amount: price, idempotency_key: k() }, "G")), "needs_link");
  assert.equal(await code(await post(`/v1/properties/${pid}/offers`, { amount: 1, idempotency_key: k() }, "B")), "bad_amount");
  const o = await post(`/v1/properties/${pid}/offers`, { amount: price, idempotency_key: k() }, "B");
  assert.equal(o.status, 200);
  const offer = await o.json() as J;
  const mine = await (await get("/v1/me/offers")).json() as J;
  assert.equal(mine.incoming.length, 1);
  assert.equal(mine.incoming[0].buyer.name, "Ayşe");
  assert.equal(((await (await get("/v1/me/offers", "B")).json()) as J).outgoing[0].status, "open");
  assert.equal(await code(await post(`/v1/offers/${offer.offer_id}/accept`, { idempotency_key: k() }, "B")), "not_found");
  const acc = await post(`/v1/offers/${offer.offer_id}/accept`, { idempotency_key: k() });
  assert.equal(acc.status, 200);
  const card = await (await get(`/v1/properties/${pid}/public`)).json() as J;
  assert.equal(card.owner.name, "Ayşe");
});

test("market: list, see it, buy it back; listing closed after", { skip }, async () => {
  const l = await post(`/v1/me/properties/${pid}/listing`, { price: price + 1 }, "B");
  assert.equal(l.status, 200);
  const m = await (await get("/v1/market?sort=price")).json() as J;
  assert.equal(m.listings.length, 1);
  assert.equal(m.listings[0].seller.name, "Ayşe");
  assert.ok(Array.isArray(m.city));
  const lid = m.listings[0].listing_id;
  assert.equal(await code(await post(`/v1/market/${lid}/buy`, { expected_price: price, idempotency_key: k() })), "price_changed");
  assert.equal((await post(`/v1/market/${lid}/buy`, { expected_price: price + 1, idempotency_key: k() })).status, 200);
  assert.equal(((await (await get(`/v1/properties/${pid}/public`)).json()) as J).owner.is_me, true);
  assert.equal(await code(await post(`/v1/market/${lid}/buy`, { expected_price: price + 1, idempotency_key: k() }, "B")), "listing_closed");
  assert.equal(((await (await get("/v1/market")).json()) as J).listings.length, 0);
});

test("chat and reports; unknown channel 404", { skip }, async () => {
  assert.equal((await get("/v1/chat/kanal_yok")).status, 404);
  assert.equal((await post("/v1/chat/genel", { body: "  Merhaba   amk " })).status, 200);
  const c = await (await get("/v1/chat/genel?after=0", "B")).json() as J;
  assert.equal(c.messages.length, 1);
  assert.equal(c.messages[0].body, "Merhaba ***");
  assert.equal(c.messages[0].user.name, "Kaan");
  assert.equal(await code(await post("/v1/chat/genel", { body: "tekrar" })), "chat_slow");
  assert.equal((await post("/v1/reports", { kind: "chat", target: String(c.messages[0].id), reason: "küfür" }, "B")).status, 200);
  const after = await (await get(`/v1/chat/genel?after=${c.messages[0].id}`)).json() as J;
  assert.equal(after.messages.length, 0);
  // §22.3: a building can be reported (real owner asks for removal); unknown kinds are refused.
  assert.equal((await post("/v1/reports", { kind: "property", target: "00000000-0000-0000-0000-000000000001", reason: "gercek_sahip" }, "B")).status, 200);
  assert.equal((await post("/v1/reports", { kind: "bina", target: "x" }, "B")).status, 400);
});

test("leaderboard by worth and level, own rank", { skip }, async () => {
  const w = await (await get("/v1/leaderboard?kind=worth", "B")).json() as J;
  assert.ok(w.top.length >= 2);
  assert.ok(w.top[0].worth >= w.top[1].worth);
  assert.equal(typeof w.me.rank, "number");
  const l = await (await get("/v1/leaderboard?kind=level")).json() as J;
  assert.equal(l.kind, "level");
  assert.equal((await get("/v1/leaderboard?kind=x")).status, 400);
  assert.equal(healthy(await ledgerCheck(sql, 20)), true);
});
