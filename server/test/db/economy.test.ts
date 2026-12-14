import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const cfg = JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8"));
const U1 = "00000000-0000-4000-8000-000000000001";
const U2 = "00000000-0000-4000-8000-000000000002";
const U3 = "00000000-0000-4000-8000-000000000003";
const P = (n: number) => `10000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let runId: number;

type R = { ok: boolean; error?: string; [k: string]: unknown };
const call = async (fn: "grant_starting" | "purchase" | "collect", ...args: unknown[]): Promise<R> => {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  const rows = await asApi(sql, (tx) => tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]));
  return rows[0].r as R;
};
const buy = (u: string, p: number, price: number, key = `buy-${u}-${p}-${Math.random()}`) => call("purchase", u, P(p), price, key);
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);

/** 30 properties: 1–25 for sale at 1 000 × n Akçe (income 10 × n per hour), 26 not for sale, 27 in a closed zone, 28 retired, 29 for sale without a price. */
before(async () => {
  if (skip) return;
  db = await freshDatabase("economy");
  sql = db.sql;
  const [s] = await sql`insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, is_current)
    values ('test', now(), 't', 'h1', true) returning snapshot_id`;
  const sid = s.snapshot_id;
  const sq = "extensions.st_multi(extensions.st_geomfromtext('POLYGON((28.97 41.0,28.9701 41.0,28.9701 41.0001,28.97 41.0))', 4326))";
  await sql.unsafe(`insert into game.properties (property_id, region, geom, created_snapshot)
    select ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'test', ${sq}, $1 from generate_series(1, 30) n`, [sid]);
  await sql`update game.properties set retired_snapshot = ${sid}, retired_reason = 'demolished' where property_id = ${P(28)}`;
  await sql`insert into game.zones (zone_id, region, name, mahalle_keys, state, opened_at) values ('open1', 'test', 'O', '{A}', 'open', now()), ('closed1', 'test', 'C', '{B}', 'closed', null)`;
  [{ run_id: runId }] = await sql`insert into game.curation_runs (snapshot_id, rules_hash) values (${sid}, 'r') returning run_id`;
  await sql.unsafe(`insert into game.property_curation (property_id, run_id, zone_id, listing, reason)
    select ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1,
      case when n = 27 then 'closed1' else 'open1' end,
      case when n = 26 then 'not_for_sale' when n = 27 then 'zone_closed' else 'for_sale' end, 'x'
    from generate_series(1, 30) n`, [runId]);
  await sql`insert into game.economy_versions (economy_version, config) values (1, ${sql.json(cfg)})`;
  await sql.unsafe(`insert into game.property_prices (property_id, run_id, price, income_per_hour, economy_version)
    select ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 1000 * n, 10 * n, 1
    from generate_series(1, 30) n where n <> 29`, [runId]);
  for (const u of [U1, U2, U3]) {
    await sql`insert into auth.users (id) values (${u})`;
    await sql`insert into game.players (user_id) values (${u})`;
  }
});
after(async () => { if (!skip) await db.drop(); });

test("starting grant: once per player, through the ledger", { skip }, async () => {
  assert.deepEqual(await call("grant_starting", U1), { ok: true, granted: true, balance: 50_000 });
  assert.deepEqual(await call("grant_starting", U1), { ok: true, granted: false, balance: 50_000 });
  const [a, b] = await Promise.all([call("grant_starting", U2), call("grant_starting", U2)]);
  assert.equal([a, b].filter((r) => r.granted).length, 1, "concurrent first calls grant once");
  assert.equal(await balance(U2), 50_000);
  await call("grant_starting", U3);
  assert.equal((await call("grant_starting", "00000000-0000-4000-8000-000000000099")).error, "no_player");
});

test("purchase: happy path writes ownership, ledger, wallet and event", { skip }, async () => {
  const r = await call("purchase", U1, P(5), 5000, "k-p5");
  assert.equal(r.ok, true);
  assert.equal(r.price, 5000);
  assert.equal(r.income_per_hour, 50);
  assert.equal(r.balance, 45_000);
  assert.equal(await balance(U1), 45_000);
  const [o] = await sql`select owner_id::text, price_paid, income_per_hour from game.ownership where property_id = ${P(5)}`;
  assert.deepEqual({ ...o, price_paid: Number(o.price_paid), income_per_hour: Number(o.income_per_hour) }, { owner_id: U1, price_paid: 5000, income_per_hour: 50 });
  const ev = await sql`select event from game.ownership_events where property_id = ${P(5)}`;
  assert.deepEqual(ev.map((e) => e.event), ["acquired"]);
  // The same key again replays the stored result and charges nothing.
  const again = await call("purchase", U1, P(5), 5000, "k-p5");
  assert.equal(again.replayed, true);
  assert.equal(again.tx_id, r.tx_id);
  assert.equal(await balance(U1), 45_000);
  // The same key for another property is a conflict.
  assert.equal((await call("purchase", U1, P(6), 6000, "k-p5")).error, "idempotency_conflict");
});

test("purchase errors: price_changed, not_for_sale, not_found, already_owned, insufficient_funds, no_wallet, bad key", { skip }, async () => {
  assert.deepEqual(await buy(U1, 7, 6999), { ok: false, error: "price_changed", price: 7000 });
  for (const p of [26, 27, 28, 29]) assert.equal((await buy(U1, p, 1000 * p)).error, "not_for_sale", `property ${p}`);
  assert.equal((await call("purchase", U1, "20000000-0000-4000-8000-000000000000", 1, "k-nf")).error, "not_found");
  assert.equal((await buy(U2, 5, 5000)).error, "already_owned");
  const U5 = "00000000-0000-4000-8000-000000000005";
  await sql`insert into auth.users (id) values (${U5})`;
  await sql`insert into game.players (user_id) values (${U5})`;
  await call("grant_starting", U5);
  assert.equal((await buy(U5, 25, 25_000)).ok, true);
  assert.equal((await buy(U5, 20, 20_000)).ok, true);
  assert.deepEqual(await buy(U5, 6, 6000), { ok: false, error: "insufficient_funds", price: 6000, balance: 5000 });
  assert.equal((await call("purchase", "00000000-0000-4000-8000-000000000099", P(1), 1000, "k")).error, "no_wallet");
  assert.equal((await call("purchase", U1, P(1), 1000, "")).error, "bad_request");
  assert.equal((await call("purchase", U1, P(1), 1000, "starting_grant")).error, "bad_request");
});

test("two buyers at once: exactly one owner and one charge", { skip }, async () => {
  const before2 = await balance(U2), before3 = await balance(U3);
  const rs = await Promise.all([buy(U2, 10, 10_000), buy(U3, 10, 10_000)]);
  assert.equal(rs.filter((r) => r.ok).length, 1);
  assert.equal(rs.filter((r) => r.error === "already_owned").length, 1);
  assert.equal((before2 - (await balance(U2))) + (before3 - (await balance(U3))), 10_000);
  assert.equal((await sql`select count(*)::int as n from game.ownership where property_id = ${P(10)}`)[0].n, 1);
});

test("the same key sent twice at once charges once", { skip }, async () => {
  const b0 = await balance(U1);
  const rs = await Promise.all([call("purchase", U1, P(3), 3000, "k-dup"), call("purchase", U1, P(3), 3000, "k-dup")]);
  assert.ok(rs.every((r) => r.ok));
  assert.equal(rs.filter((r) => r.replayed).length, 1);
  assert.equal(b0 - (await balance(U1)), 3000);
});

test("collect: pays capped income once and moves last_collected_at", { skip }, async () => {
  // U1 owns 5 (50/h) and 3 (30/h): pretend 3 h and 20 h passed.
  await sql`update game.ownership set last_collected_at = now() - interval '3 hours' where property_id = ${P(5)}`;
  await sql`update game.ownership set last_collected_at = now() - interval '20 hours' where property_id = ${P(3)}`;
  const b0 = await balance(U1);
  const [a, b] = await Promise.all([call("collect", U1, "c1"), call("collect", U1, "c2")]);
  const paid = [a, b].map((r) => Number(r.collected));
  assert.equal(Math.max(...paid), 3 * 50 + 8 * 30, "3 h of property 5 + the 8 h cap of property 3");
  assert.equal(Math.min(...paid), 0, "the second collect finds nothing");
  assert.equal(await balance(U1), b0 + 390);
  const replay = await call("collect", U1, paid[0] > 0 ? "c1" : "c2");
  assert.equal(replay.replayed, true);
  assert.equal(await balance(U1), b0 + 390);
  assert.equal((await call("collect", U1, "k-p5")).error, "idempotency_conflict");
});

test("limit_reached at max_properties_per_player and rate_limited after 30 writes a minute", { skip }, async () => {
  const U4 = "00000000-0000-4000-8000-000000000004";
  await sql`insert into auth.users (id) values (${U4})`;
  await sql`insert into game.players (user_id) values (${U4})`;
  await call("grant_starting", U4);
  // Give U4 20 properties directly (test setup, as the table owner).
  await sql`delete from game.rate_counters`;
  await sql.unsafe(`insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, economy_version) values ('30000000-0000-4000-8000-000000000000', $1, 'admin', 'seed', 1)`, [U4]);
  await sql.unsafe(`insert into game.properties (property_id, region, geom, created_snapshot)
    select ('40000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'test', p.geom, p.created_snapshot from game.properties p, generate_series(1, 20) n where p.property_id = $1`, [P(1)]);
  await sql.unsafe(`insert into game.ownership (property_id, owner_id, price_paid, income_per_hour, purchase_tx)
    select ('40000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 1, 1, '30000000-0000-4000-8000-000000000000' from generate_series(1, 20) n`, [U4]);
  assert.equal((await buy(U4, 1, 1000)).error, "limit_reached");
  for (let i = 0; i < 29; i++) await buy(U4, 1, 1000);
  assert.equal((await buy(U4, 1, 1000)).error, "rate_limited");
  await sql`update game.rate_counters set window_start = now() - interval '2 minutes'`;
  assert.equal((await buy(U4, 1, 1000)).error, "limit_reached", "a new minute starts a new window");
});

