import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { Sql } from "../../src/db/client.ts";
import { asApi } from "../../src/db/client.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";
import { healthy, ledgerCheck } from "../../src/economy/check.ts";
import { mergeEconomy } from "../../src/economy/config.ts";
import { businessIncome, capHours, levelCost, openCost, shareCost, upgradeCost, type BusinessState } from "../../src/economy/business.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const economy = mergeEconomy(
  JSON.parse(readFileSync(new URL("../../economy/config.json", import.meta.url), "utf8")),
  JSON.parse(readFileSync(new URL("../../economy/businesses.json", import.meta.url), "utf8")),
);
const cat = economy.businesses!;
const U1 = "00000000-0000-4000-8000-000000000001";
const U2 = "00000000-0000-4000-8000-000000000002";
const P = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
/** Property n: price 10 000 × n (rent 50 × n per hour); 1–6 "other" 100 m², 7 "office", 8 "hotel" 400 m². */
const PRICE = (n: number) => 10_000 * n;
const RENT = (n: number) => 50 * n;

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
const open = (u: string, p: number, type: string, cost = openCost(cat, PRICE(p)), name = "Sur Kahvesi", kk = key()) =>
  call("open_business", u, P(p), type, name, cost, kk);
const upgrade = (u: string, p: number, up: string, cost: number, kk = key()) => call("buy_upgrade", u, P(p), up, cost, kk);
/** Clears the per-minute write counters (this file makes more than 30 writes per player). */
const calm = () => sql`delete from game.rate_counters`;
const balance = async (u: string) => Number((await sql`select balance from game.wallets where user_id = ${u}`)[0].balance);
const own = async (p: number) => (await sql`select income_per_hour, cap_hours, base_income_per_hour, last_collected_at from game.ownership where property_id = ${P(p)}`)[0];
const ago = (p: number, hours: number) => sql`update game.ownership set last_collected_at = now() - make_interval(secs => ${hours * 3600}) where property_id = ${P(p)}`;
const give = async (u: string, amount: number) => {
  const [t] = await sql`insert into game.ledger_tx (user_id, kind, idempotency_key, economy_version) values (${u}, 'admin', ${key()}, 2) returning tx_id`;
  await sql.begin(async (tx) => {
    await tx`insert into game.ledger_postings (tx_id, account, amount) values (${t.tx_id}, ${"player:" + u}, ${amount}), (${t.tx_id}, 'system:admin', ${-amount})`;
    await tx`update game.wallets set balance = balance + ${amount} where user_id = ${u}`;
  });
};

