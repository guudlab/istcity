import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { validateEconomy } from "../src/economy/config.ts";
import { bookValue, managerUnits, netWorthShare, shareFee, shareIncomePerHour, splitIncome, unitPriceBounds, unitValue, validatePartnership } from "../src/economy/partnership.ts";
import { partnershipReport } from "../src/economy/report.ts";

const cfg = validateEconomy(JSON.parse(readFileSync(new URL("../economy/config.json", import.meta.url), "utf8")));
const p = cfg.partnership!;

test("partnership config validates and refuses bad values", () => {
  assert.equal(cfg.economy_version, 5);
  assert.deepEqual([p.units, p.max_sold_units, p.max_partners, p.max_partnerships], [10, 5, 4, 10]);
  assert.throws(() => validatePartnership({ ...p, max_sold_units: 6 }), /max_sold_units/, "manager must keep half");
  assert.throws(() => validatePartnership({ ...p, max_partners: 6 }), /max_partners/);
  assert.throws(() => validatePartnership({ ...p, manager_cut: 0.125 }), /manager_cut/, "two decimals only");
  assert.throws(() => validatePartnership({ ...p, max_unit_price: 0.5 }), /max_unit_price/);
  assert.throws(() => validateEconomy({ ...cfg, partnership: { ...p, units: 1 } }), /units/);
});

test("book value, unit value and price bounds", () => {
  const book = bookValue(20_000, 2_000);
  assert.equal(book, 22_000);
  assert.equal(unitValue(p, book), 2_200);
  assert.equal(unitValue(p, 22_009), 2_200, "rounded down");
  assert.deepEqual(unitPriceBounds(p, 2_200), { min: 1_100, max: 6_600 });
  assert.deepEqual(unitPriceBounds(p, 1), { min: 1, max: 3 });
  assert.deepEqual(unitPriceBounds(p, 0), { min: 1, max: 1 });
  assert.equal(shareFee(p, 4_400), 220);
  assert.equal(shareFee(p, 10), 1, "half up");
  assert.equal(shareFee(p, 9), 0);
});

test("income split: cut first, partners floored, remainder to the manager", () => {
  const partners = [{ user_id: "a", units: 2 }, { user_id: "b", units: 1 }];
  assert.equal(managerUnits(p, partners), 7);
  const s = splitIncome(p, 1_000, "m", partners);
  // cut 100, pool 900: a 180, b 90, manager 730
  assert.deepEqual([s.get("a"), s.get("b"), s.get("m")], [180, 90, 730]);
  const odd = splitIncome(p, 37, "m", partners);
  // cut 3, pool 34: a floor(6.8)=6, b floor(3.4)=3, manager 28
  assert.deepEqual([odd.get("a"), odd.get("b"), odd.get("m")], [6, 3, 28]);
  for (const e of [0, 1, 7, 99, 12_345]) {
    const r = splitIncome(p, e, "m", partners);
    assert.equal([...r.values()].reduce((x, y) => x + y, 0), e, `sums to ${e}`);
    assert.ok(r.get("m")! >= Math.floor((e * 7) / 10), "manager never below own units");
  }
});

test("no partners pays the manager exactly as before", () => {
  const s = splitIncome(p, 4_321, "m", []);
  assert.deepEqual([...s.entries()], [["m", 4_321]]);
});

test("share income per hour and net worth share", () => {
  assert.equal(shareIncomePerHour(p, 130, 2, false), 23.4);
  assert.equal(shareIncomePerHour(p, 130, 8, true), 106.6, "82 % of 130");
  assert.equal(shareIncomePerHour(p, 130, 10, true), 130);
  assert.equal(netWorthShare(p, 22_000, 2), 4_400);
  assert.equal(netWorthShare(p, 22_005, 3), 6_601);
});

test("partnership report: shares pay back a little slower than owning", () => {
  const cat = cfg.businesses ?? JSON.parse(readFileSync(new URL("../economy/businesses.json", import.meta.url), "utf8"));
  const rows = partnershipReport([
    { building_id: "x", category: "retail", area_m2: 200, price: 20_000, income_per_hour: 110 },
    { building_id: "y", category: "residential", area_m2: 400, price: 50_000, income_per_hour: 225 },
  ], cat, p);
  assert.ok(rows.length > 0);
  for (const r of rows) assert.ok(r.share_payback_h.median >= r.owner_payback_h.median, `${r.type}`);
});
