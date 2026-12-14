import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { curate, fnv1a, parseOverrides, score, shareReport, validateZones, type CurationInput, type Zone } from "../src/curation/rules.ts";

const zone = (over: Partial<Zone> = {}): Zone => ({ zone_id: "z1", region: "r", name: "Z", state: "open", opened_at: "2026-12-14", target_share: 0.35, mahalle_keys: ["A"], ...over });
const b = (i: number, over: Partial<CurationInput> = {}): CurationInput => ({
  property_id: `p${String(i).padStart(3, "0")}`, building_id: `w${i}`, use: "other", area_m2: 200,
  frontage_m: null, landmark_dist_m: 500, eligible: true, mahalle_key: "A", ...over,
});

test("fnv1a matches the reference values", () => {
  assert.equal(fnv1a(""), 0x811c9dc5);
  assert.equal(fnv1a("a"), 0xe40c292c);
});

test("score prefers frontage, landmark proximity and mid-size lots, and is deterministic", () => {
  const base = { building_id: "w1", area_m2: 200, frontage_m: null, landmark_dist_m: 1000 };
  assert.ok(score({ ...base, frontage_m: 12 }) > score(base));
  assert.ok(score({ ...base, landmark_dist_m: 60 }) > score(base));
  assert.ok(score(base) > score({ ...base, area_m2: 3000 }));
  assert.equal(score(base), score({ ...base }));
  const s = score({ ...base, frontage_m: 100, landmark_dist_m: 30, area_m2: 100 });
  assert.ok(s <= 1.25 && s >= 0);
});

test("the top target share of all buildings in a mahalle goes on sale; never 50 % or more", () => {
  const inputs = Array.from({ length: 100 }, (_, i) => b(i));
  const out = curate(inputs, [zone()], new Map());
  const sale = out.filter((o) => o.listing === "for_sale");
  assert.equal(sale.length, 35);
  assert.ok(sale.every((o) => o.reason === "ranked" && o.zone_id === "z1"));
  const minSale = Math.min(...sale.map((o) => o.score!));
  const maxRest = Math.max(...out.filter((o) => o.listing === "not_for_sale").map((o) => o.score!));
  assert.ok(minSale >= maxRest, "the best-scored lots are picked");
  assert.deepEqual(curate([...inputs].reverse(), [zone()], new Map()), out, "order of input does not matter");
});

test("landmarks count towards the mahalle total but are never for sale", () => {
  const inputs = [...Array.from({ length: 10 }, (_, i) => b(i, { use: "landmark", eligible: false })), ...Array.from({ length: 10 }, (_, i) => b(100 + i))];
  const out = curate(inputs, [zone({ target_share: 0.3 })], new Map());
  assert.equal(out.filter((o) => o.listing === "landmark").length, 10);
  assert.equal(out.filter((o) => o.listing === "for_sale").length, 6, "30 % of 20 buildings");
});

test("closed zones, no zone, type and size exclusions", () => {
  const inputs = [
    b(1, { mahalle_key: "B" }), b(2, { mahalle_key: null }), b(3, { eligible: false }),
    b(4, { area_m2: 20 }), b(5, { area_m2: 9000 }), b(6, { mahalle_key: "C", use: "landmark" }),
  ];
  const out = curate(inputs, [zone({ target_share: 0.49 }), zone({ zone_id: "z2", state: "closed", opened_at: null, mahalle_keys: ["B"] })], new Map());
  const r = Object.fromEntries(out.map((o) => [o.property_id, [o.listing, o.reason, o.zone_id]]));
  assert.deepEqual(r.p001, ["zone_closed", "zone_closed", "z2"]);
  assert.deepEqual(r.p002, ["zone_closed", "no_zone", null]);
  assert.deepEqual(r.p003, ["not_for_sale", "type", "z1"]);
  assert.deepEqual(r.p004, ["not_for_sale", "too_small", "z1"]);
  assert.deepEqual(r.p005, ["not_for_sale", "too_large", "z1"]);
  assert.deepEqual(r.p006, ["landmark", "landmark", null], "landmarks are landmarks everywhere");
});

