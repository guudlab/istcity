import { test } from "node:test";
import assert from "node:assert/strict";
import {
  signedArea, centroid, openAndDedupe, withWinding, simplifyLine, simplifyRing,
  removeCollinear, isSelfIntersecting, pointInRing, roundRing, clipRingToRect, type Ring,
} from "../src/geometry.ts";

const square: Ring = [[0, 0], [10, 0], [10, 10], [0, 10]];

test("signed area and winding", () => {
  assert.equal(signedArea(square), 100);
  assert.equal(signedArea([...square].reverse()), -100);
  assert.equal(signedArea(withWinding([...square].reverse(), true)), 100);
  assert.equal(signedArea(withWinding(square, false)), -100);
});

test("centroid of square and L-shape", () => {
  assert.deepEqual(centroid(square), [5, 5]);
  const L: Ring = [[0, 0], [20, 0], [20, 10], [10, 10], [10, 20], [0, 20]];
  const [cx, cz] = centroid(L);
  assert.ok(Math.abs(cx - 25 / 3) < 1e-9 && Math.abs(cz - 25 / 3) < 1e-9);
});

test("openAndDedupe removes closing point and duplicates", () => {
  assert.deepEqual(openAndDedupe([[0, 0], [0, 0], [1, 0], [1, 1], [0, 0]]), [[0, 0], [1, 0], [1, 1]]);
});

test("simplifyLine keeps corners, drops small wiggles", () => {
  const line: Array<[number, number]> = [[0, 0], [5, 0.1], [10, 0], [10, 10]];
  assert.deepEqual(simplifyLine(line, 0.3), [[0, 0], [10, 0], [10, 10]]);
});

test("simplifyRing removes collinear midpoint and keeps the rectangle", () => {
  const r: Ring = [[0, 0], [10, 0], [20, 0], [20, 10], [0, 10]];
  const s = simplifyRing(r, 0.3);
  assert.equal(s.length, 4);
  assert.equal(Math.abs(signedArea(s)), 200);
});

test("removeCollinear never goes below a triangle", () => {
  assert.equal(removeCollinear([[0, 0], [1, 0], [2, 0], [3, 0]], 0.3).length, 3);
});

test("self-intersection detection", () => {
  assert.equal(isSelfIntersecting(square), false);
  assert.equal(isSelfIntersecting([[0, 0], [10, 10], [10, 0], [0, 10]]), true);
});

test("point in ring", () => {
  assert.ok(pointInRing([5, 5], square));
  assert.ok(!pointInRing([15, 5], square));
});

test("roundRing rounds to centimetres", () => {
  assert.deepEqual(roundRing([[1.23456, -2.34567]]), [[1.23, -2.35]]);
});

test("clipRingToRect keeps the inside part", () => {
  const sq: [number, number][] = [[-10, -10], [10, -10], [10, 10], [-10, 10]];
  const c = clipRingToRect(sq, 0, 0, 100, 100);
  assert.equal(Math.round(signedArea(c)), 100);
  assert.deepEqual(clipRingToRect(sq, 50, 50, 60, 60), []);
  assert.equal(Math.round(signedArea(clipRingToRect(sq, -100, -100, 100, 100))), 400);
});
