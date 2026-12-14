import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { project, unproject, haversineM, WORLD_ORIGIN } from "../src/geo.ts";

const fixture = JSON.parse(readFileSync(new URL("./fixtures/geo_projection.json", import.meta.url), "utf8"));

test("origin projects to (0, 0)", () => {
  assert.deepEqual(project(WORLD_ORIGIN.lat, WORLD_ORIGIN.lon), [0, 0]);
});

test("north is -z and east is +x", () => {
  const [x1, z1] = project(WORLD_ORIGIN.lat + 0.001, WORLD_ORIGIN.lon);
  assert.ok(z1 < 0 && Math.abs(x1) < 1e-9);
  const [x2, z2] = project(WORLD_ORIGIN.lat, WORLD_ORIGIN.lon + 0.001);
  assert.ok(x2 > 0 && Math.abs(z2) < 1e-9);
});

test("matches shared fixture to 1 mm", () => {
  for (const p of fixture.points) {
    const [x, z] = project(p.lat, p.lon);
    assert.ok(Math.abs(x - p.x) <= fixture.tolerance_m && Math.abs(z - p.z) <= fixture.tolerance_m, `${p.lat},${p.lon}`);
  }
});

test("distances agree with haversine within 0.1 % inside 10 km", () => {
  for (const p of fixture.points) {
    const [x, z] = project(p.lat, p.lon);
    const planar = Math.hypot(x, z);
    const gc = haversineM(WORLD_ORIGIN.lat, WORLD_ORIGIN.lon, p.lat, p.lon);
    if (gc < 1) continue;
    assert.ok(Math.abs(planar - gc) / gc < 0.001, `${p.lat},${p.lon}: ${planar} vs ${gc}`);
  }
});

test("unproject inverts project", () => {
  for (const p of fixture.points) {
    const [lat, lon] = unproject(...project(p.lat, p.lon));
    assert.ok(Math.abs(lat - p.lat) < 1e-10 && Math.abs(lon - p.lon) < 1e-10);
  }
});
