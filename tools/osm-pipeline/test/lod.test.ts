import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildLodTiles, convexHull, decodeLodTile, encodeLodTile, prismTriangles, reduceRing, subIndex, tileOf,
  MAX_TILE_TRIANGLES, MIN_LOD_AREA_M2, type LodTile,
} from "../src/lod.ts";
import { signedArea, type Pt } from "../src/geometry.ts";
import type { ChunkDoc } from "../src/pipeline.ts";

const fixtureTile = JSON.parse(readFileSync(new URL("./fixtures/lod_v1.json", import.meta.url), "utf8")) as LodTile;
const fixtureBin = readFileSync(new URL("./fixtures/lod_v1.bin", import.meta.url));

const rect = (x: number, z: number, w: number, d: number): Pt[] => [[x, z], [x + w, z], [x + w, z + d], [x, z + d]];

function chunk(i: number, j: number, buildings: ChunkDoc["buildings"], areas: ChunkDoc["areas"] = []): ChunkDoc {
  return { schema: 3, chunk: [i, j], buildings, roads: [], areas, points: [] };
}

test("tiles and sub-indices", () => {
  assert.deepEqual(tileOf([0, 0]), [0, 0]);
  assert.deepEqual(tileOf([-1, 3]), [-1, 0]);
  assert.deepEqual(tileOf([4, -5]), [1, -2]);
  assert.equal(subIndex([0, 0]), 0);
  assert.equal(subIndex([3, 0]), 3);
  assert.equal(subIndex([0, 1]), 4);
  assert.equal(subIndex([-1, -1]), 15);
});

test("convex hull of an L shape drops the inner corner", () => {
  const l: Pt[] = [[0, 0], [10, 0], [10, 4], [4, 4], [4, 10], [0, 10]];
  const h = convexHull(l);
  assert.equal(h.length, 5);
  assert.ok(!h.some((p) => p[0] === 4 && p[1] === 4));
  assert.ok(signedArea(h) > 0);
});

test("reduceRing keeps at most max vertices and the big shape", () => {
  const circle: Pt[] = [];
  for (let k = 0; k < 24; k++) circle.push([Math.cos((k / 24) * Math.PI * 2) * 20, Math.sin((k / 24) * Math.PI * 2) * 20]);
  const r = reduceRing(circle, 8);
  assert.equal(r.length, 8);
  assert.ok(Math.abs(signedArea(r)) > 0.85 * Math.abs(signedArea(circle)));
  assert.equal(reduceRing(rect(0, 0, 5, 5), 8).length, 4);
});

test("buildLodTiles groups chunks, drops tiny buildings and keeps green areas", () => {
  const chunks = new Map<string, ChunkDoc>([
    ["0_0", chunk(0, 0, [
      { id: "w1", cat: "residential", h: 9, lv: null, outer: rect(10, 10, 20, 20) },
      { id: "w2", cat: "other", h: 6, lv: null, outer: rect(50, 10, 3, 3) },
    ], [{ id: "w9", kind: "park", ring: rect(100, 100, 40, 40) }, { id: "w8", kind: "square", ring: rect(0, 200, 30, 30) }])],
    ["1_1", chunk(1, 1, [{ id: "w3", cat: "religious", h: 20, lv: null, outer: rect(300, 300, 40, 30) }])],
    ["4_0", chunk(4, 0, [{ id: "w4", cat: "office", h: 30, lv: null, outer: rect(1010, 10, 20, 20) }])],
  ]);
  const tiles = buildLodTiles(chunks);
  assert.deepEqual([...tiles.keys()].sort(), ["0_0", "1_0"]);
  const t = tiles.get("0_0")!;
  assert.equal(t.buildings.length, 2, "w2 (9 m²) is below the minimum area");
  assert.ok(9 < MIN_LOD_AREA_M2);
  assert.equal(t.dropped, 1);
  assert.deepEqual(t.buildings.map((b) => b.sub).sort(), [0, 5]);
  assert.equal(t.areas.length, 1, "parks stay, squares go");
  assert.equal(t.triangles, prismTriangles(4) * 2 + 2);
});

test("buildLodTiles drops the smallest buildings to fit the triangle budget", () => {
  const blds: ChunkDoc["buildings"] = [];
  for (let k = 0; k < 2500; k++) blds.push({ id: `w${k}`, cat: "other", h: 9, lv: null, outer: rect((k % 50) * 6, Math.floor(k / 50) * 6, 5 + (k % 7) * 0.1, 6) });
  const t = buildLodTiles(new Map([["0_0", chunk(0, 0, blds)]])).get("0_0")!;
  assert.ok(t.triangles <= MAX_TILE_TRIANGLES);
  assert.ok(t.dropped > 0);
  const kept = Math.min(...t.buildings.map((b) => Math.abs(signedArea(b.ring))));
  assert.ok(kept >= 30 - 1e-6, "the largest footprints are kept");
});

test("encode/decode round trip and shared fixture", () => {
  assert.deepEqual(encodeLodTile(fixtureTile, 250), fixtureBin, "fixture bytes changed; regenerate both sides");
  const d = decodeLodTile(fixtureBin);
  assert.deepEqual(d.tile, fixtureTile.tile);
  assert.equal(d.buildings.length, fixtureTile.buildings.length);
  for (let k = 0; k < d.buildings.length; k++) {
    const a = d.buildings[k], b = fixtureTile.buildings[k];
    assert.equal(a.hash, b.hash); assert.equal(a.cat, b.cat); assert.equal(a.sub, b.sub);
    assert.equal(a.h, b.h); assert.equal(a.holes, b.holes);
    a.ring.forEach((p, i) => { assert.ok(Math.abs(p[0] - b.ring[i][0]) <= 0.05); assert.ok(Math.abs(p[1] - b.ring[i][1]) <= 0.05); });
  }
  assert.deepEqual(d.areas.map((a) => [a.kind, a.sub, a.ring.length]), fixtureTile.areas.map((a) => [a.kind, a.sub, a.ring.length]));
  assert.throws(() => decodeLodTile(Buffer.from("XXXX")));
});
