import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildRegion, overpassQuery, SCHEMA_VERSION, type RegionConfig, type ChunkDoc } from "../src/pipeline.ts";
import { signedArea } from "../src/geometry.ts";
import { CATEGORIES } from "../src/classify.ts";
import { normName, type FloorCounts } from "../src/districts.ts";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
};
const run = () => buildRegion(mini, cfg, "mini.osm.json");
const all = (chunks: Map<string, ChunkDoc>) => [...chunks.values()].flatMap((c) => c.buildings);

test("keeps valid buildings, drops tiny and out-of-bbox ones", () => {
  const { manifest, chunks } = run();
  const ids = all(chunks).map((b) => b.id).sort();
  assert.deepEqual(ids, ["r301", "w101", "w102", "w106"]);
  assert.equal(manifest.stats.dropped.too_small, 1);
  assert.equal(manifest.stats.dropped.outside_bbox, 1);
});

test("buildings land in the chunk of their centroid", () => {
  const { chunks } = run();
  // w101 centre ≈ (20, -15) m -> chunk (0, -1); w102 centre ≈ (267, 24) -> (1, 0); r301 ≈ (-80, -40) -> (-1, -1)
  const where = (id: string) => [...chunks.values()].find((c) => c.buildings.some((b) => b.id === id))!.chunk;
  assert.deepEqual(where("w101"), [0, -1]);
  assert.deepEqual(where("w102"), [1, 0]);
  assert.deepEqual(where("r301"), [-1, -1]);
});

test("winding: outer positive, holes negative; footprints are simplified", () => {
  const { chunks } = run();
  for (const b of all(chunks)) {
    assert.ok(signedArea(b.outer) > 0, b.id);
    for (const h of b.holes ?? []) assert.ok(signedArea(h) < 0, `${b.id} hole`);
  }
  const office = all(chunks).find((b) => b.id === "w106")!;
  assert.equal(office.outer.length, 4, "collinear vertex removed");
  const mosque = all(chunks).find((b) => b.id === "r301")!;
  assert.equal(mosque.holes?.length, 1);
  assert.ok(Math.abs(signedArea(mosque.outer) - 1600) < 2, `area ${signedArea(mosque.outer)}`);
});

test("descriptive fields: category, height, name, address", () => {
  const b = new Map(all(run().chunks).map((x) => [x.id, x]));
  assert.equal(b.get("r301")!.cat, "religious");
  assert.equal(b.get("r301")!.h, 25);
  assert.equal(b.get("w101")!.cat, "residential");
  assert.equal(b.get("w101")!.lv, 3);
  assert.equal(b.get("w101")!.name, undefined, "sellable building: real OSM name dropped (§22.1)");
  assert.equal(b.get("r301")!.name, "Test Camii", "landmark keeps its name");
  assert.equal(b.get("w101")!.addr, "Divanyolu Cd. No:12");
  assert.equal(b.get("w102")!.cat, "commercial");
  for (const x of b.values()) assert.ok(CATEGORIES.includes(x.cat));
});

test("names: only buildings that can never be sold keep them (§22.1)", () => {
  const r = run();
  for (const x of all(r.chunks)) if (x.el) assert.equal(x.name, undefined, x.id);
  assert.equal(r.manifest.stats.names_dropped, 1);
});

test("no game state leaks into chunk data", () => {
  // Descriptive facts only (§13.8): use, frontage, landmark distance, eligibility. No owner or price.
  const allowed = new Set(["id", "cat", "h", "lv", "outer", "holes", "name", "addr", "form", "lm", "use", "fr", "ld", "el"]);
  for (const b of all(run().chunks)) for (const k of Object.keys(b)) assert.ok(allowed.has(k), `unexpected field ${k}`);
});

test("roads are split at chunk borders", () => {
  const { chunks } = run();
  const pieces = [...chunks.values()].flatMap((c) => c.roads.map((r) => ({ c: c.chunk, r })));
  assert.equal(pieces.length, 2);
  assert.ok(pieces.every((p) => p.r.id === "w401" && p.r.cls === "primary" && p.r.w === 10));
});

test("manifest is consistent and the build is deterministic", () => {
  const a = run(), b = run();
  assert.equal(JSON.stringify(a.manifest), JSON.stringify(b.manifest));
  assert.equal(JSON.stringify([...a.chunks]), JSON.stringify([...b.chunks]));
  const m = a.manifest;
  assert.equal(m.schema, SCHEMA_VERSION);
  assert.equal(m.chunks.length, a.chunks.size);
  assert.equal(m.chunks.reduce((s, c) => s + c.buildings, 0), m.stats.buildings);
  assert.equal(m.source.osm_base, "2026-12-01T00:00:00Z");
  assert.match(m.attribution, /OpenStreetMap/);
  assert.ok(m.bounds_m.min_x < 0 && m.bounds_m.max_x > 0 && m.bounds_m.min_z < 0 && m.bounds_m.max_z > 0);
});

