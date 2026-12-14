import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildContext, contextQuery, rectMinus, regionContains, regionRect, subtractRegion, CONTEXT_TILE_TRIANGLES } from "../src/context.ts";
import { buildLodTiles, prismTriangles } from "../src/lod.ts";
import { signedArea, type Pt } from "../src/geometry.ts";
import type { ChunkDoc, RegionConfig, BuildingDoc } from "../src/pipeline.ts";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
/** Region: ±~80 m around the world origin. Context: the whole mini fixture area. */
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0075, west: 28.9775, north: 41.0090, east: 28.9795 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
  context: { bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 } },
};
const sq = (x: number, z: number, s: number): Pt[] => [[x, z], [x + s, z], [x + s, z + s], [x, z + s]];
const building = (id: string, outer: Pt[]): BuildingDoc => ({ id, cat: "other", h: 9, lv: null, outer, use: "other", fr: 0, ld: null, el: true });

test("rectMinus returns the parts of a rectangle outside the hole", () => {
  const a = { minX: 0, minZ: 0, maxX: 10, maxZ: 10 };
  assert.deepEqual(rectMinus(a, { minX: 20, minZ: 0, maxX: 30, maxZ: 10 }), [a]);
  assert.deepEqual(rectMinus(a, { minX: -5, minZ: -5, maxX: 15, maxZ: 15 }), []);
  const ring = rectMinus(a, { minX: 2, minZ: 2, maxX: 8, maxZ: 8 });
  assert.equal(ring.length, 4);
  const area = ring.reduce((s, r) => s + (r.maxX - r.minX) * (r.maxZ - r.minZ), 0);
  assert.equal(area, 100 - 36);
  // Hole over the right half: one rectangle, the left half.
  assert.deepEqual(rectMinus(a, { minX: 5, minZ: -1, maxX: 11, maxZ: 11 }), [{ minX: 0, minZ: 0, maxX: 5, maxZ: 10 }]);
});

test("regionContains honours bbox and mask", () => {
  const inside = regionContains(cfg);
  assert.ok(inside([0, 0]));
  assert.ok(!inside([500, 0]));
  const masked = regionContains({ ...cfg, mask: [[41.0082, 28.9775], [41.0090, 28.9775], [41.0090, 28.9795], [41.0082, 28.9795]] });
  assert.ok(!masked([0, 30])); // south half of the bbox is outside the mask
  assert.ok(masked([0, -30]));
});

test("subtractRegion drops what the region draws and cuts the sea at its bbox", () => {
  const r = regionRect(cfg);
  const doc: ChunkDoc = {
    schema: 5, chunk: [0, 0],
    buildings: [building("in", sq(10, 10, 10)), building("out", sq(200, 10, 10)), building("tiny", sq(200, 100, 3))],
    roads: [{ id: "w1", cls: "residential", w: 6, pts: [[0, 0], [200, 0]] }],
    areas: [
      { id: "p1", kind: "park", ring: sq(10, 30, 20) },
      { id: "p2", kind: "park", ring: sq(150, 150, 20) },
      { id: "sea0", kind: "water", ring: sq(0, 0, 250) },
    ],
    points: [{ kind: "tree", p: [200, 200] }],
  };
  const out = subtractRegion(new Map([["0_0", doc]]), cfg).get("0_0")!;
  assert.deepEqual(out.buildings.map((b) => b.id), ["out"]);
  assert.equal(out.roads.length, 0);
  assert.equal(out.points.length, 0);
  assert.deepEqual(out.areas.filter((a) => a.kind === "park").map((a) => a.id), ["p2"]);
  const sea = out.areas.filter((a) => a.id === "sea0");
  const seaArea = sea.reduce((s, a) => s + signedArea(a.ring), 0);
  const holeArea = (Math.min(r.maxX, 250) - Math.max(r.minX, 0)) * (Math.min(r.maxZ, 250) - Math.max(r.minZ, 0));
  assert.ok(Math.abs(seaArea - (250 * 250 - holeArea)) < 1, `${seaArea}`);
  for (const a of sea) assert.ok(signedArea(a.ring) > 0);
});

