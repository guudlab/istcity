import { test } from "node:test";
import assert from "node:assert/strict";
import { contentHash, parseExport } from "../src/import/parse.ts";

const ring = [[28.97, 41.0], [28.9701, 41.0], [28.9701, 41.0001], [28.97, 41.0]];
const header = { type: "header", format: "icitylive-buildings", version: 1, region: "test", name: "Test", snapshot: "s.gz", osm_timestamp: "2026-12-01T00:00:00Z", chunk_size_m: 250, buildings: 1, mahalleler: 1 };
const mahalle = { type: "mahalle", key: "SULTANAHMET", name: "Sultanahmet Mahallesi", osm_id: "r1", polygons: [[ring]] };
const building = { type: "building", id: "w1", polygon: [ring], centroid: [28.97005, 41.00005], area_m2: 50, cat: "other", use: "other", fr: 0, ld: 40, h: 9.6, el: true, mahalle: "SULTANAHMET", chunk: [0, -1] };
const text = (...lines: unknown[]) => lines.map((l) => JSON.stringify(l)).join("\n") + "\n";

test("parses a valid export", () => {
  const p = parseExport(text(header, mahalle, building));
  assert.equal(p.header.region, "test");
  assert.equal(p.mahalleler[0].key, "SULTANAHMET");
  assert.deepEqual(p.buildings[0].chunk, [0, -1]);
  assert.equal(p.buildings[0].name, undefined);
});

test("rejects wrong format, version, counts, ids, rings and facts with the line number", () => {
  assert.throws(() => parseExport(""), /empty/);
  assert.throws(() => parseExport(text({ ...header, format: "x" })), /line 1: not an iCityLive/);
  assert.throws(() => parseExport(text({ ...header, version: 2 }, mahalle, building)), /version 2/);
  assert.throws(() => parseExport(text({ ...header, region: "Bad Id" }, mahalle, building)), /region/);
  assert.throws(() => parseExport(text({ ...header, buildings: 2 }, mahalle, building)), /says 2 buildings/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, id: "n1" })), /line 3: bad building id/);
  assert.throws(() => parseExport(text({ ...header, buildings: 2 }, mahalle, building, building)), /line 4: duplicate/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, polygon: [ring.slice(0, 3)] })), /at least 4/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, polygon: [[...ring.slice(0, 3), [28.98, 41.0]]] })), /not closed/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, polygon: [[[200, 41], [28.9701, 41.0], [28.9701, 41.0001], [200, 41]]] })), /bad \[lon, lat\]/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, use: "castle" })), /bad use/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, el: "yes" })), /bad facts/);
  assert.throws(() => parseExport(text(header, mahalle, { ...building, chunk: [0.5, 1] })), /bad chunk/);
  assert.throws(() => parseExport(text(header, mahalle, { type: "road" })), /unknown line type/);
  assert.throws(() => parseExport(text(header, "{")), /line 2/);
});

test("contentHash is stable SHA-256 hex", async () => {
  assert.equal(await contentHash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});
