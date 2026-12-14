import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  allowedTypes, businessIncome, divRound, shareCost, capHours, cleanBusinessName, defaultBusinessName, eventReward, eventTiming,
  levelCost, openCost, upgradeCost, validateCatalog, type BusinessCatalog,
} from "../src/economy/business.ts";
import { businessReport, simulatePlayer, type ListedBuilding } from "../src/economy/report.ts";

const raw = JSON.parse(readFileSync(new URL("../economy/businesses.json", import.meta.url), "utf8"));
const cat: BusinessCatalog = validateCatalog(raw);

test("the committed business catalog is valid and has the approved shape (PR 56)", () => {
  assert.deepEqual(cat.types.map((t) => t.id), ["kafe", "lokanta", "hediyelik", "pansiyon", "butik_otel", "ofis"]);
  assert.equal(cat.open_cost, 0.10);
  assert.equal(cat.levels.max, 5);
  assert.deepEqual(cat.levels.income_mult, [1.0, 1.25, 1.55, 1.9, 2.3]);
  assert.equal(cat.base_cap_hours, 8);
  assert.equal(cat.events.daily_limit, 8);
  for (const t of cat.types) assert.equal(t.upgrades.length, 3);
});

test("validateCatalog refuses broken values", () => {
  const bad = (patch: (c: any) => void) => { const c = structuredClone(raw); patch(c); return () => validateCatalog(c); };
  assert.throws(bad((c) => { c.open_cost = 0; }), /open_cost/);
  assert.throws(bad((c) => { c.levels.cost.pop(); }), /levels.cost/);
  assert.throws(bad((c) => { c.levels.income_mult[2] = 1.1; }), /income_mult/);
  assert.throws(bad((c) => { c.types[1].id = "kafe"; }), /types.id/);
  assert.throws(bad((c) => { c.types[0].upgrades[0].effect = "speed"; }), /upgrades/);
  assert.throws(bad((c) => { c.types[0].upgrades[0].id = "level"; }), /upgrades.id/);
  assert.throws(bad((c) => { c.types[1].upgrades[2].value = 1.5; }), /value/);
  assert.throws(bad((c) => { c.events.min_s_per_task = 60; }), /min_s_per_task/);
  assert.throws(bad((c) => { c.types[0].income_factor = 0.5; }), /income_factor/);
  assert.throws(bad((c) => { c.types[0].income_factor = 1.333; }), /income_factor/);
  assert.throws(bad((c) => { c.levels.cost[0] = 0.125; }), /levels.cost/);
});

test("allowed types follow the building's category and area", () => {
  assert.deepEqual(allowedTypes(cat, "office", 100).map((t) => t.id), ["ofis"]);
  assert.deepEqual(allowedTypes(cat, "hotel", 120).map((t) => t.id), ["pansiyon"]);
  assert.deepEqual(allowedTypes(cat, "hotel", 300).map((t) => t.id), ["pansiyon", "butik_otel"]);
  assert.deepEqual(allowedTypes(cat, "other", 80).map((t) => t.id), ["kafe", "lokanta", "pansiyon"]);
  assert.deepEqual(allowedTypes(cat, "religious", 800), []);
});

test("costs are shares of the price paid with three significant digits", () => {
  assert.equal(openCost(cat, 21_600), 2_160);
  assert.equal(levelCost(cat, 21_600, 1), Math.round(21_600 * cat.levels.cost[0]));
  assert.equal(levelCost(cat, 21_600, 5), null);
  assert.equal(levelCost(cat, 21_600, 0), null);
  assert.equal(upgradeCost(cat, 21_600, "kafe", "teras_kati"), 4_320);
  assert.equal(upgradeCost(cat, 33_333, "kafe", "cini_tabela"), 1_670);
  assert.equal(upgradeCost(cat, 21_600, "kafe", "ocakbasi"), null);
});

test("integer helpers round half up exactly", () => {
  assert.equal(divRound(5, 10), 1);
  assert.equal(divRound(4, 10), 0);
  assert.equal(divRound(15, 10), 2);
  assert.equal(shareCost(37_875, 0.4), 15_200);     // 15 150 is exactly half way: rounds up, no float drift
  assert.equal(shareCost(21_600, 0.7), 15_100);     // 15 120
  assert.equal(shareCost(9_995, 0.1), 1_000);       // 999.5 → 1 000
  assert.equal(shareCost(5, 0.1), 1);
  assert.equal(shareCost(333_000, 1.5), 500_000);
});

