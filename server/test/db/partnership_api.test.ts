/** Phase 8 API (ROADMAP 8.5): the partnership routes of §21.8 against a real PostGIS. */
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
import { retryDeadlock } from "../../src/db/partnership.ts";
import { claims, makeKey, NOW, signToken, staticResolver } from "../helpers.ts";
import { fixtureExport } from "./fixture.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const A = "00000000-0000-4000-8000-0000000000a1";   // manager
const B = "00000000-0000-4000-8000-0000000000b1";   // partner
const C = "00000000-0000-4000-8000-0000000000c1";   // invitee
const G = "00000000-0000-4000-8000-0000000000d1";   // anonymous guest

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let app: (r: Request) => Promise<Response>;
const auth: Record<string, Record<string, string>> = {};
let pid = "";
let n = 0;
const k = () => `part-key-${++n}-${Date.now()}`;
type J = Record<string, any>;
const get = (path: string, who = "A") => app(new Request(`http://x/api${path}`, { headers: auth[who] }));
const post = (path: string, body: unknown, who = "A") =>
  app(new Request(`http://x/api${path}`, { method: "POST", headers: { ...auth[who], "content-type": "application/json" }, body: JSON.stringify(body) }));
const code = async (r: Response) => ((await r.json()) as J).error?.code;