test("overpass query covers buildings, multipolygons and roads in the bbox", () => {
  const q = overpassQuery(cfg);
  assert.match(q, /way\["building"\]\(41\.003,28\.966,41\.013,28\.984\)/);
  assert.match(q, /relation\["building"\]\["type"="multipolygon"\]/);
  assert.match(q, /way\["highway"\]/);
});

test("ground areas are clipped to every chunk they touch", () => {
  const { chunks, manifest } = run();
  const pieces = [...chunks.values()].flatMap((c) => c.areas.map((a) => ({ chunk: c.chunk, a })));
  assert.deepEqual(pieces.map((p) => p.chunk).sort(), [[-1, 0], [0, 0]]);
  for (const { chunk, a } of pieces) {
    assert.equal(a.kind, "park");
    assert.equal(a.id, "w601");
    assert.ok(signedArea(a.ring) > 0);
    for (const [x, z] of a.ring) {
      assert.ok(x >= chunk[0] * 250 - 0.01 && x <= (chunk[0] + 1) * 250 + 0.01);
      assert.ok(z >= chunk[1] * 250 - 0.01 && z <= (chunk[1] + 1) * 250 + 0.01);
    }
  }
  const total = pieces.reduce((s, p) => s + signedArea(p.a.ring), 0);
  assert.ok(Math.abs(total - 1800) < 2, `clipped pieces add up to the park (${total})`);
  assert.equal(manifest.stats.areas.park, 1);
});

test("point features: trees, benches, lamps and crossings on vehicle roads only", () => {
  const { chunks, manifest } = run();
  const pts = [...chunks.values()].flatMap((c) => c.points);
  assert.deepEqual(pts.map((p) => p.kind).sort(), ["bench", "crossing", "lamp", "tree"]);
  const crossing = pts.find((p) => p.kind === "crossing")!;
  assert.equal(crossing.w, 10, "primary road width");
  assert.ok(Math.abs(crossing.a!) < 0.01 || Math.abs(crossing.a! - Math.PI) < 0.01, "road runs east-west");
  assert.equal(manifest.stats.points.crossing, 1, "the crossing on no road is dropped");
  assert.equal(pts.find((p) => p.kind === "tree")!.a, undefined);
});

test("region mask drops features outside the outline", () => {
  const masked: RegionConfig = { ...cfg, mask: [[41.003, 28.966], [41.013, 28.966], [41.013, 28.980], [41.003, 28.980]] };
  const { manifest, chunks } = buildRegion(mini, masked, "mini.osm.json");
  const ids = all(chunks).map((b) => b.id).sort();
  assert.deepEqual(ids, ["r301", "w101", "w106"], "w102 (x ≈ 267 m, lon ≈ 28.9816) is east of the mask");
  assert.equal(manifest.stats.dropped.outside_mask, 1);
  assert.equal(manifest.stats.dropped.outside_bbox, 1);
  for (const c of chunks.values()) for (const p of c.points) assert.ok(p.p[0] < 135, "points east of the mask are dropped");
});

test("buildings reaching beyond the chunk coordinate range are dropped", async () => {
  const { MAX_BUILDING_REACH_M } = await import("../src/pipeline.ts");
  assert.ok(MAX_BUILDING_REACH_M < 327.67);
  const { manifest } = run();
  assert.equal(manifest.stats.dropped.oversize, 0);
});

test("a coastline turns the water side of the region into sea pieces, mask or not", () => {
  // Coast running north along lon 28.982 (≈ 300 m east of the origin): water on the east.
  const coast = {
    elements: [
      ...mini.elements,
      { type: "node", id: 9001, lat: 41.0140, lon: 28.9820 },
      { type: "node", id: 9002, lat: 41.0080, lon: 28.9820 },
      { type: "node", id: 9003, lat: 41.0020, lon: 28.9820 },
      { type: "way", id: 9101, nodes: [9003, 9002], tags: { natural: "coastline" } },
      { type: "way", id: 9102, nodes: [9002, 9001], tags: { natural: "coastline" } },
    ],
  };
  const masked: RegionConfig = { ...cfg, mask: [[41.003, 28.966], [41.013, 28.966], [41.013, 28.980], [41.003, 28.980]] };
  const { manifest, chunks } = buildRegion(coast, masked, "coast.osm.json");
  assert.deepEqual(manifest.stats.sea, { rings: 1, pieces: 6 }, "one ring cut into the 6 chunks of the 170 m strip (z −534…578)");
  const sea = [...chunks.values()].flatMap((c) => c.areas.filter((a) => a.id === "sea0"));
  assert.equal(sea.length, 6);
  let area = 0;
  for (const a of sea) {
    assert.equal(a.kind, "water");
    assert.ok(signedArea(a.ring) > 0);
    for (const [x] of a.ring) assert.ok(x >= 297, "sea only east of the coast");
    area += signedArea(a.ring);
  }
  const b = manifest.bounds_m;
  assert.ok(Math.abs(area - (b.max_x - sea[0].ring.reduce((m, [x]) => Math.min(m, x), 1e9)) * (b.max_z - b.min_z)) < 50);
  assert.match(overpassQuery(cfg), /coastline/);
});

