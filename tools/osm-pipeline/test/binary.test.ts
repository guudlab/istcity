import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { encodeChunk, decodeChunk, quantise, chunkCentre, BINARY_SCHEMA } from "../src/binary.ts";
import { buildRegion, type ChunkDoc, type RegionConfig } from "../src/pipeline.ts";

const fixtureDoc = JSON.parse(readFileSync(new URL("./fixtures/chunk_v2.json", import.meta.url), "utf8")) as ChunkDoc;
const fixtureBin = readFileSync(new URL("./fixtures/chunk_v2.bin", import.meta.url));

test("shared fixture: encoding chunk_v2.json gives exactly chunk_v2.bin (client reads the same file)", () => {
  assert.deepEqual(encodeChunk(fixtureDoc, 250), fixtureBin);
});

test("round trip of the fixture is lossless at centimetre precision", () => {
  assert.deepEqual(decodeChunk(fixtureBin), fixtureDoc);
});

test("header: magic, schema, chunk key", () => {
  assert.equal(fixtureBin.toString("ascii", 0, 4), "ICK2");
  assert.equal(fixtureBin.readUInt16LE(4), BINARY_SCHEMA);
  assert.equal(fixtureBin.readInt16LE(6), -1);
  assert.equal(fixtureBin.readInt16LE(8), 2);
  assert.equal(fixtureBin.readUInt16LE(10), 250);
});

test("chunk centre and quantisation", () => {
  assert.deepEqual(chunkCentre([-1, 2], 250), [-125, 625]);
  assert.equal(quantise(-125, -125), 0);
  assert.equal(quantise(-124.994, -125), 1);
  assert.equal(quantise(202.67, -125), 32767);
  assert.throws(() => quantise(202.68, -125), RangeError);
  assert.throws(() => quantise(-452.68, -125), RangeError);
});

test("quantisation error stays within 5 mm", () => {
  const doc: ChunkDoc = { schema: 3, chunk: [0, 0], buildings: [], roads: [], areas: [], points: [] };
  const pts: [number, number][] = [];
  for (let k = 0; k < 200; k++) pts.push([k * 1.23457 - 100, 200 - k * 1.51828]);
  doc.roads.push({ id: "w1", cls: "service", w: 3, pts });
  const back = decodeChunk(encodeChunk(doc, 250)).roads[0].pts;
  back.forEach(([x, z], k) => {
    assert.ok(Math.abs(x - pts[k][0]) <= 0.005 + 1e-9);
    assert.ok(Math.abs(z - pts[k][1]) <= 0.005 + 1e-9);
  });
});

test("strings are deduplicated; empty string is index 0", () => {
  const doc: ChunkDoc = { schema: 3, chunk: [0, 0], buildings: [
    { id: "w1", cat: "residential", h: 9, lv: 3, outer: [[0, 0], [10, 0], [10, 10]] },
    { id: "w2", cat: "residential", h: 9, lv: 3, outer: [[0, 0], [10, 0], [10, 10]] },
  ], roads: [], areas: [], points: [] };
  const buf = encodeChunk(doc, 250);
  assert.equal(buf.readUInt32LE(12), 4); // "", w1, residential, w2
  assert.equal(buf.readUInt16LE(16), 0);
});

test("rejects foreign or truncated data", () => {
  assert.throws(() => decodeChunk(Buffer.from("JSON{}..........")), /ICK2/);
  assert.throws(() => decodeChunk(fixtureBin.subarray(0, fixtureBin.length - 3)));
});

test("every chunk of the mini region round-trips", () => {
  const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
  const cfg: RegionConfig = { id: "t", name: "T", bbox: { south: 41.003, west: 28.966, north: 41.013, east: 28.984 },
    chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4 };
  const { chunks } = buildRegion(mini, cfg, "mini");
  for (const doc of chunks.values()) assert.deepEqual(decodeChunk(encodeChunk(doc, 250)), doc);
});

test("schema 3: areas and points round-trip; crossing angle and width survive", () => {
  const back = decodeChunk(fixtureBin);
  assert.equal(back.areas.length, 2);
  assert.equal(back.areas[0].kind, "park");
  const crossing = back.points.find((p) => p.kind === "crossing")!;
  assert.equal(crossing.a, 0.12);
  assert.equal(crossing.w, 10);
  assert.equal(back.points.filter((p) => p.kind === "tree").length, 2);
  assert.equal(back.points.find((p) => p.kind === "tree")!.a, undefined);
});
