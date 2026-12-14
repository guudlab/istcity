import { test } from "node:test";
import assert from "node:assert/strict";
import { chunkOf, chunkKey, splitSegmentAtGrid, splitPolylineByChunk } from "../src/chunking.ts";

test("chunkOf floors toward negative infinity", () => {
  assert.deepEqual(chunkOf([0, 0], 250), [0, 0]);
  assert.deepEqual(chunkOf([249.99, 250], 250), [0, 1]);
  assert.deepEqual(chunkOf([-0.01, -250], 250), [-1, -1]);
  assert.equal(chunkKey([-1, 2]), "-1_2");
});

test("segment is cut at every grid line it crosses", () => {
  const pts = splitSegmentAtGrid([100, 10], [800, 10], 250);
  assert.deepEqual(pts.map((p) => p[0]), [100, 250, 500, 750, 800]);
  const diag = splitSegmentAtGrid([240, 240], [260, 260], 250);
  assert.equal(diag.length, 4); // x=250 and z=250 at the same t
  const pieces = splitPolylineByChunk([[240, 240], [260, 260]], 250);
  assert.deepEqual(pieces.map((p) => p.chunk), [[0, 0], [1, 1]]);
});

test("polyline pieces per chunk", () => {
  const pieces = splitPolylineByChunk([[200, 0], [300, 0]], 250);
  assert.deepEqual(pieces.map((p) => p.chunk), [[0, 0], [1, 0]]);
  assert.deepEqual(pieces[0].pts, [[200, 0], [250, 0]]);
  assert.deepEqual(pieces[1].pts, [[250, 0], [300, 0]]);
});
