import { test } from "node:test";
import assert from "node:assert/strict";
import { assembleRings, OsmIndex, extractBuildings, extractRoads } from "../src/osm.ts";
import { readFileSync } from "node:fs";

const mini = JSON.parse(readFileSync(new URL("./fixtures/mini.osm.json", import.meta.url), "utf8"));

test("assembleRings joins segments in any direction", () => {
  const { rings, unclosed } = assembleRings([[1, 2, 3], [1, 4, 3]]);
  assert.equal(unclosed, 0);
  assert.equal(rings.length, 1);
  assert.equal(rings[0][0], rings[0][rings[0].length - 1]);
  assert.equal(rings[0].length, 5);
});

test("assembleRings reports unclosed chains", () => {
  assert.equal(assembleRings([[1, 2, 3]]).unclosed, 1);
});

test("extractBuildings finds ways and multipolygons, ignores building=no", () => {
  const { polygons } = extractBuildings(new OsmIndex(mini));
  const ids = polygons.map((p) => p.id).sort();
  assert.ok(ids.includes("w101") && ids.includes("r301"));
  assert.ok(!ids.includes("w105"));
  const mosque = polygons.find((p) => p.id === "r301")!;
  assert.equal(mosque.outers.length, 1);
  assert.equal(mosque.inners.length, 1);
});

test("extractRoads keeps known highway classes", () => {
  const roads = extractRoads(new OsmIndex(mini));
  assert.deepEqual(roads.map((r) => r.id), ["w401"]);
});
