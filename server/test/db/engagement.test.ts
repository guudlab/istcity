import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { createApp } from "../../src/app.ts";
import { loadConfig } from "../../src/config.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { seedBusinessWorld } from "./business_fixture.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { bonusReward, pickTasks, taskReward } from "../../src/economy/engagement.ts";
import { claims, makeKey, NOW, signToken, staticResolver } from "../helpers.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const read = (f: string) => JSON.parse(readFileSync(new URL(`../../economy/${f}`, import.meta.url), "utf8"));
const economy = mergeEconomy(read("config.json"), read("businesses.json"), read("engagement.json"));
const eng = economy.engagement!;
const U1 = "00000000-0000-4000-8000-000000000001";
const U2 = "00000000-0000-4000-8000-000000000002";
const U3 = "00000000-0000-4000-8000-000000000003";
const P = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const PRICE = (n: number) => 10_000 * n;

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
type R = { ok: boolean; error?: string; [k: string]: any };
const call = async (fn: string, ...args: unknown[]): Promise<R> => {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  const rows = await asApi(sql, (tx) => tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]));
  return rows[0].r as R;
};
let k = 0;
const key = () => `ekey-${++k}-${Date.now()}`;
const calm = () => sql`delete from game.rate_counters`;
const today = async () => String((await sql`select game.istanbul_today()::text as d`)[0].d);