test("ledger invariants: every transaction sums to zero, wallets equal their postings", { skip }, async () => {
  const unbalanced = await sql`select tx_id from game.ledger_postings group by tx_id having sum(amount) <> 0`;
  assert.equal(unbalanced.length, 0);
  const drift = await sql`select w.user_id from game.wallets w
    left join (select substr(account, 8)::uuid as user_id, sum(amount) as s from game.ledger_postings where account like 'player:%' group by 1) l using (user_id)
    where w.balance <> coalesce(l.s, 0)`;
  assert.equal(drift.length, 0);
  // An unbalanced transaction is refused at commit, even for the owner.
  await assert.rejects(sql.begin(async (tx) => {
    await tx`insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, economy_version) values ('50000000-0000-4000-8000-000000000000', ${U1}, 'admin', 'bad', 1)`;
    await tx`insert into game.ledger_postings (tx_id, account, amount) values ('50000000-0000-4000-8000-000000000000', ${"player:" + U1}, 5)`;
  }), /does not balance/);
  await assert.rejects(sql`update game.ledger_postings set amount = amount * 2`, /append-only/);
  await assert.rejects(sql`delete from game.ledger_tx`, /append-only/);
});

test("the API role cannot write money tables directly; anon/authenticated reach nothing", { skip }, async () => {
  for (const q of [
    `update game.wallets set balance = 1e9`,
    `insert into game.wallets (user_id, balance) values ('${U3}', 1)`,
    `insert into game.ownership (property_id, owner_id, price_paid, income_per_hour, purchase_tx) values ('${P(1)}', '${U3}', 1, 1, gen_random_uuid())`,
    `delete from game.ownership`,
    `insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values ('${U3}', 'admin', 'x', 1)`,
    `insert into game.economy_versions (economy_version, config) values (2, '{}')`,
    `update game.property_prices set price = 1`,
    `select game.bump_rate('${U3}', 100)`,
  ]) await assert.rejects(asApi(sql, (tx) => tx.unsafe(q)), /permission denied/, q);
  for (const role of ["anon", "authenticated"]) {
    for (const q of ["select * from game.wallets", "select * from game.ledger_postings", `select game.purchase('${U1}', '${P(1)}', 1000, 'x')`, `select game.grant_starting('${U1}')`]) {
      await assert.rejects(sql.begin(async (tx) => { await tx.unsafe(`set local role ${role}`); await tx.unsafe(q); }), /permission denied/, `${role}: ${q}`);
    }
  }
});

test("ledgerCheck reports a healthy ledger after all of the above, and finds drift", { skip }, async () => {
  const r = await ledgerCheck(sql, 20);
  assert.ok(r.transactions > 0);
  assert.equal(healthy(r), true, JSON.stringify(r));
  assert.equal(r.system["system:grants"], -50_000 * 5);
  assert.equal(r.total_balance + Object.values(r.system).reduce((a, b) => a + b, 0), 0, "money is conserved");
  await sql`update game.wallets set balance = balance + 1 where user_id = ${U1}`;
  const bad = await ledgerCheck(sql, 20);
  assert.equal(bad.wallet_drift, 1);
  assert.equal(healthy(bad), false);
  await sql`update game.wallets set balance = balance - 1 where user_id = ${U1}`;
});
