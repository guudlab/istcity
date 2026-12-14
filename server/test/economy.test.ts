import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { validateEconomy, type EconomyConfig } from "../src/economy/config.ts";
import { frontageFactor, fullAt, incomePerHour, landmarkFactor, listPrice, pendingIncome, roundSignificant } from "../src/economy/price.ts";
import { economyReport, spread } from "../src/economy/report.ts";
import { validateZones, type Zone } from "../src/curation/rules.ts";

const raw = JSON.parse(readFileSync(new URL("../economy/config.json", import.meta.url), "utf8"));
const cfg: EconomyConfig = validateEconomy(raw);
const H = 3_600_000;

test("the committed economy config is valid and holds the approved numbers (PR 46)", () => {
  assert.equal(cfg.currency, "AKC");
  assert.equal(cfg.starting_grant, 50_000);
  assert.equal(cfg.price.per_m2, 100);
  assert.equal(cfg.income.rate_per_hour, 0.005);
  assert.equal(cfg.income.cap_hours, 8);
  assert.equal(cfg.max_properties_per_player, 20);
});

test("validateEconomy refuses broken values", () => {
  const bad = (patch: (c: any) => void) => { const c = structuredClone(raw); patch(c); return () => validateEconomy(c); };
  assert.throws(bad((c) => { c.starting_grant = 1.5; }), /starting_grant/);
  assert.throws(bad((c) => { c.currency = "TRY"; }), /currency/);
  assert.throws(bad((c) => { c.price.max_area_m2 = 10; }), /max_area/);
  assert.throws(bad((c) => { c.price.landmark_zero_m = 10; }), /landmark/);
  assert.throws(bad((c) => { c.income.rate_per_hour = 0.5; }), /rate_per_hour/);
  assert.throws(bad((c) => { c.income.cap_hours = 0; }), /cap_hours/);
  assert.throws(bad((c) => { c.income.category_factor.hotel = -1; }), /hotel/);
  assert.throws(bad((c) => { delete c.rate_limit; }), /rate_limit/);
});

test("roundSignificant keeps three significant digits and never returns 0", () => {
  assert.equal(roundSignificant(12_345, 3), 12_300);
  assert.equal(roundSignificant(30_833.3, 3), 30_800);
  assert.equal(roundSignificant(337_500, 3), 338_000);
  assert.equal(roundSignificant(999.6, 3), 1_000);
  assert.equal(roundSignificant(42, 3), 42);
  assert.equal(roundSignificant(0, 3), 1);
});

test("frontage and landmark factors follow §15.2", () => {
  assert.equal(frontageFactor(null, cfg), 1);
  assert.equal(frontageFactor(0, cfg), 1);
  assert.equal(frontageFactor(15, cfg), 1.25);
  assert.equal(frontageFactor(300, cfg), 1.5);
  assert.equal(landmarkFactor(null, cfg), 1);
  assert.equal(landmarkFactor(10, cfg), 1.5);
  assert.equal(landmarkFactor(30, cfg), 1.5);
  assert.equal(landmarkFactor(165, cfg), 1.25);
  assert.equal(landmarkFactor(300, cfg), 1);
  assert.equal(landmarkFactor(2000, cfg), 1);
});

test("list price matches the §15.2 examples", () => {
  assert.equal(listPrice({ area_m2: 120, frontage_m: null, landmark_dist_m: 800 }, cfg), 12_000);
  assert.equal(listPrice({ area_m2: 150, frontage_m: 30, landmark_dist_m: 100 }, cfg), 30_800);
  assert.equal(listPrice({ area_m2: 1500, frontage_m: 40, landmark_dist_m: 20 }, cfg), 338_000);
  assert.equal(listPrice({ area_m2: 4000, frontage_m: null, landmark_dist_m: null }, cfg), 150_000, "size is clamped at 1 500 m²");
  assert.equal(listPrice({ area_m2: 10, frontage_m: null, landmark_dist_m: null }, cfg), 4_000, "size is clamped at 40 m²");
  assert.equal(listPrice({ area_m2: 120, frontage_m: null, landmark_dist_m: 800 }, cfg, 1.2), 14_400, "zone factor");
  assert.ok(Number.isSafeInteger(listPrice({ area_m2: 123.4, frontage_m: 7.7, landmark_dist_m: 77.7 }, cfg)));
});

test("income per hour is 0.5 % of the price times the category factor", () => {
  assert.equal(incomePerHour(20_000, "office", cfg), 100);
  assert.equal(incomePerHour(20_000, "hotel", cfg), 120);
  assert.equal(incomePerHour(20_000, "residential", cfg), 90);
  assert.equal(incomePerHour(20_000, "other", cfg), 80);
  assert.equal(incomePerHour(20_000, "constructor", cfg), 80, "inherited object keys are not categories");
  assert.equal(incomePerHour(10, "other", cfg), 1, "never 0");
});

test("pending income accrues by the second, rounds down and stops at the 8 h cap", () => {
  const t0 = Date.UTC(2026, 11, 14, 12);
  assert.equal(pendingIncome(100, t0, t0, cfg), 0);
  assert.equal(pendingIncome(100, t0, t0 + 35_999, cfg), 0, "35.999 s of 100/h is 0.99 Akçe");
  assert.equal(pendingIncome(100, t0, t0 + 36_000, cfg), 1);
  assert.equal(pendingIncome(100, t0, t0 + 3 * H, cfg), 300);
  assert.equal(pendingIncome(100, t0, t0 + 8 * H, cfg), 800);
  assert.equal(pendingIncome(100, t0, t0 + 30 * H, cfg), 800, "capped");
  assert.equal(pendingIncome(100, t0, t0 - H, cfg), 0, "a clock going backwards never pays");
  assert.equal(fullAt(t0, cfg), t0 + 8 * H);
});

test("zones accept a positive price_factor and refuse others", () => {
  const z: Zone = { zone_id: "z", region: "r", name: "Z", state: "open", opened_at: "2026-12-14", target_share: 0.3, mahalle_keys: ["A"], price_factor: 1.2 };
  validateZones([z]);
  assert.throws(() => validateZones([{ ...z, price_factor: 0 }]), /price_factor/);
  assert.throws(() => validateZones([{ ...z, price_factor: 9 }]), /price_factor/);
  const zones = JSON.parse(readFileSync(new URL("../curation/zones.json", import.meta.url), "utf8")).zones as Zone[];
  validateZones(zones);
});

test("spread and economyReport summarise prices", () => {
  assert.deepEqual(spread([]), { n: 0, min: 0, p25: 0, median: 0, p75: 0, p90: 0, max: 0, sum: 0 });
  const s = spread([5, 1, 4, 2, 3]);
  assert.deepEqual([s.min, s.p25, s.median, s.p75, s.max, s.sum], [1, 2, 3, 4, 5, 15]);
  const r = economyReport([
    { building_id: "w1", category: "office", mahalle_key: "A", area_m2: 200, frontage_m: null, landmark_dist_m: null, zone_factor: 1 },
    { building_id: "w2", category: "hotel", mahalle_key: "B", area_m2: 1500, frontage_m: 30, landmark_dist_m: 30, zone_factor: 1 },
  ], cfg);
  assert.equal(r.all.n, 2);
  assert.equal(r.all.min, 20_000);
  assert.equal(r.affordable_with_grant, 1);
  assert.deepEqual(Object.keys(r.by_mahalle), ["A", "B"]);
  assert.equal(r.payback_hours.min, 167);
});
