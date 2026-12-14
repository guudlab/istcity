import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { seedBusinessWorld } from "./business_fixture.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { eventReward, openCost, upgradeCost } from "../../src/economy/business.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const cat = economy.businesses!;
const E = cat.events;
const U1 = "00000000-0000-4000-8000-000000000001";
const U2 = "00000000-0000-4000-8000-000000000002";
const P = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
type R = { ok: boolean; error?: string; [k: string]: unknown };
type Ev = { event_id: string; property_id: string; kind: string; tasks: number; status: string };
const call = async (fn: string, ...args: unknown[]): Promise<R> => {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  const rows = await asApi(sql, (tx) => tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]));
  return rows[0].r as R;
};
let k = 0;
const key = () => `ev-${++k}-${Date.now()}`;
const refresh = async (u: string) => (await asApi(sql, (tx) => tx`select game.refresh_events(${u}) as r`))[0].r as Ev[];
const calm = () => sql`delete from game.rate_counters`;
/** Moves an event's start back by `s` seconds (time travel for the timing rules). */
const startedAgo = (id: string, s: number) => sql`update game.business_events set started_at = now() - make_interval(secs => ${s}) where event_id = ${id}`;
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);
const eventFor = async (u: string, p: number) => (await refresh(u)).find((e) => e.property_id === P(p))!;

before(async () => {
  if (skip) return;
  db = await freshDatabase("events");
  sql = db.sql;
  await seedBusinessWorld(sql, economy);
  for (const u of [U1, U2]) await call("grant_starting", u);
  assert.equal((await call("purchase", U1, P(2), 20_000, key())).ok, true);
  assert.equal((await call("purchase", U1, P(1), 10_000, key())).ok, true);
  assert.equal((await call("open_business", U1, P(2), "kafe", "Sur Kahvesi", openCost(cat, 20_000), key())).ok, true);
  assert.equal((await call("buy_upgrade", U1, P(2), "espresso_makinesi", upgradeCost(cat, 20_000, "kafe", "espresso_makinesi")!, key())).ok, true);
});
after(async () => { if (!skip) await db.drop(); });

test("a new business offers its first event at once; buildings without one never do", { skip }, async () => {
  const evs = await refresh(U1);
  assert.equal(evs.length, 1);
  assert.equal(evs[0].property_id, P(2));
  assert.equal(evs[0].kind, "turist_kafilesi");
  assert.equal(evs[0].status, "offered");
  assert.ok(evs[0].tasks >= E.tasks_min && evs[0].tasks <= E.tasks_max);
  assert.deepEqual(await refresh(U1), evs, "refresh is stable while the event is open");
  assert.deepEqual(await refresh(U2), []);
});

test("start, too fast, then complete pays the reward once", { skip }, async () => {
  const ev = await eventFor(U1, 2);
  assert.equal((await call("start_event", U2, ev.event_id)).error, "not_found");
  const s = await call("start_event", U1, ev.event_id);
  assert.equal(s.ok, true);
  assert.equal(s.min_s, ev.tasks * E.min_s_per_task);
  assert.equal((await call("start_event", U1, ev.event_id)).ok, true, "starting twice is harmless");
  const kk = key();
  assert.equal((await call("complete_event", U1, ev.event_id, kk)).error, "too_fast");
  await startedAgo(ev.event_id, ev.tasks * E.min_s_per_task + 1);
  const before = await balance(U1);
  const [o] = await sql`select income_per_hour from game.ownership where property_id = ${P(2)}`;
  const r = await call("complete_event", U1, ev.event_id, kk);
  assert.equal(r.ok, true, JSON.stringify(r));
  const expected = eventReward(cat, Number(o.income_per_hour), { type: "kafe", level: 1, upgrades: ["espresso_makinesi"] });
  assert.equal(r.reward, expected);
  assert.equal(await balance(U1), before + expected);
  assert.equal((await call("complete_event", U1, ev.event_id, kk)).replayed, true);
  assert.equal(await balance(U1), before + expected, "replay pays nothing");
  assert.equal((await call("complete_event", U1, ev.event_id, key())).error, "event_done");
  const [b] = await sql`select next_event_at > now() + interval '59 minutes' as later, next_event_at < now() + interval '181 minutes' as soon from game.businesses where property_id = ${P(2)}`;
  assert.deepEqual([b.later, b.soon], [true, true], "next event 60–180 min later");
  assert.deepEqual(await refresh(U1), [], "no event until then");
});

