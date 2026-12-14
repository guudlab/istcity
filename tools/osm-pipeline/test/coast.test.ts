import { test } from "node:test";
import assert from "node:assert/strict";
import { joinChains, clipPolyline, seaRings, type Rect } from "../src/coast.ts";
import { signedArea, type Pt } from "../src/geometry.ts";

// z grows to the south: (x, z) = (east, south).
const R: Rect = { minX: 0, minZ: 0, maxX: 100, maxZ: 100 };

test("joinChains appends ways end to start and never reverses them", () => {
  assert.deepEqual(joinChains([[3, 4, 5], [1, 2, 3], [9, 8]]), [[1, 2, 3, 4, 5], [9, 8]]);
  assert.deepEqual(joinChains([[1, 2], [3, 2]]), [[1, 2], [3, 2]], "opposite directions stay apart");
  assert.deepEqual(joinChains([[1, 2, 3, 1]]), [[1, 2, 3, 1]], "closed island ring kept");
});

test("clipPolyline keeps the pieces inside the rectangle", () => {
  const pieces = clipPolyline([[-10, 50], [50, 50], [50, 150], [80, 150], [80, 50], [120, 50]], R);
  assert.equal(pieces.length, 2);
  assert.deepEqual(pieces[0], [[0, 50], [50, 50], [50, 100]]);
  assert.deepEqual(pieces[1], [[80, 100], [80, 50], [100, 50]]);
  assert.deepEqual(clipPolyline([[200, 200], [300, 300]], R), []);
});

test("a straight coast running south puts the sea on its west (right-hand) side", () => {
  // Walking south (z up), the right hand points west.
  const rings = seaRings([[[50, -10], [50, 110]]], R);
  assert.equal(rings.length, 1);
  assert.ok(Math.abs(signedArea(rings[0]) - 5000) < 1e-6, `area ${signedArea(rings[0])}`);
  for (const [x] of rings[0]) assert.ok(x <= 50);
});

test("the opposite direction gives the other half", () => {
  const rings = seaRings([[[50, 110], [50, -10]]], R);
  assert.equal(rings.length, 1);
  assert.ok(Math.abs(signedArea(rings[0]) - 5000) < 1e-6);
  for (const [x] of rings[0]) assert.ok(x >= 50);
});

test("a bay cutting in from the north edge and a corner coast", () => {
  // Coast enters at the north edge, loops south and leaves north again: water in the
  // loop when it runs clockwise (east side down... right hand inside).
  const bay: Pt[] = [[30, -5], [30, 60], [70, 60], [70, -5]];
  // Walking south at x=30 the right is west: that is land here, so the sea is outside
  // the loop. Reverse to get the bay.
  const out = seaRings([bay], R);
  assert.equal(out.length, 1);
  assert.ok(Math.abs(signedArea(out[0]) - (10000 - 40 * 60)) < 1e-6, `area ${signedArea(out[0])}`);
  const inBay = seaRings([[...bay].reverse()], R);
  assert.ok(Math.abs(signedArea(inBay[0]) - 40 * 60) < 1e-6, `area ${signedArea(inBay[0])}`);
  // Corner: coast from the east edge to the north edge cuts off a north-east sea.
  const corner = seaRings([[[101, 40], [60, 40], [60, -1]]], R);
  assert.equal(corner.length, 1);
  assert.ok(Math.abs(signedArea(corner[0]) - 40 * 40) < 1e-6, `area ${signedArea(corner[0])}`);
  const rest = seaRings([[[60, -1], [60, 40], [101, 40]]], R);
  assert.ok(Math.abs(signedArea(rest[0]) - (10000 - 1600)) < 1e-6, "reversed: the rest is sea");
});

test("two coasts close into one sea (a strait), islands and broken pieces are skipped", () => {
  // West shore runs north (sea east of it), east shore runs south (sea west of it).
  const rings = seaRings([[[30, 110], [30, -10]], [[70, -10], [70, 110]]], R);
  assert.equal(rings.length, 1);
  assert.ok(Math.abs(signedArea(rings[0]) - 40 * 100) < 1e-6, `area ${signedArea(rings[0])}`);
  assert.deepEqual(seaRings([[[40, 40], [60, 40], [60, 60], [40, 40]]], R), [], "island inside");
  assert.deepEqual(seaRings([[[50, -10], [50, 50]]], R), [], "coast ending inside");
});
