import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { isSiteTags, siteAt, extractSites, siteQuery, MAX_SITE_AREA_M2 } from "../src/sites.ts";
import { OsmIndex } from "../src/osm.ts";
import { project } from "../src/geo.ts";
import { buildRegion, overpassQuery, type RegionConfig } from "../src/pipeline.ts";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
};

/** Adds a closed way with `tags` around the lat/lon box. */
function addArea(els: Array<Record<string, unknown>>, id: number, box: [number, number, number, number], tags: Record<string, string>): void {
  const [s, w, n, e] = box;
  [[s, w], [s, e], [n, e], [n, w]].forEach(([lat, lon], k) => els.push({ type: "node", id: id * 10 + k, lat, lon }));
  els.push({ type: "way", id, nodes: [id * 10, id * 10 + 1, id * 10 + 2, id * 10 + 3, id * 10], tags });
}

test("isSiteTags: grounds of palaces, museums, mosques, schools, hospitals; never buildings", () => {
  assert.equal(isSiteTags({ historic: "palace" }), true);
  assert.equal(isSiteTags({ amenity: "place_of_worship", religion: "muslim" }), true);
  assert.equal(isSiteTags({ landuse: "religious" }), true);
  assert.equal(isSiteTags({ tourism: "museum" }), true);
  assert.equal(isSiteTags({ amenity: "school", building: "yes" }), false);
  assert.equal(isSiteTags({ amenity: "school", building: "no" }), true);
  assert.equal(isSiteTags({ tourism: "attraction" }), false);
  assert.equal(isSiteTags({ leisure: "park" }), false);
});

test("siteQuery is part of the Overpass query", () => {
  assert.match(siteQuery("(1,2,3,4)"), /way\["historic"~"\^\(palace\|castle/);
  assert.ok(overpassQuery(cfg).includes(siteQuery(`(${cfg.bbox.south},${cfg.bbox.west},${cfg.bbox.north},${cfg.bbox.east})`)));
});

test("extractSites drops areas above the size cap; siteAt finds the containing site", () => {
  const els: Array<Record<string, unknown>> = [];
  addArea(els, 901, [41.0080, 28.9780, 41.0090, 28.9795], { historic: "palace" });
  addArea(els, 902, [40.99, 28.95, 41.03, 29.00], { landuse: "religious" }); // ~17 km²
  const sites = extractSites(new OsmIndex({ elements: els } as never));
  assert.deepEqual(sites.map((s) => s.id), ["w901"]);
  assert.ok(MAX_SITE_AREA_M2 < 17e6);
  assert.equal(siteAt(project(41.0085, 28.9787), sites)?.id, "w901");
  assert.equal(siteAt(project(41.0100, 28.9787), sites), null);
});

test("buildings inside landmark grounds become landmarks and are not eligible", () => {
  const els = (mini.elements as Array<Record<string, unknown>>).map((e) => ({ ...e }));
  // w101 sits around (41.00833, 28.97864): put palace grounds around it.
  addArea(els, 903, [41.0080, 28.9780, 41.0090, 28.9795], { historic: "palace", name: "Saray" });
  const { manifest, chunks } = buildRegion({ osm3s: mini.osm3s, elements: els } as never, cfg, "mini.osm.json");
  const all = [...chunks.values()].flatMap((c) => c.buildings);
  const w101 = all.find((b) => b.id === "w101")!;
  assert.equal(w101.use, "landmark");
  assert.equal(w101.el, false);
  assert.equal(w101.ld, 0);
  assert.equal(manifest.stats.in_site, 1);
  const base = buildRegion(mini, cfg, "mini.osm.json");
  assert.equal(base.manifest.stats.in_site, 0);
  assert.notEqual([...base.chunks.values()].flatMap((c) => c.buildings).find((b) => b.id === "w101")!.use, "landmark");
});
