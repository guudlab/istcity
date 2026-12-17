/**
 * Phase 8 part 1 (ROADMAP 8.2): shares and the split payout against a real PostGIS.
 * Shares are inserted directly here; listings and buyouts that create them come in 8.3.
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
import { levelCost, openCost } from "../../src/economy/business.ts";
import { splitIncome } from "../../src/economy/partnership.ts";
import { wallet } from "../../src/db/economy.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const cat = economy.businesses!;
const pc = economy.partnership!;
const U1 = "00000000-0000-4000-8000-000000000001";   // manager
const U2 = "00000000-0000-4000-8000-000000000002";   // partner, 2 units
const U3 = "00000000-0000-4000-8000-000000000003";   // partner, 1 unit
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
const key = () => `key-${++k}-${Date.now()}`;
const calm = () => sql`delete from game.rate_counters`;
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);
const balances = async () => Promise.all([U1, U2, U3].map(balance));
const ago = (p: number, hours: number) => sql`update game.ownership set last_collected_at = now() - make_interval(secs => ${hours * 3600}) where property_id = ${P(p)}`;
const rate = async (p: number) => Number((await sql`select income_per_hour from game.ownership where property_id = ${P(p)}`)[0].income_per_hour);
const pending = async (p: number) => Number((await sql`select game.pending_of(income_per_hour, last_collected_at, cap_hours) as e from game.ownership where property_id = ${P(p)}`)[0].e);
const partners = [{ user_id: U2, units: 2 }, { user_id: U3, units: 1 }];
const give = async (u: string, amount: number) => {
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${u}, 'admin', ${key()}, (select max(economy_version) from game.economy_versions)) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + u}, ${amount}), (${t.tx_id}, 'system:admin', ${-amount})`;
    await tx`update game.wallets set balance = balance + ${amount} where user_id = ${u}`;
  });
};

before(async () => {
  if (skip) return;
  db = await freshDatabase("partnership");
  sql = db.sql;
  await seedBusinessWorld(sql, economy);
  await sql`insert into auth.users (id) values (${U3})`;
  await sql`insert into game.players (user_id) values (${U3})`;
  for (const u of [U1, U2, U3]) { await call("grant_starting", u); await give(u, 1_000_000); }
  for (const p of [1, 2, 3]) assert.equal((await call("purchase", U1, P(p), PRICE(p), key())).ok, true);
  assert.equal((await call("open_business", U1, P(1), "kafe", "Sur Kahvesi", openCost(cat, PRICE(1)), key())).ok, true);
  // Building 1: U1 manages 7 units, U2 holds 2, U3 holds 1. Building 2: U1 alone. Building 3: U2 holds 5.
  await sql`insert into game.shares (property_id, user_id, units, paid) values (${P(1)}, ${U2}, 2, 2000), (${P(1)}, ${U3}, 1, 1000), (${P(3)}, ${U2}, 5, 15000)`;
});
after(async () => { if (!skip) await db.drop(); });

test("SQL split matches splitIncome exactly", { skip }, async () => {
  for (const e of [0, 1, 9, 10, 37, 99, 100, 1_001, 12_345, 987_654]) {
    const rows = await sql`select user_id::text as u, amount from game.split(${P(1)}, ${e}::bigint)`;
    const got = new Map(rows.map((r) => [r.u as string, Number(r.amount)]));
    assert.deepEqual(got, splitIncome(pc, e, U1, partners), `earned ${e}`);
  }
  const alone = await sql`select user_id::text as u, amount from game.split(${P(2)}, 4321::bigint)`;
  assert.deepEqual(alone.map((r) => [r.u, Number(r.amount)]), [[U1, 4321]], "no partners: the manager gets it all");
});

test("the cap table is enforced: at most 5 units sold, never to the manager", { skip }, async () => {
  await assert.rejects(sql`update game.shares set units = 5 where property_id = ${P(1)} and user_id = ${U2}`, /cap table/);
  await assert.rejects(sql`insert into game.shares (property_id, user_id, units) values (${P(2)}, ${U1}, 1)`, /manager/);
  await assert.rejects(sql`insert into game.shares (property_id, user_id, units) values (${P(2)}, ${U2}, 6)`, /cap table/);
});

test("a partner's collect collects the whole building and pays everyone their split", { skip }, async () => {
  await calm();
  await ago(1, 3);
  const e = await pending(1);
  assert.ok(e > 0);
  const want = splitIncome(pc, e, U1, partners);
  const before = await balances();
  const r = await call("collect", U3, key(), P(1));
  assert.equal(r.ok, true);
  assert.equal(r.collected, want.get(U3));
  assert.equal(r.paid_out, e);
  const after = await balances();
  assert.deepEqual(after.map((b, i) => b - before[i]), [want.get(U1), want.get(U2), want.get(U3)]);
  assert.equal(await pending(1), 0);
  // The Phase 7 "collect" task counts only the player who tapped.
  const [t] = await sql`select user_id::text as u from game.ledger_tx where tx_id = ${r.tx_id as string}`;
  assert.equal(t.u, U3);
});

test("a partner cannot collect a building they have no share in", { skip }, async () => {
  await calm();
  const r = await call("collect", U3, key(), P(2));
  assert.equal(r.error, "not_owner");
});

test("collect-all covers managed and partnered buildings", { skip }, async () => {
  await calm();
  await ago(1, 2); await ago(2, 2); await ago(3, 2);
  const [e1, e2, e3] = [await pending(1), await pending(2), await pending(3)];
  const before = await balances();
  const r = await call("collect", U2, key());
  assert.equal(r.ok, true);
  const s1 = splitIncome(pc, e1, U1, partners), s3 = splitIncome(pc, e3, U1, [{ user_id: U2, units: 5 }]);
  assert.equal(r.collected, s1.get(U2)! + s3.get(U2)!);
  assert.equal(r.paid_out, e1 + e3, "building 2 has no share of U2's, so it is not collected");
  assert.equal(await pending(2), e2);
  const after = await balances();
  assert.deepEqual(after.map((b, i) => b - before[i]), [s1.get(U1)! + s3.get(U1)!, s1.get(U2)! + s3.get(U2)!, s1.get(U3)!]);
  // The manager's collect-all now gets building 2 alone.
  await calm();
  const m = await call("collect", U1, key());
  assert.equal(m.collected, e2);
});

test("an upgrade settles the old rate with the split", { skip }, async () => {
  await calm();
  await ago(1, 4);
  const e = await pending(1);
  const want = splitIncome(pc, e, U1, partners);
  const cost = levelCost(cat, PRICE(1), 1)!;
  const before = await balances();
  const r = await call("buy_upgrade", U1, P(1), "level", cost, key());
  assert.equal(r.ok, true);
  assert.equal(r.settled, want.get(U1));
  assert.equal(r.balance, before[0] - cost + want.get(U1)!);
  const after = await balances();
  assert.deepEqual(after.map((b, i) => b - before[i]), [want.get(U1)! - cost, want.get(U2), want.get(U3)]);
});

test("parallel collects by the manager and both partners pay once and do not deadlock", { skip }, async () => {
  for (let round = 0; round < 5; round++) {
    await calm();
    await ago(1, 5); await ago(3, 5);
    const total = (await pending(1)) + (await pending(3));
    const before = await balances();
    const rs = await Promise.all([
      call("collect", U1, key()), call("collect", U2, key()), call("collect", U3, key()),
      call("collect", U2, key(), P(1)), call("collect", U1, key(), P(3)),
    ]);
    for (const r of rs) assert.equal(r.ok, true, JSON.stringify(r));
    const paid = rs.reduce((s, r) => s + Number(r.paid_out), 0);
    const after = await balances();
    // Building 2 (U1 alone) may also accrue a little between rounds; count only what was paid out.
    assert.equal(after.reduce((s, b) => s + b, 0) - before.reduce((s, b) => s + b, 0), paid);
    assert.ok(paid >= total && paid <= total + Number(rs[0].paid_out), "each store paid once");
    assert.equal(await pending(1), 0);
  }
});

test("wallet shows the player's own part; net worth uses book value × units", { skip }, async () => {
  await ago(1, 1); await ago(2, 1); await ago(3, 1);
  const w2 = await wallet(sql, U2);
  const r1 = await rate(1), r3 = await rate(3);
  assert.equal(w2.income_per_hour, splitIncome(pc, r1, U1, partners).get(U2)! + splitIncome(pc, r3, U1, [{ user_id: U2, units: 5 }]).get(U2)!);
  assert.equal(w2.pending, splitIncome(pc, await pending(1), U1, partners).get(U2)! + splitIncome(pc, await pending(3), U1, [{ user_id: U2, units: 5 }]).get(U2)!);
  assert.equal(w2.properties, 0);
  assert.equal(w2.partnerships, 2);
  const book1 = Number((await sql`select game.book_value(${P(1)}) as v`)[0].v);
  assert.equal(book1, PRICE(1) + openCost(cat, PRICE(1)) + levelCost(cat, PRICE(1), 1)!);
  const [nw] = await sql`select worth from game.net_worth where user_id = ${U3}`;
  assert.equal(Number(nw.worth), (await balance(U3)) + Math.floor((book1 * 1) / 10));
  const [nm] = await sql`select worth from game.net_worth where user_id = ${U1}`;
  const book3 = PRICE(3);
  assert.equal(Number(nm.worth), (await balance(U1)) + Math.floor((book1 * 7) / 10) + PRICE(2) + Math.floor((book3 * 5) / 10));
});

test("the API role still cannot write shares; ledger stays healthy", { skip }, async () => {
  await assert.rejects(asApi(sql, (tx) => tx`insert into game.shares (property_id, user_id, units) values (${P(2)}, ${U3}, 1)`), /permission denied/);
  await assert.rejects(asApi(sql, (tx) => tx`select game.pay_split(gen_random_uuid(), ${P(1)}, 100, ${U1})`), /permission denied/);
  const r = await ledgerCheck(sql, 20);
  assert.ok(healthy(r), JSON.stringify(r));
});