test("overrides beat every rule", () => {
  const inputs = [b(1, { use: "landmark" }), b(2, { mahalle_key: "Z" }), b(3)];
  const out = curate(inputs, [zone({ target_share: 0 })], new Map([["w1", "for_sale"], ["w2", "for_sale"], ["w3", "landmark"]]));
  assert.deepEqual(out.map((o) => [o.listing, o.reason]), [["for_sale", "override"], ["for_sale", "override"], ["landmark", "override"]]);
});

test("validateZones rejects shares of 50 % or more, duplicates and shared mahalleler", () => {
  assert.throws(() => validateZones([zone({ target_share: 0.5 })]), /target_share/);
  assert.throws(() => validateZones([zone(), zone()]), /duplicate zone/);
  assert.throws(() => validateZones([zone(), zone({ zone_id: "z2" })]), /mahalle A is in zones z1 and z2/);
  assert.throws(() => validateZones([zone({ opened_at: null })]), /opened_at/);
  assert.throws(() => validateZones([zone({ zone_id: "Bad" })]), /bad zone id/);
});

test("the committed zones.json and overrides.csv are valid", () => {
  const zones = (JSON.parse(readFileSync(new URL("../curation/zones.json", import.meta.url), "utf8")) as { zones: Zone[] }).zones;
  validateZones(zones);
  assert.ok(zones.some((z) => z.zone_id === "sultanahmet" && z.state === "open"));
  parseOverrides(readFileSync(new URL("../curation/overrides.csv", import.meta.url), "utf8"));
});

test("parseOverrides reads the CSV and rejects bad rows", () => {
  const m = parseOverrides("building_id,force,note\nw1,for_sale,corner shop\n# comment\nr2_1,landmark,\n");
  assert.deepEqual([...m], [["w1", "for_sale"], ["r2_1", "landmark"]]);
  assert.equal(parseOverrides("").size, 0);
  assert.throws(() => parseOverrides("id,x\n"), /header/);
  assert.throws(() => parseOverrides("building_id,force,note\nn1,for_sale,x"), /bad building id/);
  assert.throws(() => parseOverrides("building_id,force,note\nw1,sold,x"), /bad force/);
  assert.throws(() => parseOverrides("building_id,force,note\nw1,for_sale,\nw1,landmark,"), /twice/);
});

test("shareReport counts per mahalle inside zones", () => {
  const inputs = Array.from({ length: 10 }, (_, i) => b(i));
  const out = curate(inputs, [zone({ target_share: 0.2 })], new Map());
  assert.deepEqual(shareReport(inputs, out), { A: { buildings: 10, for_sale: 2, share: 0.2 } });
});

test("owned properties stay for sale (reason owned) and use up their mahalle's quota first", () => {
  const inputs = Array.from({ length: 100 }, (_, i) => b(i));
  // p090 would rank low; owning it (and a tiny one) keeps it listed and shrinks the ranked share.
  inputs[90] = b(90, { area_m2: 10 });
  const out = curate(inputs, [zone()], new Map(), new Set(["p090", "p091"]));
  const sale = out.filter((o) => o.listing === "for_sale");
  assert.equal(sale.length, 35, "share unchanged");
  assert.deepEqual(out.filter((o) => o.reason === "owned").map((o) => o.property_id), ["p090", "p091"]);
  assert.equal(out.filter((o) => o.reason === "ranked").length, 33);
  // Owned wins over landmark and closed zones too: the owner never loses the listing.
  const lm = curate([b(1, { use: "landmark", eligible: false })], [zone({ state: "closed", opened_at: null })], new Map(), new Set(["p001"]));
  assert.deepEqual([lm[0].listing, lm[0].reason], ["for_sale", "owned"]);
});
