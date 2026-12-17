/**
 * Phase 8 part 2 (ROADMAP 8.3): share listings, invitations, buyout and the has_partners rule,
 * against a real PostGIS.
 */
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { seedBusinessWorld } from "./business_fixture.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { shareFee, unitPriceBounds, unitValue } from "../../src/economy/partnership.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const pc = economy.partnership!;
const U = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
const [U1, U2, U3, U4, U5, U6] = [1, 2, 3, 4, 5, 6].map(U);
const P = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PRICE = (n: number) => 10_000 * n;
const UNIT = (n: number) => unitValue(pc, PRICE(n));   // no business spend in this file

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;

type R = { ok: boolean; error?: string; [k: string]: unknown };
const call = async (fn: string, ...args: unknown[]): Promise<R> => {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  const rows = await asApi(sql, (tx) => tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]));
  return rows[0].r as R;
};
let k = 0;
const key = () => `key-${++k}-${Date.now()}`;
const calm = () => sql`delete from game.rate_counters`;
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);
const units = async (p: number, u: string) => Number((await sql`select game.units_of(${P(p)}, ${u}) as n`)[0].n);
const list = (u: string, p: number, n: number, price: number, invitee: string | null = null) =>
  call("create_share_listing", u, P(p), n, price, invitee);
