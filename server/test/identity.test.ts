import { test } from "node:test";
import assert from "node:assert/strict";
import { matchProperties } from "../src/identity/match.ts";

test("first import: every building is a new property", () => {
  const r = matchProperties([], ["w2", "w1"], []);
  assert.deepEqual(r.links, [
    { building_id: "w1", property_id: null, match: "new", iou: null },
    { building_id: "w2", property_id: null, match: "new", iou: null },
  ]);
  assert.deepEqual(r.retired, []);
});

test("unchanged and slightly edited buildings keep their property by id", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], ["w1"], [{ property_id: "P1", building_id: "w1", iou: 0.55 }]);
  assert.deepEqual(r.links, [{ building_id: "w1", property_id: "P1", match: "same_id", iou: 0.55 }]);
});

test("same id but a very different footprint is not the same property", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], ["w1"], [{ property_id: "P1", building_id: "w1", iou: 0.3 }]);
  assert.equal(r.links[0].match, "new");
  assert.deepEqual(r.retired, [{ property_id: "P1", reason: "demolished" }]);
});

test("redrawn building with a new id keeps the property by geometry", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], ["w9"], [{ property_id: "P1", building_id: "w9", iou: 0.93 }]);
  assert.deepEqual(r.links, [{ building_id: "w9", property_id: "P1", match: "geometry", iou: 0.93 }]);
  assert.deepEqual(r.retired, []);
});

test("geometry matching takes the best pairs first and never reuses a property", () => {
  const prev = [{ property_id: "P1", building_id: "w1" }, { property_id: "P2", building_id: "w2" }];
  const r = matchProperties(prev, ["w8", "w9"], [
    { property_id: "P1", building_id: "w8", iou: 0.7 },
    { property_id: "P1", building_id: "w9", iou: 0.9 },
    { property_id: "P2", building_id: "w8", iou: 0.65 },
  ]);
  assert.deepEqual(r.links.map((l) => [l.building_id, l.property_id, l.match]), [["w8", "P2", "geometry"], ["w9", "P1", "geometry"]]);
});

test("split: two halves are new properties and the old one retires as split", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], ["w10", "w11"], [
    { property_id: "P1", building_id: "w10", iou: 0.5 },
    { property_id: "P1", building_id: "w11", iou: 0.5 },
  ]);
  assert.deepEqual(r.links.map((l) => l.match), ["new", "new"]);
  assert.deepEqual(r.retired, [{ property_id: "P1", reason: "split" }]);
});

test("a split where one part keeps the id keeps the property for that part", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], ["w1", "w11"], [
    { property_id: "P1", building_id: "w1", iou: 0.7 },
    { property_id: "P1", building_id: "w11", iou: 0.3 },
  ]);
  assert.deepEqual(r.links.map((l) => [l.building_id, l.property_id]), [["w1", "P1"], ["w11", null]]);
  assert.deepEqual(r.retired, []);
});

test("merge: two old properties under one new building retire as merged", () => {
  const prev = [{ property_id: "P1", building_id: "w1" }, { property_id: "P2", building_id: "w2" }];
  const r = matchProperties(prev, ["w12"], [
    { property_id: "P1", building_id: "w12", iou: 0.5 },
    { property_id: "P2", building_id: "w12", iou: 0.5 },
  ]);
  assert.deepEqual(r.links, [{ building_id: "w12", property_id: null, match: "new", iou: null }]);
  assert.deepEqual(r.retired, [{ property_id: "P1", reason: "merged" }, { property_id: "P2", reason: "merged" }]);
});

test("a merge into a building that kept one id keeps that property; the other retires as merged", () => {
  const prev = [{ property_id: "P1", building_id: "w1" }, { property_id: "P2", building_id: "w2" }];
  const r = matchProperties(prev, ["w1"], [
    { property_id: "P1", building_id: "w1", iou: 0.6 },
    { property_id: "P2", building_id: "w1", iou: 0.4 },
  ]);
  assert.deepEqual(r.links, [{ building_id: "w1", property_id: "P1", match: "same_id", iou: 0.6 }]);
  assert.deepEqual(r.retired, [{ property_id: "P2", reason: "merged" }]);
});

test("demolished: no overlap at all", () => {
  const r = matchProperties([{ property_id: "P1", building_id: "w1" }], [], []);
  assert.deepEqual(r.retired, [{ property_id: "P1", reason: "demolished" }]);
});

test("ignores overlaps that name unknown properties or buildings; output is sorted and deterministic", () => {
  const prev = [{ property_id: "P1", building_id: "w1" }];
  const ov = [{ property_id: "PX", building_id: "w1", iou: 1 }, { property_id: "P1", building_id: "wX", iou: 1 }, { property_id: "P1", building_id: "w1", iou: 1 }];
  const a = matchProperties(prev, ["w3", "w1", "w2"], ov);
  assert.deepEqual(a.links.map((l) => l.building_id), ["w1", "w2", "w3"]);
  assert.deepEqual(a, matchProperties(prev, ["w2", "w3", "w1"], [...ov].reverse()));
});
