import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildRegion, type RegionConfig } from "../src/pipeline.ts";
import { exportBuildings, extractMahalleler, mahalleAt, ringToLonLat, EXPORT_FORMAT, mahalleIndex, turkishTitle } from "../src/export.ts";
import { project } from "../src/geo.ts";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
};

/** mini + one mahalle covering only the area east of lon 28.9775 (w101, w102; not r301). */
function withMahalle(): { osm3s: unknown; elements: Array<Record<string, unknown>> } {
  const els = [...(mini.elements as Array<Record<string, unknown>>)];
  const ring = [[41.004, 28.9775], [41.012, 28.9775], [41.012, 28.983], [41.004, 28.983]];
  ring.forEach(([lat, lon], k) => els.push({ type: "node", id: 9400 + k, lat, lon }));
  els.push({ type: "way", id: 9410, nodes: [9400, 9401, 9402, 9403, 9400] });
  els.push({ type: "relation", id: 9420, members: [{ type: "way", ref: 9410, role: "outer" }],
    tags: { type: "boundary", boundary: "administrative", admin_level: "8", name: "Sultanahmet Mahallesi" } });
  // An admin_level 6 boundary (ilçe) is not a mahalle.
  els.push({ type: "relation", id: 9421, members: [{ type: "way", ref: 9410, role: "outer" }],
    tags: { type: "boundary", boundary: "administrative", admin_level: "6", name: "Fatih" } });
  return { osm3s: mini.osm3s, elements: els };
}

test("extractMahalleler keeps admin_level 8 with normalised keys and closed lon/lat rings", () => {
  const ms = extractMahalleler(withMahalle());
  assert.equal(ms.length, 1);
  assert.equal(ms[0].key, "SULTANAHMET");
  assert.equal(ms[0].name, "Sultanahmet Mahallesi");
  assert.equal(ms[0].osm_id, "r9420");
  const outer = ms[0].polygons[0][0];
  assert.deepEqual(outer[0], outer[outer.length - 1]);
  assert.deepEqual(outer[0], [28.9775, 41.004], "GeoJSON order: lon, lat");
  assert.equal(mahalleAt(project(41.008, 28.98), ms)?.key, "SULTANAHMET");
  assert.equal(mahalleAt(project(41.008, 28.97), ms), null);
});

test("ringToLonLat closes the ring and round-trips the projection to ~1 cm", () => {
  const p = project(41.0083, 28.9786);
  const ll = ringToLonLat([p, [p[0] + 10, p[1]], [p[0] + 10, p[1] + 10]]);
  assert.equal(ll.length, 4);
  assert.deepEqual(ll[0], ll[3]);
  assert.ok(Math.abs(ll[0][0] - 28.9786) < 1e-7 && Math.abs(ll[0][1] - 41.0083) < 1e-7);
});

test("exportBuildings: header, mahalleler, one line per chunk building with the same ids and facts", () => {
  const raw = withMahalle();
  const { chunks, manifest } = buildRegion(raw, cfg, "mini.osm.json");
  const lines = exportBuildings(chunks, cfg, extractMahalleler(raw), { snapshot: "mini.osm.json", osm_timestamp: manifest.source.osm_base });
  const recs = lines.map((l) => JSON.parse(l));
  assert.deepEqual(recs[0], {
    type: "header", format: EXPORT_FORMAT, version: 1, region: "test", name: "Test", snapshot: "mini.osm.json",
    osm_timestamp: "2026-12-01T00:00:00Z", chunk_size_m: 250, buildings: 4, mahalleler: 1,
  });
  assert.equal(recs[1].type, "mahalle");
  const bs = recs.filter((r) => r.type === "building");
  const chunkBuildings = [...chunks.values()].flatMap((c) => c.buildings.map((b) => ({ b, chunk: c.chunk })));
  assert.deepEqual(bs.map((r) => r.id), chunkBuildings.map((x) => x.b.id).sort(), "same ids, sorted");
  for (const r of bs) {
    const { b, chunk } = chunkBuildings.find((x) => x.b.id === r.id)!;
    assert.deepEqual([r.cat, r.use, r.fr, r.ld, r.h, r.el], [b.cat, b.use, b.fr, b.ld, b.h, b.el], r.id);
    assert.deepEqual(r.chunk, chunk);
    assert.equal(r.polygon.length, 1 + (b.holes?.length ?? 0));
    assert.ok(r.area_m2 > 0);
    assert.equal(r.polygon[0].length, b.outer.length + 1);
  }
  const byId = Object.fromEntries(bs.map((r) => [r.id, r]));
  assert.equal(byId.w101.mahalle, "SULTANAHMET");
  assert.equal(byId.w102.mahalle, "SULTANAHMET");
  assert.equal(byId.r301.mahalle, null);
  // r301 has a hole: the exported area is outer minus hole.
  assert.equal(byId.r301.polygon.length, 2);
  // Deterministic: same input, same lines.
  assert.deepEqual(exportBuildings(chunks, cfg, extractMahalleler(raw), { snapshot: "mini.osm.json", osm_timestamp: manifest.source.osm_base }), lines);
});

test("mahalleIndex drops ' Mahallesi', title-cases the district and simplifies", () => {
  const sq: Array<[number, number]> = [[0, 0], [50, 0], [100, 0.5], [100, 100], [0, 100], [0, 0]];
  const doc = mahalleIndex([{ key: "ALEMDAR", name: "Alemdar Mahallesi", osm_id: "r1", outers: [sq], polygons: [] }], "FATİH");
  assert.equal(doc.district, "Fatih");
  assert.equal(doc.mahalleler[0].name, "Alemdar");
  assert.ok(doc.mahalleler[0].outers[0].length < sq.length * 2, "midpoint within tolerance removed");
  assert.equal(turkishTitle("BİNBİRDİREK"), "Binbirdirek");
});