before(async () => {
  if (skip) return;
  db = await freshDatabase("business");
  sql = db.sql;
  const [s] = await sql`insert into map.snapshots (region, osm_timestamp, pipeline_version, content_hash, is_current)
    values ('test', now(), 't', 'h1', true) returning snapshot_id`;
  const sid = s.snapshot_id;
  const sq = "extensions.st_multi(extensions.st_geomfromtext('POLYGON((28.97 41.0,28.9701 41.0,28.9701 41.0001,28.97 41.0))', 4326))";
  const pt = "extensions.st_setsrid(extensions.st_point(28.97, 41.0), 4326)";
  await sql.unsafe(`insert into map.buildings (snapshot_id, building_id, geom, centroid, area_m2, category, use, height_m, eligible, chunk_i, chunk_j)
    select $1, 'w' || n, ${sq}, ${pt}, case when n = 8 then 400 else 100 end,
      case when n = 7 then 'office' when n = 8 then 'hotel' else 'other' end, 'other', 10, true, 0, 0
    from generate_series(1, 8) n`, [sid]);
  await sql.unsafe(`insert into game.properties (property_id, region, geom, created_snapshot)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'test', ${sq}, $1 from generate_series(1, 8) n`, [sid]);
  await sql.unsafe(`insert into game.property_buildings (property_id, snapshot_id, building_id, match)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 'w' || n, 'new' from generate_series(1, 8) n`, [sid]);
  await sql`insert into game.zones (zone_id, region, name, mahalle_keys, state, opened_at) values ('open1', 'test', 'O', '{A}', 'open', now())`;
  const [{ run_id }] = await sql`insert into game.curation_runs (snapshot_id, rules_hash) values (${sid}, 'r') returning run_id`;
  await sql.unsafe(`insert into game.property_curation (property_id, run_id, zone_id, listing, reason)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 'open1', 'for_sale', 'x' from generate_series(1, 8) n`, [run_id]);
  await sql`insert into game.economy_versions (economy_version, config) values (2, ${sql.json(economy as never)})`;
  await sql.unsafe(`insert into game.property_prices (property_id, run_id, price, income_per_hour, economy_version)
    select ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, $1, 10000 * n, 50 * n, 2 from generate_series(1, 8) n`, [run_id]);
  for (const u of [U1, U2]) {
    await sql`insert into auth.users (id) values (${u})`;
    await sql`insert into game.players (user_id) values (${u})`;
    await call("grant_starting", u);
    await give(u, 1_000_000);
  }
  for (const p of [1, 2, 3, 4, 7, 8]) assert.equal((await call("purchase", U1, P(p), PRICE(p), key())).ok, true);
  assert.equal((await call("purchase", U2, P(5), PRICE(5), key())).ok, true);
});
after(async () => { if (!skip) await db.drop(); });

test("SQL share_cost matches shareCost exactly", { skip }, async () => {
  const cases: Array<[number, number]> = [[37_875, 0.4], [21_600, 0.7], [9_995, 0.1], [5, 0.1], [333_000, 1.5], [12_345, 0.05], [99_950, 0.22], [1, 1.5]];
  for (let i = 0; i < 40; i++) cases.push([1 + Math.floor(Math.random() * 400_000), [0.05, 0.06, 0.08, 0.1, 0.12, 0.15, 0.2, 0.22, 0.4, 0.7, 1, 1.5][i % 12]]);
  for (const [p, f] of cases) {
    const [r] = await sql`select game.share_cost(${p}::bigint, ${sql.json(f)}) as c`;
    assert.equal(Number(r.c), shareCost(p, f), `${p} × ${f}`);
  }
});

test("existing ownership keeps its rent as base; purchases fill base_income_per_hour", { skip }, async () => {
  const o = await own(1);
  assert.equal(Number(o.base_income_per_hour), RENT(1));
  assert.equal(Number(o.income_per_hour), RENT(1));
  assert.equal(o.cap_hours, 8);
});

test("opening a business: charges the cost, settles the old rate, recomputes income and cap", { skip }, async () => {
  await ago(2, 3);
  const before = await balance(U1);
  const r = await open(U1, 2, "kafe");
  assert.equal(r.ok, true, JSON.stringify(r));
  const settled = Math.floor((RENT(2) * 3 * 3600) / 3600);
  assert.ok(Math.abs(Number(r.settled) - settled) <= 1, `settled ${r.settled}`);
  const st: BusinessState = { type: "kafe", level: 1, upgrades: [] };
  assert.equal(r.cost, openCost(cat, PRICE(2)));
  assert.equal(r.income_per_hour, businessIncome(cat, RENT(2), st));
  assert.equal(r.cap_hours, capHours(cat, st));
  assert.deepEqual(r.business, { type: "kafe", name: "Sur Kahvesi", level: 1, upgrades: [] });
  assert.equal(await balance(U1), before - openCost(cat, PRICE(2)) + Number(r.settled));
  assert.equal(r.balance, await balance(U1));
  const o = await own(2);
  assert.equal(Number(o.income_per_hour), businessIncome(cat, RENT(2), st));
  assert.ok(Date.now() - new Date(o.last_collected_at).getTime() < 60_000, "store reset");
});