test("income multiplies rent by type, level and income upgrades (§17.1)", () => {
  assert.equal(businessIncome(cat, 102, null), 102);
  assert.equal(businessIncome(cat, 102, { type: "kafe", level: 1, upgrades: [] }), Math.round(102 * 1.3));
  assert.equal(businessIncome(cat, 102, { type: "kafe", level: 3, upgrades: ["teras_kati", "cini_tabela", "espresso_makinesi"] }), Math.round(102 * 1.3 * 1.55 * 1.28));
  assert.equal(businessIncome(cat, 100, { type: "pansiyon", level: 2, upgrades: [] }), 156);     // 156.25
  assert.equal(businessIncome(cat, 10, { type: "kafe", level: 2, upgrades: ["cini_tabela"] }), 18); // 17.875
  assert.equal(businessIncome(cat, 1, { type: "kafe", level: 1, upgrades: [] }), 1);
  assert.equal(businessIncome(cat, 102, { type: "gone", level: 2, upgrades: [] }), 102);
});

test("store cap grows by level and cap upgrades", () => {
  assert.equal(capHours(cat, null), 8);
  assert.equal(capHours(cat, { type: "kafe", level: 5, upgrades: [] }), 12);
  assert.equal(capHours(cat, { type: "lokanta", level: 2, upgrades: ["celik_kasa"] }), 11);
});

test("event reward and timing (§17.3)", () => {
  const h = cat.events.reward_hours;
  assert.equal(eventReward(cat, 200, { type: "kafe", level: 1, upgrades: [] }), Math.round(200 * h));
  assert.equal(eventReward(cat, 200, { type: "kafe", level: 1, upgrades: ["espresso_makinesi"] }), Math.round(200 * h * 1.25));
  assert.equal(eventTiming(cat, 3, 11), "too_fast");
  assert.equal(eventTiming(cat, 3, 12), "ok");
  assert.equal(eventTiming(cat, 5, 135), "ok");
  assert.equal(eventTiming(cat, 5, 136), "expired");
});

test("business names are cleaned and checked", () => {
  assert.equal(cleanBusinessName(cat, "  Sur   Kahvesi "), "Sur Kahvesi");
  assert.equal(cleanBusinessName(cat, "Kaan & Elif'in Yeri"), "Kaan & Elif'in Yeri");
  assert.equal(cleanBusinessName(cat, "Klasik Kafe"), "Klasik Kafe");
  assert.equal(cleanBusinessName(cat, "SİK kafe"), null);
  assert.equal(cleanBusinessName(cat, "a"), null);
  assert.equal(cleanBusinessName(cat, "x".repeat(25)), null);
  assert.equal(cleanBusinessName(cat, "<script>"), null);
  assert.equal(cleanBusinessName(cat, "..."), null);
  const kafe = cat.types[0];
  assert.equal(defaultBusinessName(cat, kafe, "Divanyolu Caddesi"), "Divanyolu Kafe");
  assert.equal(defaultBusinessName(cat, kafe, null), "Kafe");
  assert.equal(defaultBusinessName(cat, cat.types[5], "Küçük Ayasofya Caddesi"), "Ofis / Tur acentesi");
});

const sample: ListedBuilding[] = Array.from({ length: 40 }, (_, i) => ({
  building_id: `w${i}`, category: i % 4 === 0 ? "office" : "other", area_m2: 100 + i * 10, price: 10_000 + i * 1_000, income_per_hour: Math.round((10_000 + i * 1_000) * 0.004),
}));

test("business report covers every type a building allows", () => {
  const r = businessReport(sample, cat);
  assert.equal(r.no_type, 0);
  assert.equal(r.eligible_by_type.ofis, 10);
  assert.equal(r.eligible_by_type.kafe, 30);
  const open = r.payback.find((p) => p.type === "kafe" && p.action === "open")!;
  assert.ok(open.payback_h.median > 0);
});

test("simulated player never overspends and keeps the property limit", () => {
  const days = simulatePlayer(sample, cat, { sessions_per_day: 3, events_per_day: 4, days: 30, buy_from_quantile: 0.4, max_properties: 5, starting_grant: 50_000 });
  assert.equal(days.length, 30);
  for (const d of days) {
    assert.ok(d.balance >= 0);
    assert.ok(d.buildings <= 5);
    assert.equal(d.balance, 50_000 + d.earned - d.spent);
  }
  assert.ok(days[29].income_per_hour > days[0].income_per_hour);
});
