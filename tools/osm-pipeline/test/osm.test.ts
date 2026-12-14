import { test } from "node:test";
import assert from "node:assert/strict";
import { assembleRings, OsmIndex, extractBuildings, extractRoads , areaKind, pointKind } from "../src/osm.ts";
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

test("area and point kinds", () => {
  assert.equal(areaKind({ leisure: "park" }), "park");
  assert.equal(areaKind({ landuse: "cemetery" }), "cemetery");
  assert.equal(areaKind({ place: "square" }), "square");
  assert.equal(areaKind({ natural: "water" }), "water");
  assert.equal(areaKind({ leisure: "park", building: "yes" }), null);
  assert.equal(areaKind({ highway: "pedestrian" }), null, "a pedestrian street is a road, not an area");
  assert.equal(pointKind({ natural: "tree" }), "tree");
  assert.equal(pointKind({ highway: "crossing" }), "crossing");
  assert.equal(pointKind({ highway: "bus_stop" }), null);
});

test("a tagged node keeps its tags when out skel lists it again", async () => {
  const { OsmIndex, extractPoints } = await import("../src/osm.ts");
  const idx = new OsmIndex({ elements: [
    { type: "node", id: 1, lat: 41, lon: 29, tags: { highway: "crossing" } },
    { type: "node", id: 1, lat: 41, lon: 29 },
  ] } as any);
  assert.equal(extractPoints(idx).length, 1);
});