test("buildContext keeps only buildings outside the region", () => {
  const { tiles, buildings } = buildContext(mini, cfg, "mini.context.osm.json");
  assert.ok(buildings >= 1);
  const all = [...tiles.values()].flatMap((t) => t.buildings);
  assert.equal(all.length, buildings);
  // w101 (centre ≈ (20, -15) m) lies in the region and is drawn by it, not by the context.
  for (const t of tiles.values()) for (const b of t.buildings) {
    const c = b.ring.reduce((s, p) => [s[0] + p[0] / b.ring.length, s[1] + p[1] / b.ring.length], [0, 0]);
    assert.ok(!regionContains(cfg)(c as Pt));
  }
  assert.throws(() => buildContext(mini, { ...cfg, context: undefined }, "x"));
});

test("context tiles use the smaller triangle budget", () => {
  const many: BuildingDoc[] = [];
  for (let k = 0; k < 600; k++) many.push(building(`b${k}`, sq((k % 25) * 10, Math.floor(k / 25) * 10, 8)));
  const chunks = new Map([["0_0", { schema: 5, chunk: [0, 0], buildings: many, roads: [], areas: [], points: [] } as ChunkDoc]]);
  const tile = [...buildLodTiles(chunks, 1000).values()][0];
  assert.ok(tile.triangles <= 1000);
  assert.equal(tile.buildings.length, Math.floor(1000 / prismTriangles(4)));
  assert.ok(CONTEXT_TILE_TRIANGLES < 20_000);
});

test("context query asks for buildings, coast and green only", () => {
  const q = contextQuery(cfg);
  assert.ok(q.includes('way["building"](41.003,28.966,41.013,28.984)'));
  assert.ok(q.includes("coastline"));
  assert.ok(!q.includes("highway"));
  assert.ok(!q.includes("node["));
});

test("manifest carries the region mask in metres, within the client's limit", async () => {
  const { buildRegion, MAX_MASK_POINTS } = await import("../src/pipeline.ts");
  const mask: Array<[number, number]> = [[41.0075, 28.9775], [41.0090, 28.9775], [41.0090, 28.9795], [41.0075, 28.9795]];
  const { manifest } = buildRegion(mini, { ...cfg, mask }, "mini.osm.json");
  assert.equal(manifest.mask_m!.length, 4);
  assert.ok(manifest.mask_m!.every(([x, z]) => Math.abs(x) < 120 && Math.abs(z) < 120));
  assert.equal(buildRegion(mini, cfg, "mini.osm.json").manifest.mask_m, undefined);
  const big = Array.from({ length: MAX_MASK_POINTS + 1 }, (_, k): [number, number] => [41.008 + 0.001 * Math.sin(k), 28.978 + 0.001 * Math.cos(k)]);
  assert.throws(() => buildRegion(mini, { ...cfg, mask: big }, "mini.osm.json"));
});

test("context tiles are 2 km and round-trip through ICL1", async () => {
  const { encodeLodTile, decodeLodTile } = await import("../src/lod.ts");
  const { CONTEXT_TILE_CHUNKS } = await import("../src/context.ts");
  const doc = { schema: 5, chunk: [9, -3], buildings: [building("a", sq(2300, -700, 20))], roads: [], areas: [], points: [] } as ChunkDoc;
  const tiles = buildLodTiles(new Map([["9_-3", doc]]), CONTEXT_TILE_TRIANGLES, CONTEXT_TILE_CHUNKS);
  const t = [...tiles.values()][0];
  assert.deepEqual(t.tile, [1, -1]);
  assert.equal(t.buildings[0].sub, (-3 + 8) * 8 + (9 - 8));
  const back = decodeLodTile(encodeLodTile(t, 250));
  assert.equal(back.tileChunks, 8);
  for (const [x, z] of back.buildings[0].ring) assert.ok(x >= 2299.9 && x <= 2320.1 && z >= -700.1 && z <= -679.9, `${x},${z}`);
});
