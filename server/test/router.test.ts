import { test } from "node:test";
import assert from "node:assert/strict";
import { matchParts, Router, splitPath, stripPrefix } from "../src/http/router.ts";
import { HttpError, json } from "../src/http/responses.ts";

test("stripPrefix removes Supabase function prefixes only at segment boundaries", () => {
  assert.equal(stripPrefix("/api/v1/health"), "/v1/health");
  assert.equal(stripPrefix("/functions/v1/api/v1/health"), "/v1/health");
  assert.equal(stripPrefix("/api"), "/");
  assert.equal(stripPrefix("/apiary/v1"), "/apiary/v1");
  assert.equal(stripPrefix("/v1/health"), "/v1/health");
});

test("splitPath drops empty segments and decodes", () => {
  assert.deepEqual(splitPath("//v1/properties/a%20b/"), ["v1", "properties", "a b"]);
  assert.deepEqual(splitPath("/v1/%E0%A4%A"), ["v1", "%E0%A4%A"]);
});

test("matchParts captures parameters and rejects length or literal mismatch", () => {
  assert.deepEqual(matchParts(["v1", "properties", ":id"], ["v1", "properties", "x"]), { id: "x" });
  assert.equal(matchParts(["v1", "properties", ":id"], ["v1", "properties"]), null);
  assert.equal(matchParts(["v1", "zones"], ["v1", "zonez"]), null);
});

test("router: 200, 404, 405, HEAD, HttpError and unexpected errors", async () => {
  const r = new Router()
    .on("GET", "/v1/items/:id", (_req, p) => json({ id: p.id }))
    .on("GET", "/v1/boom", () => { throw new HttpError("unauthenticated", "nope"); })
    .on("GET", "/v1/crash", () => { throw new Error("bug"); });
  const get = (path: string, method = "GET") => r.handle(new Request(`http://x${path}`, { method }));

  const ok = await get("/api/v1/items/7");
  assert.equal(ok.status, 200);
  assert.deepEqual(await ok.json(), { id: "7" });
  assert.equal(ok.headers.get("content-type"), "application/json; charset=utf-8");

  assert.equal((await get("/v1/nothing")).status, 404);
  const wrong = await get("/v1/items/7", "POST");
  assert.equal(wrong.status, 405);
  assert.equal(((await wrong.json()) as { error: { code: string } }).error.code, "method_not_allowed");

  const head = await get("/v1/items/7", "HEAD");
  assert.equal(head.status, 200);
  assert.equal(await head.text(), "");

  const boom = await get("/v1/boom");
  assert.equal(boom.status, 401);
  assert.deepEqual(await boom.json(), { error: { code: "unauthenticated", message: "nope" } });

  const orig = console.error;
  console.error = () => {};
  try {
    const crash = await get("/v1/crash");
    assert.equal(crash.status, 500);
    assert.equal(((await crash.json()) as { error: { message: string } }).error.message, "internal error");
  } finally {
    console.error = orig;
  }
});