test("open_business refusals", { skip }, async () => {
  assert.equal((await open(U2, 1, "kafe")).error, "not_owner");
  assert.equal((await open(U1, 2, "kafe")).error, "business_exists");
  assert.equal((await open(U1, 7, "kafe")).error, "type_not_allowed");        // office building
  assert.equal((await open(U1, 1, "butik_otel")).error, "type_not_allowed");  // other, 100 m²
  assert.equal((await open(U1, 1, "uzay_ussu")).error, "type_not_allowed");
  assert.equal((await open(U1, 1, "kafe", 1)).error, "price_changed");
  assert.equal((await open(U1, 1, "kafe", openCost(cat, PRICE(1)), "x")).error, "bad_name");
  assert.equal((await open(U1, 1, "kafe", openCost(cat, PRICE(1)), "<b>Kafe</b>")).error, "bad_name");
  assert.equal((await open(U1, 1, "kafe", openCost(cat, PRICE(1)), "Sur Kahvesi", "starting_grant")).error, "bad_request");
  const r = await open(U1, 8, "butik_otel");                                   // hotel, 400 m²
  assert.equal(r.ok, true, JSON.stringify(r));
});

test("same key replays, a different request with that key conflicts", { skip }, async () => {
  const kk = key();
  const a = await open(U1, 3, "lokanta", undefined, "Ocak", kk);
  const before = await balance(U1);
  const b = await open(U1, 3, "lokanta", undefined, "Ocak", kk);
  assert.equal(a.ok, true);
  assert.equal(b.replayed, true);
  assert.equal(b.cost, a.cost);
  assert.equal(await balance(U1), before, "no second charge");
  assert.equal((await open(U1, 4, "lokanta", undefined, "Ocak", kk)).error, "idempotency_conflict");
});

test("levels up to the maximum, each with the catalog cost and income", { skip }, async () => {
  await calm();
  let st: BusinessState = { type: "kafe", level: 1, upgrades: [] };
  for (let l = 1; l < cat.levels.max; l++) {
    const cost = levelCost(cat, PRICE(2), l)!;
    assert.equal((await upgrade(U1, 2, "level", cost + 1)).error, "price_changed");
    const r = await upgrade(U1, 2, "level", cost);
    assert.equal(r.ok, true, JSON.stringify(r));
    st = { ...st, level: l + 1 };
    assert.equal(r.income_per_hour, businessIncome(cat, RENT(2), st));
    assert.equal(r.cap_hours, capHours(cat, st));
  }
  assert.equal((await upgrade(U1, 2, "level", 1)).error, "max_level");
  assert.equal(Number((await own(2)).cap_hours), 12);
});

test("upgrades: bought once, effects in income and cap", { skip }, async () => {
  const teras = upgradeCost(cat, PRICE(2), "kafe", "teras_kati")!;
  const r = await upgrade(U1, 2, "teras_kati", teras);
  assert.equal(r.ok, true, JSON.stringify(r));
  assert.equal(r.income_per_hour, businessIncome(cat, RENT(2), { type: "kafe", level: 5, upgrades: ["teras_kati"] }));
  assert.deepEqual((r.business as { upgrades: string[] }).upgrades, ["teras_kati"]);
  assert.equal((await upgrade(U1, 2, "teras_kati", teras)).error, "already_bought");
  assert.equal((await upgrade(U1, 2, "ocakbasi", 1)).error, "unknown_upgrade");
  assert.equal((await upgrade(U1, 1, "level", 1)).error, "no_business");
  assert.equal((await upgrade(U2, 2, "level", 1)).error, "not_owner");
  const kasa = await upgrade(U1, 3, "celik_kasa", upgradeCost(cat, PRICE(3), "lokanta", "celik_kasa")!);
  assert.equal(kasa.cap_hours, 10);
});

