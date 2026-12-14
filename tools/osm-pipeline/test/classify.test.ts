import { test } from "node:test";
import assert from "node:assert/strict";
import { classify, resolveHeight, parseMetres, parseLevels, fnv1a, formatAddress, LEVEL_HEIGHT_M, ROOF_ALLOWANCE_M, MIN_HEIGHT_M, MAX_HEIGHT_M , formOf } from "../src/classify.ts";

test("classification precedence", () => {
  assert.equal(classify({ building: "mosque" }), "religious");
  assert.equal(classify({ building: "yes", amenity: "place_of_worship" }), "religious");
  assert.equal(classify({ building: "yes", historic: "monument" }), "historic");
  assert.equal(classify({ building: "yes", tourism: "museum" }), "historic");
  assert.equal(classify({ building: "school" }), "public");
  assert.equal(classify({ building: "yes", tourism: "hotel" }), "hotel");
  assert.equal(classify({ building: "office" }), "office");
  assert.equal(classify({ building: "retail" }), "retail");
  assert.equal(classify({ building: "yes", shop: "carpet" }), "commercial");
  assert.equal(classify({ building: "warehouse" }), "industrial");
  assert.equal(classify({ building: "apartments" }), "residential");
  assert.equal(classify({ building: "yes" }), "other");
});

test("parse helpers", () => {
  assert.equal(parseMetres("12"), 12);
  assert.equal(parseMetres("12.5 m"), 12.5);
  assert.equal(parseMetres("12,5"), 12.5);
  assert.equal(parseMetres("tall"), null);
  assert.equal(parseMetres("40'"), null);
  assert.equal(parseLevels("3"), 3);
  assert.equal(parseLevels("0"), null);
});

test("height: tag beats levels beats default", () => {
  assert.deepEqual(resolveHeight("w1", { building: "yes", height: "20", "building:levels": "3" }, "other"), { h: 20, lv: 3, src: "height" });
  const lv = resolveHeight("w1", { building: "yes", "building:levels": "3" }, "other");
  assert.equal(lv.src, "levels");
  assert.equal(lv.h, Math.round((3 * LEVEL_HEIGHT_M + ROOF_ALLOWANCE_M) * 10) / 10);
  assert.equal(resolveHeight("w1", { building: "yes" }, "other").src, "default");
});

test("default heights are deterministic, jittered within ±15 %, and clamped", () => {
  const a = resolveHeight("w123", { building: "yes" }, "residential").h;
  assert.equal(resolveHeight("w123", { building: "yes" }, "residential").h, a);
  const base = 4 * LEVEL_HEIGHT_M;
  assert.ok(a >= base * 0.85 - 0.05 && a <= base * 1.15 + 0.05);
  assert.equal(resolveHeight("w1", { building: "yes", height: "500" }, "other").h, MAX_HEIGHT_M);
  assert.equal(resolveHeight("w1", { building: "yes", height: "1" }, "other").h, MIN_HEIGHT_M);
});

test("fnv1a known value", () => {
  assert.equal(fnv1a(""), 0x811c9dc5);
  assert.equal(fnv1a("a"), 0xe40c292c);
});

test("address formatting", () => {
  assert.equal(formatAddress({ "addr:street": "Divanyolu Cd.", "addr:housenumber": "12" }), "Divanyolu Cd. No:12");
  assert.equal(formatAddress({}), undefined);
});

test("formOf: religion beats the building tag; names help when religion is missing", () => {
  assert.equal(formOf({ building: "mosque" }), "mosque");
  assert.equal(formOf({ building: "church", religion: "muslim", name: "Küçük Ayasofya Camii" }), "mosque");
  assert.equal(formOf({ building: "yes", amenity: "place_of_worship", name: "Cankurtaran Mescidi" }), "mosque");
  assert.equal(formOf({ building: "yes", religion: "christian" }), "church");
  assert.equal(formOf({ building: "yes", amenity: "place_of_worship", name: "Surp Harutyun Ermeni Kilisesi" }), "church");
  assert.equal(formOf({ building: "synagogue" }), "synagogue");
  assert.equal(formOf({ building: "ruins" }), "ruins");
  assert.equal(formOf({ building: "roof" }), "canopy");
  assert.equal(formOf({ building: "yes", name: "Camii Sokak 3" }), "", "a street name is not a mosque");
  assert.equal(formOf({ building: "apartments" }), "");
});