before(async () => {
  if (skip) return;
  db = await freshDatabase("engagement");
  sql = db.sql;
  await seedBusinessWorld(sql, economy);
  await sql`insert into auth.users (id) values (${U3})`;
  await sql`insert into game.players (user_id) values (${U3})`;
  for (const u of [U1, U2, U3]) await call("grant_starting", u);
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${U2}, 'admin', 'topup', 2) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + U2}, 100000), (${t.tx_id}, 'system:admin', -100000)`;
    await tx`update game.wallets set balance = balance + 100000 where user_id = ${U2}`;
  });
  for (const [u, p] of [[U1, 1], [U1, 2], [U2, 3], [U2, 4], [U2, 5]] as const) {
    assert.equal((await call("purchase", u, P(p), PRICE(p), key())).ok, true);
  }
});
after(async () => { if (!skip) await db.drop(); });

test("claims need the engagement config (economy v4)", { skip }, async () => {
  await sql`update game.economy_versions set config = config - 'engagement'`;
  assert.equal((await call("claim_streak", U1)).error, "economy_unavailable");
  assert.equal((await call("daily_state", U1)).error, "economy_unavailable");
  await sql`update game.economy_versions set config = ${sql.json(economy as never)}`;
});

test("streak: day 1, replay, day 7 after six days, restart after a gap (§20.2)", { skip }, async () => {
  await calm();
  const before = Number((await sql`select balance from game.wallets where user_id = ${U1}`)[0].balance);
  const a = await call("claim_streak", U1);
  assert.equal(a.ok, true);
  assert.deepEqual([a.current, a.calendar_day, a.amount, a.xp], [1, 1, 500, 10]);
  assert.equal(Number((await sql`select balance from game.wallets where user_id = ${U1}`)[0].balance), before + 500);
  const again = await call("claim_streak", U1);
  assert.equal(again.replayed, true);
  assert.equal(again.tx_id, a.tx_id, "same transaction");
  const d = await today();
  await sql`insert into game.streaks (user_id, current, longest, last_day) values (${U2}, 6, 6, ${d}::date - 1)`;
  const b = await call("claim_streak", U2);
  assert.deepEqual([b.current, b.calendar_day, b.amount, b.longest], [7, 7, 5000, 7]);
  await sql`insert into game.streaks (user_id, current, longest, last_day) values (${U3}, 5, 9, ${d}::date - 2)`;
  const s3 = await call("daily_state", U3);
  assert.deepEqual([s3.streak.current, s3.streak.claimed_today, s3.streak.calendar_day], [0, false, 1], "broken streak shows 0");
  const c = await call("claim_streak", U3);
  assert.deepEqual([c.current, c.longest, c.amount], [1, 9, 500]);
  const s1 = await call("daily_state", U1);
  assert.deepEqual([s1.streak.current, s1.streak.claimed_today, s1.streak.calendar_day], [1, true, 1]);
});

test("tasks: first pick wins, progress from today's rows, claims once, bonus after all (§20.3)", { skip }, async () => {
  await calm();
  assert.equal(await call("ensure_daily_tasks", U1, ["collect", "like", "buy"], [3, 3, 1]), 3 as never);
  await call("ensure_daily_tasks", U1, ["chat"], [1]);
  const kinds = (await sql`select kind from game.daily_tasks where user_id = ${U1} order by slot`).map((r) => r.kind);
  assert.deepEqual(kinds, ["collect", "like", "buy"], "second pick ignored");

  let st = await call("daily_state", U1);
  assert.deepEqual(st.tasks.map((t: R) => t.progress), [0, 0, 1], "two purchases today count as one buy task done");
  assert.equal(st.tasks[0].reward, taskReward(eng, 150), "rate 50 + 100 per hour");
  assert.equal(st.bonus.ready, false);
  const nr = await call("claim_task", U1, 1);
  assert.deepEqual([nr.error, nr.progress, nr.target], ["not_ready", 0, 3]);

  for (let i = 0; i < 3; i++) {
    await sql`update game.ownership set last_collected_at = now() - interval '1 hour' where owner_id = ${U1}`;
    assert.equal((await call("collect", U1, key())).ok, true);
  }
  await call("set_profile", U1, "Kaan");
  for (const p of [3, 4]) assert.equal((await call("like_property", U1, P(p))).ok, true);
  assert.equal((await call("claim_task", U1, 2)).error, "not_ready");
  await sql`update game.likes set day = day - 1 where user_id = ${U1}`;
  st = await call("daily_state", U1);
  assert.equal(st.tasks[1].progress, 0, "yesterday's likes do not count");
  await sql`update game.likes set day = day + 1 where user_id = ${U1}`;
  assert.equal((await call("like_property", U1, P(5))).ok, true);

  const claimed: R[] = [];
  for (const slot of [1, 2, 3]) {
    assert.equal((await call("claim_bonus", U1)).error, "not_ready");
    const r = await call("claim_task", U1, slot);
    assert.equal(r.ok, true, JSON.stringify(r));
    assert.equal(r.amount, taskReward(eng, 150));
    claimed.push(r);
  }
  const replay = await call("claim_task", U1, 1);
  assert.deepEqual([replay.replayed, replay.tx_id], [true, claimed[0].tx_id]);
  st = await call("daily_state", U1);
  assert.equal(st.bonus.ready, true);
  const bonus = await call("claim_bonus", U1);
  assert.deepEqual([bonus.ok, bonus.amount, bonus.xp], [true, bonusReward(eng, 150), 40]);
  assert.equal((await call("claim_bonus", U1)).replayed, true);
  st = await call("daily_state", U1);
  assert.deepEqual([st.bonus.ready, st.bonus.claimed, st.tasks.every((t: R) => t.claimed)], [false, true, true]);
  assert.equal((await call("claim_task", U1, 9)).error, "not_found");
});

test("task facts: what a player can do", { skip }, async () => {
  const f = await call("task_facts", U3);
  assert.deepEqual(f as unknown, { buildings: 0, businesses: 0, empty_buildings: 0, max_properties: 20, has_name: false, linked: false });
  assert.deepEqual(pickTasks(eng, U3, await today(), f as never).map((x) => x.id), ["buy"]);
});

test("achievements: progress, tiers once and in order, badges (§20.4)", { skip }, async () => {
  await calm();
  const st = await call("achievements_state", U1);
  const owner = st.achievements.find((a: R) => a.id === "owner");
  assert.deepEqual([owner.progress, owner.claimed, owner.next_target, owner.claimable], [2, 0, 1, true]);
  assert.equal(st.achievements.length, eng.achievements.list.length);
  assert.equal((await call("claim_achievement", U1, "owner", 2)).error, "not_ready", "silver before bronze");
  const a = await call("claim_achievement", U1, "owner", 1);
  assert.deepEqual([a.ok, a.amount, a.xp, a.tier_id], [true, 1000, 25, "bronze"]);
  assert.equal((await call("claim_achievement", U1, "owner", 1)).replayed, true);
  const b = await call("claim_achievement", U1, "owner", 2);
  assert.deepEqual([b.error, b.progress, b.target], ["not_ready", 2, 5]);
  assert.equal((await call("claim_achievement", U1, "nope", 1)).error, "not_found");
  assert.equal((await call("claim_achievement", U1, "owner", 4)).error, "not_found");
  const loved = (await call("achievements_state", U2)).achievements.find((x: R) => x.id === "loved");
  assert.equal(loved.progress, 3, "likes U1 gave to U2's buildings");
  assert.equal((await call("claim_achievement", U2, "loyal", 1)).ok, true, "7-day streak from the streak test");
  assert.deepEqual(await call("badges", U2) as unknown, { count: 1, top: [{ id: "loyal", tier: 1 }] });
  assert.deepEqual(await call("badges", U3) as unknown, { count: 0, top: [] });
  const after = (await call("achievements_state", U1)).achievements.find((x: R) => x.id === "owner");
  assert.deepEqual([after.claimed, after.next_target, after.claimable], [1, 5, false]);
});

test("notifications: likes per building and day, offers, read marks, trimming, dots (§20.5)", { skip }, async () => {
  await calm();
  const likes = await sql`select kind, payload from game.notifications where user_id = ${U2} and kind = 'likes' order by id`;
  assert.equal(likes.length, 3, "one row per liked building");
  await sql`update game.players set linked = true where user_id in (${U1}, ${U2})`;
  await call("set_profile", U2, "Ayşe");
  const o = await call("make_offer", U1, P(3), 20_000, key());
  assert.equal(o.ok, true, JSON.stringify(o));
  const [rec] = await sql`select payload from game.notifications where user_id = ${U2} and kind = 'offer_received'`;
  assert.deepEqual([rec.payload.amount, rec.payload.from], [20_000, U1]);
  assert.equal((await call("close_offer_by", U2, o.offer_id, "reject")).ok, true);
  const [rej] = await sql`select payload from game.notifications where user_id = ${U1} and kind = 'offer_rejected'`;
  assert.equal(rej.payload.offer_id, o.offer_id);
  const o2 = await call("make_offer", U1, P(3), 20_000, key());
  assert.equal((await call("close_offer_by", U1, o2.offer_id, "withdraw")).ok, true);
  assert.equal((await sql`select count(*)::int as n from game.notifications where user_id = ${U1} and kind like 'offer_%'`)[0].n, 1, "own withdrawal makes no row");

  const dots = await call("me_counts", U2);
  assert.equal(dots.unread, 5, "3 likes rows + 2 offers received");
  const top = Number((await sql`select max(id) as m from game.notifications where user_id = ${U2}`)[0].m);
  assert.equal(await call("mark_notifications_read", U2, top) as unknown, 5);
  assert.equal((await call("me_counts", U2)).unread, 0);

  for (let i = 0; i < 105; i++) await sql`select game.notify(${U3}, 'offer_received', '{}'::jsonb)`;
  assert.equal((await sql`select count(*)::int as n from game.notifications where user_id = ${U3}`)[0].n, eng.notifications.keep);
  const d3 = await call("me_counts", U3);
  assert.equal(d3.claimable, 1, "streak claimed today, no tasks; the loyal bronze (longest 9) waits");
  assert.equal(d3.streak.claimed_today, true, "reminder input (7.6)");
  assert.ok(d3.streak.current >= 1);
  assert.equal(d3.next_event_at, null, "no businesses, no event reminder");
});

test("rewards are booked against system:rewards; XP added; ledger healthy", { skip }, async () => {
  const r = await ledgerCheck(sql, 20);
  assert.ok(healthy(r), JSON.stringify(r));
  const [{ s }] = await sql`select coalesce(sum(amount), 0)::bigint as s from game.ledger_postings p join game.ledger_tx t using (tx_id)
    where t.kind in ('streak_reward', 'task_reward', 'achievement_reward') and p.account like 'player:%'`;
  assert.equal(r.system["system:rewards"], -Number(s));
  const [x] = await sql`select xp from game.players where user_id = ${U3}`;
  assert.equal(Number(x.xp), 10, "streak XP only (no spending)");
});

test("API: GET /v1/me/daily picks tasks once; claim routes", { skip }, async () => {
  const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
  const tk = await makeKey("ES256", "k");
  const app = createApp({ config, keys: staticResolver([tk]), db: sql, now: () => NOW });
  const h = { authorization: `Bearer ${await signToken(tk, claims({ sub: U2, is_anonymous: true }))}` };
  const get = (p: string) => app(new Request(`http://x/api${p}`, { headers: h }));
  const post = (p: string) => app(new Request(`http://x/api${p}`, { method: "POST", headers: { ...h, "content-type": "application/json" }, body: "{}" }));
  await calm();
  const d = await (await get("/v1/me/daily")).json() as R;
  assert.equal(d.streak.claimed_today, true, "U2 claimed in the streak test");
  const want = pickTasks(eng, U2, d.day, { buildings: 3, businesses: 0, empty_buildings: 3, max_properties: 20, has_name: false, linked: false }).map((x) => x.id);
  assert.deepEqual(d.tasks.map((t: R) => t.kind), want);
  assert.deepEqual((await (await get("/v1/me/daily")).json() as R).tasks.map((t: R) => t.kind), want, "stable");
  const s = await post("/v1/me/daily/streak");
  assert.equal(s.status, 200);
  assert.equal(((await s.json()) as R).replayed, true);
  const t = await post("/v1/me/daily/tasks/1/claim");
  assert.equal(t.status, 409);
  assert.equal(((await t.json()) as R).error.code, "not_ready");
  assert.equal((await post("/v1/me/daily/tasks/x/claim")).status, 404);
  assert.equal((await post("/v1/me/daily/bonus")).status, 409);
  const ach = await (await get("/v1/me/achievements")).json() as R;
  assert.equal(ach.achievements.find((a: R) => a.id === "loyal").claimed, 1);
  assert.equal((await post("/v1/me/achievements/owner/1/claim")).status, 200, "U2 bought 3 buildings");
  assert.equal((await post("/v1/me/achievements/owner/9/claim")).status, 404);
  const card = await (await get(`/v1/players/${U2}`)).json() as R;
  assert.equal(card.badges.count, 2);
  const me = await (await get("/v1/me")).json() as R;
  assert.equal(typeof me.unread, "number");
  assert.equal(typeof me.claimable, "number");
  assert.equal(me.streak.claimed_today, true);
  assert.ok(me.next_event_at === null || /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(me.next_event_at), me.next_event_at);
  const inbox = await (await get("/v1/me/notifications")).json() as R;
  assert.ok(inbox.notifications.length >= 4);
  const offer = inbox.notifications.find((n: R) => n.kind === "offer_received");
  assert.deepEqual([offer.from, offer.from_name, offer.amount], [U1, "Kaan", 20_000]);
  assert.equal((await get("/v1/me/notifications?before=x")).status, 400);
  const older = await (await get(`/v1/me/notifications?before=${inbox.notifications[0].id}`)).json() as R;
  assert.equal(older.notifications.length, inbox.notifications.length - 1);
  const m = await app(new Request("http://x/api/v1/me/notifications/read", { method: "POST", headers: { ...h, "content-type": "application/json" }, body: JSON.stringify({ up_to: inbox.notifications[0].id }) }));
  assert.equal(((await m.json()) as R).unread, 0);
});