test("insufficient funds charges nothing", { skip }, async () => {
  const U9 = "00000000-0000-4000-8000-000000000009";
  await sql`insert into auth.users (id) values (${U9})`;
  await sql`insert into game.players (user_id) values (${U9})`;
  await call("grant_starting", U9);
  await give(U9, 30_000);
  assert.equal((await call("purchase", U9, P(6), PRICE(6), key())).ok, true);   // 80 000 − 60 000
  assert.equal((await open(U9, 6, "kafe")).ok, true);                           // − 6 000
  const before = await balance(U9);
  const r = await upgrade(U9, 6, "level", levelCost(cat, PRICE(6), 1)!);         // 24 000 > 14 000
  assert.equal(r.error, "insufficient_funds");
  assert.equal(r.price, levelCost(cat, PRICE(6), 1));
  assert.equal(await balance(U9), before);
});

test("collect uses each property's own cap and can collect one property", { skip }, async () => {
  await calm();
  await ago(2, 20);  // cap 12 h at level 5
  await ago(3, 20);  // lokanta level 1 + Çelik kasa: cap 10 h
  await ago(1, 20);  // no business: cap 8 h
  const o2 = await own(2), o3 = await own(3), o1 = await own(1);
  const one = await call("collect", U1, key(), P(3));
  assert.equal(one.ok, true);
  assert.equal(one.collected, Number(o3.income_per_hour) * 10);
  assert.equal(one.properties, 1);
  const all = await call("collect", U1, key());
  assert.ok(Number(all.collected) >= Number(o2.income_per_hour) * 12 + Number(o1.income_per_hour) * 8);
  assert.equal((await call("collect", U1, key(), P(5))).error, "not_owner");
  const kk = key();
  await ago(1, 1);
  const a = await call("collect", U1, kk, P(1));
  assert.equal((await call("collect", U1, kk)).error, "idempotency_conflict");
  assert.equal((await call("collect", U1, kk, P(1))).replayed, true);
  assert.equal(a.ok, true);
});

test("concurrent writes on one property stay consistent", { skip }, async () => {
  await calm();
  await ago(8, 5);
  const kk = key();
  const lc = levelCost(cat, PRICE(8), 1)!;
  const rs = await Promise.all([
    upgrade(U1, 8, "level", lc, kk), upgrade(U1, 8, "level", lc, kk),
    call("collect", U1, key()), call("collect", U1, key(), P(8)),
  ]);
  assert.equal(rs[0].ok && rs[1].ok, true);
  assert.equal([rs[0], rs[1]].filter((r) => r.replayed === true).length, 1, "same key twice → one charge");
  const [b] = await sql`select level from game.businesses where property_id = ${P(8)}`;
  assert.equal(b.level, 2);
  const [n] = await sql`select count(*)::int as n from game.ledger_tx where idempotency_key = ${kk}`;
  assert.equal(n.n, 1);
});

test("business writes count against the per-minute limit", { skip }, async () => {
  await calm();
  const rs: R[] = [];
  for (let i = 0; i < 31; i++) rs.push(await call("collect", U2, key()));
  assert.equal(rs[29].ok, true);
  assert.equal(rs[30].error, "rate_limited");
  assert.equal((await upgrade(U2, 5, "level", 1)).error, "rate_limited");
  await calm();
});

test("the API role cannot write business tables; anon reaches nothing", { skip }, async () => {
  await assert.rejects(asApi(sql, (tx) => tx`insert into game.business_upgrades (property_id, upgrade_id, tx_id) values (${P(2)}, 'x', gen_random_uuid())`));
  await assert.rejects(asApi(sql, (tx) => tx`update game.businesses set level = 5`));
  await assert.rejects(asApi(sql, (tx) => tx`update game.ownership set income_per_hour = 1`));
  await assert.rejects(sql.begin(async (tx) => { await tx`set local role anon`; await tx`select * from game.businesses`; }));
});

test("ledger check is healthy after all of the above", { skip }, async () => {
  const r = await ledgerCheck(sql, 20);
  assert.equal(healthy(r), true, JSON.stringify(r));
});