test("descriptive property facts per building (§13.8)", () => {
  const { manifest, chunks } = run();
  const byId = new Map(all(chunks).map((b) => [b.id, b]));
  const mosque = byId.get("r301")!;
  assert.equal(mosque.use, "landmark");
  assert.equal(mosque.el, false);
  assert.equal(mosque.ld, 0);
  for (const b of all(chunks)) {
    assert.ok(b.fr >= 0);
    if (b.use !== "landmark") assert.ok(b.ld !== null && b.ld > 0, `${b.id} has a landmark in the region`);
    assert.equal(b.el, b.use !== "landmark" && !(b.use === "other" && b.cat !== "other"));
  }
  const s = manifest.stats;
  assert.equal(Object.values(s.uses).reduce((a, n) => a + n, 0), s.buildings);
  assert.equal(s.eligible, all(chunks).filter((b) => b.el).length);
});

test("a café node inside a plain building=yes makes it commercial; tagged buildings keep theirs (§13.9)", () => {
  const els = (mini.elements as Array<Record<string, unknown>>).map((e) =>
    e.type === "way" && e.id === 101 ? { ...e, tags: { building: "yes" } } : e);
  els.push({ type: "node", id: 9201, lat: 41.008335, lon: 28.978638, tags: { amenity: "cafe", name: "Kahve" } });
  els.push({ type: "node", id: 9202, lat: 41.007985, lon: 28.981588, tags: { tourism: "hotel" } }); // inside w102 (shop)
  const { manifest, chunks } = buildRegion({ elements: els }, cfg, "poi.osm.json");
  const byId = new Map(all(chunks).map((b) => [b.id, b]));
  assert.equal(byId.get("w101")!.cat, "commercial");
  assert.equal(byId.get("w101")!.use, "retail");
  assert.equal(byId.get("w102")!.cat, "commercial", "already categorised by its own shop tag");
  assert.equal(manifest.stats.poi_categorised, 1);
  assert.equal(manifest.stats.categories.other, 0);
  assert.match(overpassQuery(cfg), /node\["shop"\]/);
});

test("İBB floor statistics set default heights inside an OSM neighbourhood (§13.9)", () => {
  // A neighbourhood relation around the whole mini area; w101 loses its levels tag.
  const ring = [[41.004, 28.967], [41.012, 28.967], [41.012, 28.983], [41.004, 28.983]];
  const els = (mini.elements as Array<Record<string, unknown>>).map((e) =>
    e.type === "way" && e.id === 101 ? { ...e, tags: { building: "apartments" } } : e);
  ring.forEach(([lat, lon], k) => els.push({ type: "node", id: 9300 + k, lat, lon }));
  els.push({ type: "way", id: 9310, nodes: [9300, 9301, 9302, 9303, 9300] });
  els.push({ type: "relation", id: 9320, members: [{ type: "way", ref: 9310, role: "outer" }],
    tags: { type: "boundary", boundary: "administrative", admin_level: "8", name: "Sultanahmet Mahallesi" } });
  const floors = new Map([[normName("SULTAN AHMET"), [0, 0, 10] as FloorCounts]]);
  const { manifest, chunks } = buildRegion({ elements: els }, cfg, "ibb.osm.json", {}, floors);
  const w101 = all(chunks).find((b) => b.id === "w101")!;
  assert.ok(w101.h >= 10 * 3.2 && w101.h <= 19 * 3.2 + 1, `height ${w101.h}`);
  assert.equal(w101.lv, null, "estimated floors are not shown as a fact");
  assert.ok(manifest.stats.height_source.district >= 1);
  assert.deepEqual(manifest.stats.districts_used, ["SULTANAHMET"]);
  assert.match(manifest.attribution, /İBB Açık Veri/);
  assert.equal(run().manifest.attribution, "© OpenStreetMap contributors", "no İBB credit when unused");
  assert.match(overpassQuery(cfg), /admin_level/);
});
