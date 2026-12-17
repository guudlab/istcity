import { test } from "node:test";
import assert from "node:assert/strict";
import {
  useOf, isEligible, keepsName, frontage, distToSegment, nearestDistance, SegmentGrid, LANDMARK_DIST_CAP_M, type RoadSeg,
} from "../src/property.ts";
import type { Pt } from "../src/geometry.ts";

test("use classes and GDD §3 eligibility", () => {
  assert.equal(useOf("religious", false), "landmark");
  assert.equal(useOf("historic", false), "landmark");
  assert.equal(useOf("public", false), "landmark");
  assert.equal(useOf("residential", true), "landmark", "a landmarks.json entry is always a landmark");
  assert.equal(useOf("residential", false), "residential");
  for (const c of ["commercial", "retail", "hotel"] as const) assert.equal(useOf(c, false), "retail");
  assert.equal(useOf("office", false), "office");
  assert.equal(useOf("industrial", false), "other");
  assert.equal(useOf("other", false), "other");
  assert.ok(isEligible("residential", "residential"));
  assert.ok(isEligible("retail", "hotel"));
  assert.ok(isEligible("office", "office"));
  assert.ok(isEligible("other", "other"), "generic building=yes lot");
  assert.ok(!isEligible("other", "industrial"));
  assert.ok(!isEligible("landmark", "religious"));
});

test("names ship only on buildings that can never be sold (§22.1)", () => {
  assert.equal(keepsName(true), false);
  assert.equal(keepsName(false), true);
});

test("distance to a segment clamps to its ends", () => {
  assert.equal(distToSegment([5, 3], [0, 0], [10, 0]), 3);
  assert.equal(distToSegment([-4, 3], [0, 0], [10, 0]), 5);
  assert.equal(distToSegment([1, 1], [0, 0], [0, 0]), Math.SQRT2);
});

// A 20 × 10 m building whose south edge (z = 10) runs along an east-west road at z = 18.
const box: Pt[] = [[0, 0], [20, 0], [20, 10], [0, 10]];
const road = (z: number, w = 10): RoadSeg => ({ a: [-50, z], b: [50, z], w });

test("frontage is the longest edge along a main road", () => {
  assert.equal(frontage(box, [road(18)]), 20, "edge 8 m from the centreline: 5 + 8 m reach");
  assert.equal(frontage(box, [road(24)]), 0, "14 m away: too far");
  assert.equal(frontage(box, [road(20)]), 20, "10 m off a 10 m road: within 5 + 8 m");
  assert.equal(frontage(box, [road(20, 2)]), 0, "a narrow road reaches less far (1 + 8 m)");
  const ns: RoadSeg = { a: [26, -50], b: [26, 50], w: 10 };
  assert.equal(frontage(box, [ns]), 10, "east edge along a north-south road");
  assert.equal(frontage(box, [road(18), ns]), 20, "the longer of the two");
  const diagonal: RoadSeg = { a: [-10, 30], b: [30, -10], w: 10 };
  assert.equal(frontage(box, [diagonal]), 0, "45° roads do not count");
  assert.equal(frontage(box, []), 0);
});

test("segment grid finds the nearby roads only", () => {
  const g = new SegmentGrid(50);
  const near = road(18), far: RoadSeg = { a: [500, 500], b: [600, 500], w: 10 };
  g.add(near); g.add(far);
  assert.deepEqual(g.near(box), [near]);
  assert.equal(frontage(box, g.near(box)), 20);
});

test("nearest landmark distance, capped, null without landmarks", () => {
  assert.equal(nearestDistance([0, 0], [[30, 40], [100, 0]]), 50);
  assert.equal(nearestDistance([0, 0], [[1e6, 0]]), LANDMARK_DIST_CAP_M);
  assert.equal(nearestDistance([0, 0], []), null);
});