before(async () => {
  if (skip) return;
  db = await freshDatabase("partnership_api");
  sql = db.sql;
  const text = fixtureExport();
  await loadExport(sql, parseExport(text), text, "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  await curateRegion(sql, "test", [{ zone_id: "z", region: "test", name: "Sultanahmet", state: "open", opened_at: "2026-12-14", target_share: 0.49, mahalle_keys: ["SULTANAHMET"] }], new Map(), economy);
  for (const u of [A, B, C, G]) await sql`insert into auth.users (id) values (${u})`;
  const key = await makeKey("ES256", "k");
  app = createApp({ config, keys: staticResolver([key]), db: sql, now: () => NOW });
  for (const [w, id, anon] of [["A", A, false], ["B", B, false], ["C", C, false], ["G", G, true]] as const) {
    auth[w] = { authorization: `Bearer ${await signToken(key, claims({ sub: id, is_anonymous: anon }))}` };
    await get("/v1/me", w);
  }
  for (const [w, name] of [["A", "Yönetici"], ["B", "Ortak Bir"], ["C", "Davetli"]]) {
    assert.equal((await post("/v1/me/profile", { display_name: name }, w)).status, 200);
  }
  const rows = await sql`select c.property_id::text as property_id, pp.price from game.property_curation c
    join game.property_prices pp using (property_id, run_id) where c.listing = 'for_sale' order by pp.price limit 1`;
  pid = rows[0].property_id;
  assert.equal((await post(`/v1/properties/${pid}/purchase`, { expected_price: Number(rows[0].price), idempotency_key: k() })).status, 200);
});
after(async () => { if (!skip) await db.drop(); });

test("partners card of a building without partners", { skip }, async () => {
  const r = await get(`/v1/properties/${pid}/partners`, "B");
  assert.equal(r.status, 200);
  const c = await r.json() as J;
  assert.equal(c.units, 10);
  assert.equal(c.manager.user_id, A);
  assert.equal(c.manager.units, 10);
  assert.equal(c.manager.is_me, false);
  assert.deepEqual(c.partners, []);
  assert.ok(c.unit_value > 0 && c.unit_price.min <= c.unit_value && c.unit_price.max >= c.unit_value);
  assert.equal((await get(`/v1/properties/00000000-0000-4000-8000-000000000000/partners`)).status, 404);
});

test("list publicly, buy through Pazar, collect as a partner, buy out", { skip }, async () => {
  const card = await (await get(`/v1/properties/${pid}/partners`)).json() as J;
  const uv = card.unit_value as number;
  assert.equal(await code(await post(`/v1/me/properties/${pid}/shares`, { units: 2, unit_price: uv }, "G")), "needs_name");
  assert.equal(await code(await post(`/v1/me/properties/${pid}/shares`, { units: 6, unit_price: uv })), "bad_units");
  assert.equal(await code(await post(`/v1/me/properties/${pid}/shares`, { units: 2, unit_price: card.unit_price.max + 1 })), "bad_amount");
  const l = await post(`/v1/me/properties/${pid}/shares`, { units: 2, unit_price: uv });
  assert.equal(l.status, 200);
  const listing = await l.json() as J;
  assert.equal(listing.price, 2 * uv);
  const market = await (await get("/v1/market?kind=shares", "B")).json() as J;
  assert.equal(market.kind, "shares");
  const row = market.listings.find((x: J) => x.listing_id === listing.listing_id);
  assert.ok(row && row.units === 2 && row.seller.name === "Yönetici" && row.income_per_hour > 0 && row.payback_days > 0);
  assert.equal(await code(await post(`/v1/share-listings/${listing.listing_id}/buy`, { expected_price: 2 * uv, idempotency_key: k() })), "own_listing");
  const b = await post(`/v1/share-listings/${listing.listing_id}/buy`, { expected_price: 2 * uv, idempotency_key: k() }, "B");
  assert.equal(b.status, 200);
  const bought = await b.json() as J;
  assert.equal(bought.units, 2);
  assert.equal(typeof bought.wallet.balance, "number");
  // Whole-building trades are refused now.
  const offer = await post(`/v1/properties/${pid}/offers`, { amount: 100_000, idempotency_key: k() }, "C");
  assert.equal(offer.status, 409);
  assert.equal(await code(offer), "has_partners");
  // The partner sees it in Ortaklıklarım and in the wallet.
  const mine = await (await get("/v1/me/partnerships", "B")).json() as J;
  assert.equal(mine.partnerships.length, 1);
  assert.equal(mine.partnerships[0].units, 2);
  assert.equal(mine.partnerships[0].manager.name, "Yönetici");
  const w = await (await get("/v1/me/wallet", "B")).json() as J;
  assert.equal(w.partnerships, 1);
  assert.equal(w.income_per_hour, mine.partnerships[0].income_per_hour);
  await sql`update game.ownership set last_collected_at = now() - interval '3 hours' where property_id = ${pid}`;
  const col = await post(`/v1/me/properties/${pid}/collect`, { idempotency_key: k() }, "B");
  assert.equal(col.status, 200);
  const cj = await col.json() as J;
  assert.ok(cj.collected > 0 && cj.paid_out > cj.collected);
  const card2 = await (await get(`/v1/properties/${pid}/partners`)).json() as J;
  assert.equal(card2.manager.units, 8);
  assert.deepEqual(card2.partners.map((p: J) => [p.name, p.units]), [["Ortak Bir", 2]]);
  assert.equal(await code(await post(`/v1/me/properties/${pid}/buyout`, { partner_id: B, expected_price: 1, idempotency_key: k() })), "price_changed");
  const bo = await post(`/v1/me/properties/${pid}/buyout`, { partner_id: B, expected_price: 2 * card2.unit_value, idempotency_key: k() });
  assert.equal(bo.status, 200);
  assert.equal((await bo.json() as J).units, 2);
  assert.equal(await code(await post(`/v1/me/properties/${pid}/buyout`, { partner_id: B, expected_price: 1, idempotency_key: k() })), "not_partner");
});

test("invitations by name: only the invitee sees and buys; decline", { skip }, async () => {
  const uv = ((await (await get(`/v1/properties/${pid}/partners`)).json()) as J).unit_value as number;
  assert.equal((await post(`/v1/me/properties/${pid}/shares`, { units: 1, unit_price: uv, invitee_name: "nobody here" })).status, 404);
  const inv = await (await post(`/v1/me/properties/${pid}/shares`, { units: 1, unit_price: uv, invitee_name: "davetli" })).json() as J;
  assert.equal(inv.invitee_id, C);
  const seenByB = await (await get(`/v1/properties/${pid}/partners`, "B")).json() as J;
  assert.equal(seenByB.listings.length, 0, "a private invitation is hidden from others");
  const mine = await (await get("/v1/me/partnerships", "C")).json() as J;
  assert.equal(mine.invitations.length, 1);
  assert.equal(mine.invitations[0].from.name, "Yönetici");
  const note = await (await get("/v1/me/notifications", "C")).json() as J;
  assert.ok(note.notifications.some((x: J) => x.kind === "share_invite"));
  assert.equal(await code(await post(`/v1/share-listings/${inv.listing_id}/buy`, { expected_price: uv, idempotency_key: k() }, "B")), "not_invited");
  assert.equal((await post(`/v1/share-listings/${inv.listing_id}/decline`, {}, "B")).status, 404);
  const d = await post(`/v1/share-listings/${inv.listing_id}/decline`, {}, "C");
  assert.equal(d.status, 200);
  assert.equal((await d.json() as J).status, "declined");
  assert.equal(await code(await post(`/v1/share-listings/${inv.listing_id}/cancel`, {})), "listing_closed");
  assert.equal((await post(`/v1/share-listings/${inv.listing_id}/nope`, {})).status, 404);
});

test("deadlock retry runs the call once more, other errors pass through", async () => {
  let calls = 0;
  assert.equal(await retryDeadlock(async () => { if (++calls === 1) throw Object.assign(new Error("dl"), { code: "40P01" }); return 7; }), 7);
  assert.equal(calls, 2);
  await assert.rejects(retryDeadlock(async () => { throw Object.assign(new Error("x"), { code: "23505" }); }), /x/);
});

test("ledger healthy after the API calls", { skip }, async () => {
  const r = await ledgerCheck(sql, 20);
  assert.ok(healthy(r), JSON.stringify(r));
});