const buy = (u: string, listing: unknown, expected: number, kk = key()) => call("buy_share_listing", u, listing, expected, kk);
const give = async (u: string, amount: number) => {
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${u}, 'admin', ${key()}, (select max(economy_version) from game.economy_versions)) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + u}, ${amount}), (${t.tx_id}, 'system:admin', ${-amount})`;
    await tx`update game.wallets set balance = balance + ${amount} where user_id = ${u}`;
  });
};

before(async () => {
  if (skip) return;
  db = await freshDatabase("share_trades");
  sql = db.sql;
  await seedBusinessWorld(sql, economy);
  for (const u of [U3, U4, U5, U6]) {
    await sql`insert into auth.users (id) values (${u})`;
    await sql`insert into game.players (user_id) values (${u})`;
  }
  for (const [i, u] of [U1, U2, U3, U4, U5, U6].entries()) {
    await sql`update game.players set display_name = ${"Oyuncu " + (i + 1)}, linked = true where user_id = ${u}`;
    await call("grant_starting", u);
    await give(u, 1_000_000);
  }
  for (const p of [1, 2, 3]) assert.equal((await call("purchase", U1, P(p), PRICE(p), key())).ok, true);
});
after(async () => { if (!skip) await db.drop(); });

test("listing rules: holder only, manager keeps half, price bounds, needs name and link", { skip }, async () => {
  await calm();
  assert.equal((await list(U4, 1, 1, UNIT(1))).error, "not_partner");
  assert.equal((await list(U1, 1, 6, UNIT(1))).error, "bad_units");
  const b = unitPriceBounds(pc, UNIT(1));
  const low = await list(U1, 1, 1, b.min - 1);
  assert.equal(low.error, "bad_amount");
  assert.deepEqual([low.min, low.max, low.unit_value], [b.min, b.max, UNIT(1)]);
  assert.equal((await list(U1, 1, 1, b.max + 1)).error, "bad_amount");
  await sql`update game.players set linked = false where user_id = ${U1}`;
  assert.equal((await list(U1, 1, 1, UNIT(1))).error, "needs_link");
  await sql`update game.players set linked = true where user_id = ${U1}`;
  const a = await list(U1, 1, 3, UNIT(1));
  assert.equal(a.ok, true);
  assert.equal((await list(U1, 1, 3, UNIT(1))).error, "manager_must_keep", "3 listed + 3 more > 5");
  assert.equal((await call("close_share_listing", U2, a.listing_id, "cancel")).error, "not_found");
  assert.equal((await call("close_share_listing", U1, a.listing_id, "cancel")).status, "cancelled");
  assert.equal((await call("close_share_listing", U1, a.listing_id, "cancel")).error, "listing_closed");
});

test("first partner: buying moves units and money, refunds whole-building offers, blocks whole sales", { skip }, async () => {
  await calm();
  // U3 offers for the whole building and U1 lists it whole before anyone has shares.
  const offer = await call("make_offer", U3, P(1), PRICE(1), key());
  assert.equal(offer.ok, true);
  assert.equal((await call("set_listing", U1, P(1), PRICE(1) * 2)).ok, true);
  const u3Before = await balance(U3);
  await sql`update game.ownership set last_collected_at = now() - interval '2 hours' where property_id = ${P(1)}`;
  const l = await list(U1, 1, 2, UNIT(1));
  const price = 2 * UNIT(1);
  const [b1, b2] = [await balance(U1), await balance(U2)];
  assert.equal((await buy(U2, l.listing_id, price - 1)).error, "price_changed");
  const r = await buy(U2, l.listing_id, price);
  assert.equal(r.ok, true, JSON.stringify(r));
  assert.equal(r.fee, shareFee(pc, price));
  assert.equal(r.settled, 0, "the buyer had no part of the income before");
  assert.deepEqual([await units(1, U1), await units(1, U2)], [8, 2]);
  const settled = 2 * 50;   // 2 h of 50/h, all the manager's (old split)
  assert.equal(await balance(U2), b2 - price);
  assert.equal(await balance(U1), b1 + price - shareFee(pc, price) + settled);
  assert.equal((await sql`select status from game.offers where offer_id = ${offer.offer_id as string}`)[0].status, "superseded");
  assert.equal(await balance(U3), u3Before + PRICE(1), "offer refunded");
  assert.equal((await sql`select count(*)::int as n from game.listings where property_id = ${P(1)} and status = 'active'`)[0].n, 0);
  await calm();
  assert.equal((await call("make_offer", U3, P(1), PRICE(1), key())).error, "has_partners");
  assert.equal((await call("set_listing", U1, P(1), PRICE(1))).error, "has_partners");
  assert.equal((await call("set_listing", U1, P(1), null)).ok, true, "unlisting still works");
  const ev = await sql`select user_id::text as u, event, units from game.share_events where property_id = ${P(1)} order by id`;
  assert.deepEqual(ev.map((e) => [e.u, e.event, e.units]), [[U1, "sold", 2], [U2, "bought", 2]]);
});

test("invitations: only the invitee buys; decline closes it", { skip }, async () => {
  await calm();
  const inv = await list(U1, 1, 1, UNIT(1), U3);
  assert.equal(inv.ok, true);
  assert.equal((await buy(U4, inv.listing_id, UNIT(1))).error, "not_invited");
  assert.equal((await call("close_share_listing", U4, inv.listing_id, "decline")).error, "not_found");
  assert.equal((await call("close_share_listing", U3, inv.listing_id, "decline")).status, "declined");
  assert.equal((await buy(U3, inv.listing_id, UNIT(1))).error, "listing_closed");
  const again = await list(U1, 1, 1, UNIT(1), U3);
  assert.equal((await buy(U3, again.listing_id, UNIT(1))).ok, true);
  assert.deepEqual([await units(1, U1), await units(1, U2), await units(1, U3)], [7, 2, 1]);
  assert.equal((await buy(U1, (await list(U1, 1, 1, UNIT(1))).listing_id, UNIT(1))).error, "own_listing");
  await sql`update game.share_listings set status = 'cancelled' where seller_id = ${U1} and status = 'active'`;
});

test("same key twice charges once; two buyers at once: one wins", { skip }, async () => {
  await calm();
  const l = await list(U1, 1, 1, UNIT(1));
  const kk = key();
  const b4 = await balance(U4);
  const [a, b] = await Promise.all([buy(U4, l.listing_id, UNIT(1), kk), buy(U4, l.listing_id, UNIT(1), kk)]);
  assert.equal(a.ok && b.ok, true);
  assert.equal([a, b].filter((x) => x.replayed === true).length, 1);
  assert.equal(await balance(U4), b4 - UNIT(1));
  await calm();
  const l2 = await list(U2, 1, 1, UNIT(1));
  const rs = await Promise.all([buy(U5, l2.listing_id, UNIT(1)), buy(U6, l2.listing_id, UNIT(1))]);
  assert.equal(rs.filter((r) => r.ok).length, 1, JSON.stringify(rs));
  assert.ok(rs.some((r) => r.error === "listing_closed" || r.error === "too_many_partners"));
  assert.equal(await units(1, U1), 6);
});

test("too many partners; a partner's resale bought by the manager returns the units", { skip }, async () => {
  await calm();
  // Building 1 now: U1 6, U2 1, U3 1, U4 1, and U5 or U6 1 = four partners.
  const buyer = (await units(1, U5)) === 1 ? U6 : U5;
  const l = await list(U1, 1, 1, UNIT(1));
  assert.equal((await buy(buyer, l.listing_id, UNIT(1))).error, "too_many_partners");
  await call("close_share_listing", U1, l.listing_id, "cancel");
  const resale = await list(U3, 1, 1, UNIT(1) * 2);
  assert.equal(resale.ok, true);
  const before = await balance(U3);
  assert.equal((await buy(U1, resale.listing_id, UNIT(1) * 2)).ok, true);
  assert.equal(await units(1, U3), 0);
  assert.equal(await units(1, U1), 7);
  assert.ok(await balance(U3) >= before + UNIT(1) * 2 - shareFee(pc, UNIT(1) * 2));
  assert.equal((await list(U3, 1, 1, UNIT(1))).error, "not_partner");
});

test("buyout at unit value; the partner's open listings end", { skip }, async () => {
  await calm();
  const l = await list(U4, 1, 1, UNIT(1));
  assert.equal(l.ok, true);
  assert.equal((await call("buyout_partner", U2, P(1), U4, UNIT(1), key())).error, "not_owner");
  assert.equal((await call("buyout_partner", U1, P(1), U3, UNIT(1), key())).error, "not_partner");
  assert.equal((await call("buyout_partner", U1, P(1), U4, UNIT(1) + 1, key())).error, "price_changed");
  const before = await balance(U4);
  const r = await call("buyout_partner", U1, P(1), U4, UNIT(1), key());
  assert.equal(r.ok, true, JSON.stringify(r));
  assert.equal(await units(1, U4), 0);
  assert.ok(await balance(U4) >= before + UNIT(1) - shareFee(pc, UNIT(1)));
  assert.equal((await sql`select status from game.share_listings where listing_id = ${l.listing_id as string}`)[0].status, "cancelled");
});

test("expired listings close; too many listings refused", { skip }, async () => {
  await calm();
  const a = await list(U1, 2, 1, UNIT(2));
  await sql`update game.share_listings set expires_at = now() - interval '1 second' where listing_id = ${a.listing_id as string}`;
  assert.equal((await buy(U2, a.listing_id, UNIT(2))).status, "expired");
  for (let i = 0; i < 3; i++) assert.equal((await list(U1, 2, 1, UNIT(2))).ok, true);
  assert.equal((await list(U1, 2, 1, UNIT(2))).error, "too_many_listings");
});

test("inbox rows for invitations, sales, declines and buyouts; Ortak achievement", { skip }, async () => {
  const kinds = async (u: string) => (await sql`select kind from game.notifications where user_id = ${u} and kind like 'share_%' order by id`).map((r) => r.kind as string);
  assert.deepEqual(await kinds(U3), ["share_invite", "share_invite", "share_sold"]);
  const u1 = await kinds(U1);
  assert.ok(u1.includes("share_invite_declined") && u1.filter((x) => x === "share_sold").length >= 3, JSON.stringify(u1));
  const [bb] = await sql`select payload from game.notifications where user_id = ${U4} and kind = 'share_bought_back'`;
  assert.equal(Number(bb.payload.amount), UNIT(1));
  assert.equal(bb.payload.from, U1);
  const [inv] = await sql`select payload from game.notifications where user_id = ${U3} and kind = 'share_invite' order by id limit 1`;
  assert.deepEqual([inv.payload.units, Number(inv.payload.amount), inv.payload.from], [1, UNIT(1), U1]);
  const prog = await call("achievement_progress", U2) as unknown as Record<string, number>;
  assert.equal(Number(prog.partner), 2, "bought 2 units, later sold 1");
  assert.ok(Number((await call("achievement_progress", U1) as unknown as Record<string, number>).partner) >= 5, "every listing U1 sold or bought");
});

test("cap table holds and the ledger stays healthy", { skip }, async () => {
  const [s] = await sql`select coalesce(sum(units), 0)::int as sold, count(*)::int as n from game.shares where property_id = ${P(1)}`;
  assert.ok(s.sold <= pc.max_sold_units && s.n <= pc.max_partners);
  await assert.rejects(asApi(sql, (tx) => tx`select game.make_offer_whole(${U3}, ${P(3)}, 1000, 'x')`), /permission denied/);
  const r = await ledgerCheck(sql, 20);
  assert.ok(healthy(r), JSON.stringify(r));
  assert.equal(r.cap_table, 0);
  assert.ok((r.system["system:fees"] ?? 0) > 0);
});
