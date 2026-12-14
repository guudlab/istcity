import { test } from "node:test";
import assert from "node:assert/strict";
import { createApp, requirePlayer, type AppDeps } from "../src/app.ts";
import { loadConfig } from "../src/config.ts";
import { HttpError } from "../src/http/responses.ts";
import { claims, makeKey, NOW, signToken, staticResolver } from "./helpers.ts";

const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co/", API_VERSION: "test" } as Record<string, string>)[n]);

test("loadConfig derives issuer and JWKS URL and validates SUPABASE_URL", () => {
  assert.equal(config.supabaseUrl, "https://example.supabase.co");
  assert.equal(config.issuer, "https://example.supabase.co/auth/v1");
  assert.equal(config.jwksUrl, "https://example.supabase.co/auth/v1/.well-known/jwks.json");
  assert.equal(config.audience, "authenticated");
  assert.throws(() => loadConfig(() => undefined), /SUPABASE_URL is not set/);
  assert.throws(() => loadConfig(() => "ftp://x"), /http\(s\)/);
});

test("GET /v1/health is public and reports the version", async () => {
  const k = await makeKey("ES256", "k");
  const app = createApp({ config, keys: staticResolver([k]), db: null });
  const res = await app(new Request("http://x/api/v1/health"));
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true, version: "test", db: false, snapshots: [] });
  assert.equal((await app(new Request("http://x/v1/health", { method: "POST" }))).status, 405);
});

test("requirePlayer accepts a valid token and maps the anonymous flag", async () => {
  const k = await makeKey("ES256", "k");
  const deps: AppDeps = { config, keys: staticResolver([k]), db: null, now: () => NOW };
  const anon = await requirePlayer(new Request("http://x/", { headers: { authorization: `Bearer ${await signToken(k, claims())}` } }), deps);
  assert.deepEqual(anon, { userId: "00000000-0000-4000-8000-000000000001", isAnonymous: true });
  const full = await requirePlayer(new Request("http://x/", { headers: { authorization: `Bearer ${await signToken(k, claims({ is_anonymous: false }))}` } }), deps);
  assert.equal(full.isAnonymous, false);
});

test("requirePlayer refuses missing, expired and forged tokens with 401 codes", async () => {
  const k = await makeKey("ES256", "k");
  const deps: AppDeps = { config, keys: staticResolver([k]), db: null, now: () => NOW };
  const call = async (auth?: string) => requirePlayer(new Request("http://x/", auth ? { headers: { authorization: auth } } : {}), deps);
  const is401 = (msg: string) => (e: unknown) => e instanceof HttpError && e.code === "unauthenticated" && e.message === msg;
  await assert.rejects(call(), is401("missing bearer token"));
  await assert.rejects(call(`Bearer ${await signToken(k, claims({ exp: NOW - 100 }))}`), is401("token expired"));
  await assert.rejects(call(`Bearer ${await signToken(k, claims({ iss: "https://other.supabase.co/auth/v1" }))}`), is401("invalid token"));
});

test("endpoints need a player token and answer 503 without a database", async () => {
  const k = await makeKey("ES256", "k");
  const app = createApp({ config, keys: staticResolver([k]), db: null, now: () => NOW });
  const auth = { authorization: `Bearer ${await signToken(k, claims())}` };
  for (const path of ["/v1/me", "/v1/zones", "/v1/regions/test/chunks/0_0", "/v1/properties/00000000-0000-4000-8000-000000000001"]) {
    assert.equal((await app(new Request(`http://x${path}`))).status, 401, path);
    const r = await app(new Request(`http://x${path}`, { headers: auth }));
    assert.equal(r.status, 503, path);
    assert.equal(((await r.json()) as { error: { code: string } }).error.code, "db_unavailable");
  }
  // Malformed ids are 404 before any database work.
  assert.equal((await app(new Request("http://x/v1/properties/nope", { headers: auth }))).status, 404);
  assert.equal((await app(new Request("http://x/v1/regions/Bad%20Region/chunks/0_0", { headers: auth }))).status, 404);
  assert.equal((await app(new Request("http://x/v1/regions/test/chunks/0-0", { headers: auth }))).status, 404);
});
