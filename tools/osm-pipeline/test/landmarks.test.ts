import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { parseLandmarks, landmarkSpec } from "../src/landmarks.ts";
import { buildRegion, type RegionConfig } from "../src/pipeline.ts";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
};

test("the committed landmarks.json parses and holds the big three", () => {
  const t = parseLandmarks(JSON.parse(readFileSync(new URL("../landmarks.json", import.meta.url), "utf8")));
  const names = Object.values(t).map((l) => l.name);
  for (const n of ["Ayasofya", "Sultanahmet Camii", "Süleymaniye Camii"]) assert.ok(names.includes(n), n);
  assert.ok(!("_note" in t));
});

test("spec string is compact and complete", () => {
  assert.equal(landmarkSpec({ hall: 22, dome: [11.7, 43], half: 4, minarets: [6, 64] }), "hall=22;dome=11.7,43;half=4;min=6,64");
  assert.equal(landmarkSpec({ hall: 85 }), "hall=85");
});

test("bad entries are rejected", () => {
  assert.throws(() => parseLandmarks({ w1: { hall: 0 } }));
  assert.throws(() => parseLandmarks({ w1: { hall: 20, dome: [10, 15] } }), /above the hall/);
  assert.throws(() => parseLandmarks({ w1: { hall: 20, minarets: [9, 60] } }));
});

test("overrides reach the building: name, form, spec; unknown ids are ignored", () => {
  const lm = parseLandmarks({ w101: { name: "Test Camii", form: "mosque", hall: 12, dome: [5, 20], minarets: [2, 30] }, w999: { hall: 5 } });
  const { manifest, chunks } = buildRegion(mini, cfg, "mini.osm.json", lm);
  const b = [...chunks.values()].flatMap((c) => c.buildings).find((x) => x.id === "w101")!;
  assert.equal(b.name, "Test Camii");
  assert.equal(b.form, "mosque");
  assert.equal(b.lm, "hall=12;dome=5,20;min=2,30");
  assert.equal(b.h, 20, "height = dome top");
  assert.deepEqual(manifest.stats.landmarks, ["w101"]);
  const others = [...chunks.values()].flatMap((c) => c.buildings).filter((x) => x.id !== "w101");
  assert.ok(others.every((x) => x.lm === undefined));
});