test("late completions and stale offers are missed and rescheduled", { skip }, async () => {
  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  let ev = await eventFor(U1, 2);
  await call("start_event", U1, ev.event_id);
  await startedAgo(ev.event_id, E.window_s + E.grace_s + 1);
  assert.equal((await call("complete_event", U1, ev.event_id, key())).error, "event_expired");
  const [m] = await sql`select status from game.business_events where event_id = ${ev.event_id}`;
  assert.equal(m.status, "missed");

  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  ev = await eventFor(U1, 2);
  await sql`update game.business_events set expires_at = now() - interval '1 second' where event_id = ${ev.event_id}`;
  assert.equal((await call("start_event", U1, ev.event_id)).error, "event_expired");

  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  ev = await eventFor(U1, 2);
  await sql`update game.business_events set expires_at = now() - interval '1 second' where event_id = ${ev.event_id}`;
  assert.deepEqual(await refresh(U1), [], "refresh closes the stale offer and schedules the next");
  const [x] = await sql`select status from game.business_events where event_id = ${ev.event_id}`;
  assert.equal(x.status, "missed");
});

test("complete needs a started event", { skip }, async () => {
  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  const ev = await eventFor(U1, 2);
  assert.equal((await call("complete_event", U1, ev.event_id, key())).error, "event_not_ready");
  assert.equal((await call("complete_event", U1, "00000000-0000-4000-8000-0000000000ff", key())).error, "not_found");
});

test("daily limit: rewarded events per Istanbul day", { skip }, async () => {
  await calm();
  // Pretend the limit minus one were already played today.
  const [{ n }] = await sql`select count(*)::int as n from game.business_events where owner_id = ${U1} and status = 'done' and completed_at >= game.istanbul_day_start()`;
  for (let i = n; i < E.daily_limit; i++) {
    await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
    const ev = await eventFor(U1, 2);
    await call("start_event", U1, ev.event_id);
    await startedAgo(ev.event_id, ev.tasks * E.min_s_per_task);
    const r = await call("complete_event", U1, ev.event_id, key());
    assert.equal(r.ok, true, JSON.stringify(r));
  }
  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  const ev = await eventFor(U1, 2);
  await call("start_event", U1, ev.event_id);
  await startedAgo(ev.event_id, ev.tasks * E.min_s_per_task);
  const before = await balance(U1);
  const r = await call("complete_event", U1, ev.event_id, key());
  assert.equal(r.error, "event_limit");
  assert.equal(r.limit, E.daily_limit);
  assert.equal(await balance(U1), before);
});

test("two completions at once pay once", { skip }, async () => {
  await calm();
  await sql`delete from game.business_events where owner_id = ${U1} and status = 'done'`.catch(() => {}); // ledger keeps the money; only the limit resets
  await sql`update game.businesses set next_event_at = now() where property_id = ${P(2)}`;
  const ev = await eventFor(U1, 2);
  await call("start_event", U1, ev.event_id);
  await startedAgo(ev.event_id, ev.tasks * E.min_s_per_task);
  const rs = await Promise.all([call("complete_event", U1, ev.event_id, key()), call("complete_event", U1, ev.event_id, key())]);
  assert.equal(rs.filter((r) => r.ok).length, 1, JSON.stringify(rs));
  assert.equal(rs.filter((r) => r.error === "event_done").length, 1);
});

test("the API role cannot write events; ledger stays healthy", { skip }, async () => {
  await assert.rejects(asApi(sql, (tx) => tx`update game.business_events set status = 'started'`));
  await assert.rejects(asApi(sql, (tx) => tx`insert into game.business_events (property_id, owner_id, kind, tasks, expires_at) values (${P(2)}, ${U1}, 'x', 1, now())`));
  assert.equal(healthy(await ledgerCheck(sql, 20)), true);
});
