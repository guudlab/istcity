import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { seedBusinessWorld } from "./business_fixture.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { levelOf, tradeFee } from "../../src/economy/social.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const social = economy.social!;
const U1 = "00000000-0000-4000-8000-000000000001";
const U2 = "00000000-0000-4000-8000-000000000002";
const U3 = "00000000-0000-4000-8000-000000000003";
const P = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PRICE = (n: number) => 10_000 * n;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
type R = { ok: boolean; error?: string; [k: string]: unknown };
const call = async (fn: string, ...args: unknown[]): Promise<R> => {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  const rows = await asApi(sql, (tx) => tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]));
  return rows[0].r as R;
};
let k = 0;
const key = () => `skey-${++k}-${Date.now()}`;
const calm = () => sql`delete from game.rate_counters`;
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);
const owner = async (p: number) => (await sql`select owner_id from game.ownership where property_id = ${P(p)}`)[0]?.owner_id as string;
const give = async (u: string, amount: number) => {
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${u}, 'admin', ${key()}, (select max(economy_version) from game.economy_versions)) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + u}, ${amount}), (${t.tx_id}, 'system:admin', ${-amount})`;
    await tx`update game.wallets set balance = balance + ${amount} where user_id = ${u}`;
  });
};

before(async () => {
  if (skip) return;
  db = await freshDatabase("social");
  sql = db.sql;
  await seedBusinessWorld(sql, economy);
  await sql`insert into auth.users (id) values (${U3})`;
  await sql`insert into game.players (user_id) values (${U3})`;
  for (const u of [U1, U2, U3]) { await call("grant_starting", u); await give(u, 1_000_000); }
  assert.equal((await call("purchase", U1, P(1), PRICE(1), key())).ok, true);
  assert.equal((await call("purchase", U1, P(2), PRICE(2), key())).ok, true);
  assert.equal((await call("purchase", U2, P(3), PRICE(3), key())).ok, true);
});
after(async () => { if (!skip) await db.drop(); });

test("display names: rules, uniqueness, first name free, cooldown after (§18.1)", { skip }, async () => {
  assert.equal((await call("set_profile", U1, "ab")).error, "bad_name");
  assert.equal((await call("set_profile", U1, "Kaan<script>")).error, "bad_name");
  assert.equal((await call("set_profile", U1, "Kaan")).ok, true);
  assert.equal((await call("set_profile", U2, "kaan")).error, "name_taken", "case-insensitive");
  assert.equal((await call("set_profile", U2, "Ayşe")).ok, true);
  assert.equal((await call("set_profile", U1, "Kaan")).ok, true, "same name is a no-op");
  assert.equal((await call("set_profile", U1, "Kaan2")).ok, true, "first change after the first name");
  assert.equal((await call("set_profile", U1, "Kaan3")).error, "name_cooldown");
  await sql`update game.players set name_changed_at = null where user_id = ${U1}`;
  assert.equal((await call("set_profile", U1, "Kaan")).ok, true);
});

test("XP comes from spending and events; level formula matches (§18.2)", { skip }, async () => {
  const [p] = await sql`select xp, game.level_of(xp) as level from game.players where user_id = ${U1}`;
  assert.equal(Number(p.xp), (PRICE(1) + PRICE(2)) / 100);
  assert.equal(p.level, levelOf(Number(p.xp)));
  for (const xp of [0, 49, 50, 199, 200, 800, 4050, 18050]) {
    const [r] = await sql`select game.level_of(${xp}::bigint) as l`;
    assert.equal(r.l, levelOf(xp), `xp ${xp}`);
  }
  const [w] = await sql`select worth, buildings from game.net_worth where user_id = ${U1}`;
  assert.equal(Number(w.worth), await balance(U1) + PRICE(1) + PRICE(2));
  assert.equal(w.buildings, 2);
});

test("likes: once a day, not your own, owner tip capped (§18.3)", { skip }, async () => {
  assert.equal((await call("like_property", U3, P(1))).error, "needs_name");
  await call("set_profile", U3, "Mehmet");
  assert.equal((await call("like_property", U1, P(1))).error, "own_building");
  const before = await balance(U1);
  const r = await call("like_property", U3, P(1));
  assert.equal(r.ok, true);
  assert.equal(r.tip, 1, "1 % of 50/h rounds to 1");
  assert.equal(await balance(U1), before + 1);
  const again = await call("like_property", U3, P(1));
  assert.equal(again.replayed, true);
  assert.equal(await balance(U1), before + 1, "no second tip the same day");
  await sql`update game.likes set tip = 1 where false`;
  // cap: pretend the owner already got the day's tips
  await sql`insert into game.likes (property_id, user_id, owner_id, day, tip)
    select ${P(2)}, ${U2}, ${U1}, (now() at time zone 'Europe/Istanbul')::date - 0, 1 where false`;
  const day = (await sql`select (now() at time zone 'Europe/Istanbul')::date as d`)[0].d;
  for (let i = 0; i < social.tips_per_owner_day; i++) {
    const u = `00000000-0000-4000-9000-${String(i).padStart(12, "0")}`;
    await sql`insert into auth.users (id) values (${u})`;
    await sql`insert into game.players (user_id) values (${u})`;
    await sql`insert into game.likes (property_id, user_id, owner_id, day, tip) values (${P(2)}, ${u}, ${U1}, ${day}, 1)`;
  }
  const capped = await call("like_property", U2, P(2));
  assert.equal(capped.ok, true);
  assert.equal(capped.tip, 0, "over the daily tip cap the like still counts");
});

test("offers: gate, bounds, escrow, accept moves the building with its business (§18.4)", { skip }, async () => {
  await calm();
  assert.equal((await call("make_offer", U2, P(1), PRICE(1), key())).error, "needs_link");
  await sql`update game.players set linked = true where user_id in (${U1}, ${U2}, ${U3})`;
  assert.equal((await call("make_offer", U2, P(1), PRICE(1) / 2 - 1, key())).error, "bad_amount");
  assert.equal((await call("make_offer", U1, P(1), PRICE(1), key())).error, "own_building");
  assert.equal((await call("open_business", U1, P(1), "kafe", "Sur Kahvesi", 1000, key())).ok, true);
  const b2 = await balance(U2);
  const kk = key();
  const o = await call("make_offer", U2, P(1), 15_000, kk);
  assert.equal(o.ok, true, JSON.stringify(o));
  assert.equal((await call("make_offer", U2, P(1), 15_000, kk)).replayed, true, "same key replays");
  assert.equal(await balance(U2), b2 - 15_000, "escrowed once");
  assert.equal((await call("make_offer", U2, P(1), 16_000, key())).error, "offer_exists");
  const o3 = await call("make_offer", U3, P(1), 12_000, key());
  assert.equal(o3.ok, true);
  const b3 = await balance(U3);
  await sql`update game.ownership set last_collected_at = now() - interval '1 hour' where property_id = ${P(1)}`;
  const rate = Number((await sql`select income_per_hour from game.ownership where property_id = ${P(1)}`)[0].income_per_hour);
  const b1 = await balance(U1);
  const acc = await call("accept_offer", U1, o.offer_id, key());
  assert.equal(acc.ok, true, JSON.stringify(acc));
  assert.equal(acc.fee, tradeFee(social, 15_000));
  assert.equal(acc.settled, rate, "one hour of income paid to the seller first");
  assert.equal(await balance(U1), b1 + 15_000 - Number(acc.fee) + rate);
  assert.equal(acc.balance, await balance(U1));
  assert.equal(await owner(1), U2);
  const [biz] = await sql`select owner_id, name from game.businesses where property_id = ${P(1)}`;
  assert.equal(biz.owner_id, U2, "the business moves with the building");
  assert.equal(await balance(U3), b3 + 12_000, "the other offer is refunded");
  const [st] = await sql`select status from game.offers where offer_id = ${o3.offer_id}`;
  assert.equal(st.status, "superseded");
  assert.equal((await call("accept_offer", U1, o.offer_id, key())).error, "offer_closed", "accepted once");
});

test("offers: reject and withdraw refund; expired offers refund lazily", { skip }, async () => {
  await calm();
  const b3 = await balance(U3);
  const o = await call("make_offer", U3, P(2), 20_000, key());
  assert.equal(o.ok, true);
  assert.equal((await call("close_offer_by", U3, o.offer_id, "reject")).error, "not_found", "only the owner rejects");
  assert.equal((await call("close_offer_by", U1, o.offer_id, "reject")).ok, true);
  assert.equal(await balance(U3), b3);
  assert.equal((await call("close_offer_by", U1, o.offer_id, "reject")).error, "offer_closed");
  const w = await call("make_offer", U3, P(2), 20_000, key());
  assert.equal((await call("close_offer_by", U3, w.offer_id, "withdraw")).ok, true);
  assert.equal(await balance(U3), b3);
  const e = await call("make_offer", U3, P(2), 20_000, key());
  await sql`update game.offers set expires_at = now() - interval '1 second' where offer_id = ${e.offer_id}`;
  assert.equal((await call("accept_offer", U1, e.offer_id, key())).error, "offer_closed");
  assert.equal(await balance(U3), b3);
});

test("market: list within bounds, buy settles like an offer, listing closes (§18.5)", { skip }, async () => {
  await calm();
  assert.equal((await call("set_listing", U2, P(2), 30_000)).error, "not_owner");
  assert.equal((await call("set_listing", U1, P(2), 1)).error, "bad_amount");
  const l = await call("set_listing", U1, P(2), 30_000);
  assert.equal(l.ok, true);
  const lid = (l.listing as { listing_id: string }).listing_id;
  assert.equal((await call("set_listing", U1, P(2), 31_000)).ok, true, "price change keeps the listing");
  assert.equal((await call("buy_listing", U3, lid, 30_000, key())).error, "price_changed");
  assert.equal((await call("buy_listing", U1, lid, 31_000, key())).error, "own_building");
  const b1 = await balance(U1);
  const b3 = await balance(U3);
  const r = await call("buy_listing", U3, lid, 31_000, key());
  assert.equal(r.ok, true, JSON.stringify(r));
  assert.equal(await owner(2), U3);
  assert.equal(await balance(U3), b3 - 31_000);
  assert.ok(await balance(U1) >= b1 + 31_000 - tradeFee(social, 31_000));
  assert.equal((await call("buy_listing", U2, lid, 31_000, key())).error, "listing_closed");
  const [fees] = await sql`select sum(amount)::bigint as s from game.ledger_postings where account = 'system:fees'`;
  assert.equal(Number(fees.s), tradeFee(social, 15_000) + tradeFee(social, 31_000));
});

test("chat: name needed, slow mode, trimming, reports hide (§18.6)", { skip }, async () => {
  const anon = "00000000-0000-4000-9000-000000000000";
  assert.equal((await call("post_chat", anon, "genel", "selam")).error, "needs_name");
  const m = await call("post_chat", U1, "genel", "Merhaba Sultanahmet");
  assert.equal(m.ok, true);
  assert.equal((await call("post_chat", U1, "genel", "tekrar")).error, "chat_slow");
  await sql`update game.chat_messages set created_at = created_at - interval '1 minute'`;
  assert.equal((await call("post_chat", U1, "genel", "tekrar")).ok, true);
  for (const u of [U2, U3, `00000000-0000-4000-9000-000000000001`]) {
    assert.equal((await call("report", u, "chat", String(m.id), "spam")).ok, true);
  }
  const [h] = await sql`select hidden from game.chat_messages where id = ${m.id as number}`;
  assert.equal(h.hidden, true);
  await sql`insert into game.chat_messages (channel, user_id, body, created_at)
    select 'sultanahmet', ${U2}, 'm' || n, now() - interval '1 hour' from generate_series(1, 205) n`;
  await sql`update game.chat_messages set created_at = now() - interval '1 hour' where user_id = ${U3}`;
  assert.equal((await call("post_chat", U3, "sultanahmet", "son")).ok, true);
  const [c] = await sql`select count(*)::int as n from game.chat_messages where channel = 'sultanahmet'`;
  assert.equal(c.n, social.chat_keep);
});

test("ledger stays healthy; escrow equals open offers", { skip }, async () => {
  await calm();
  await call("make_offer", U2, P(3 - 1), 20_000, key());   // U2 offers on U3's building 2
  const r = await ledgerCheck(sql, 20);
  assert.equal(healthy(r), true, JSON.stringify(r));
  assert.equal(r.escrow_drift, 0);
  await assert.rejects(asApi(sql, (tx) => tx`update game.offers set amount = 1`));
  await assert.rejects(asApi(sql, (tx) => tx`insert into game.chat_messages (channel, user_id, body) values ('genel', ${U1}, 'x')`));
});
