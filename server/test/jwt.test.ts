import { test } from "node:test";
import assert from "node:assert/strict";
import { base64UrlDecode, base64UrlEncode, bearerToken, JwksKeyResolver, JwtError, verifyJwt } from "../src/auth/jwt.ts";
import { claims, ISSUER, makeKey, NOW, signToken, staticResolver } from "./helpers.ts";

const opts = { issuer: ISSUER, audience: "authenticated", now: NOW };

async function rejects(p: Promise<unknown>, reason: string): Promise<void> {
  await assert.rejects(p, (e: unknown) => e instanceof JwtError && e.reason === reason);
}

test("base64url round trip", () => {
  const bytes = new Uint8Array([0, 251, 255, 62, 63, 1]);
  assert.deepEqual(base64UrlDecode(base64UrlEncode(bytes)), bytes);
  assert.throws(() => base64UrlDecode("ab+c"), JwtError);
});

test("accepts valid ES256 and RS256 tokens and returns claims", async () => {
  const es = await makeKey("ES256", "k-es");
  const rs = await makeKey("RS256", "k-rs");
  const keys = staticResolver([es, rs]);
  const c1 = await verifyJwt(await signToken(es, claims()), keys, opts);
  assert.equal(c1.sub, "00000000-0000-4000-8000-000000000001");
  assert.equal(c1.is_anonymous, true);
  const c2 = await verifyJwt(await signToken(rs, claims({ aud: ["authenticated", "other"] })), keys, opts);
  assert.equal(c2.role, "authenticated");
});

test("rejects expired, not-yet-valid, wrong issuer, wrong audience and missing subject", async () => {
  const k = await makeKey("ES256", "k1");
  const keys = staticResolver([k]);
  await rejects(verifyJwt(await signToken(k, claims({ exp: NOW - 31 })), keys, opts), "expired");
  await rejects(verifyJwt(await signToken(k, claims({ exp: undefined })), keys, opts), "expired");
  // within the 30 s leeway
  await verifyJwt(await signToken(k, claims({ exp: NOW - 10 })), keys, opts);
  await rejects(verifyJwt(await signToken(k, claims({ nbf: NOW + 120 })), keys, opts), "not_yet_valid");
  await rejects(verifyJwt(await signToken(k, claims({ iss: "https://evil.example/auth/v1" })), keys, opts), "wrong_issuer");
  await rejects(verifyJwt(await signToken(k, claims({ aud: "anon" })), keys, opts), "wrong_audience");
  await rejects(verifyJwt(await signToken(k, claims({ sub: "" })), keys, opts), "no_subject");
});

test("rejects bad signatures, unknown keys, alg none / HS256 and malformed tokens", async () => {
  const k = await makeKey("ES256", "k1");
  const other = await makeKey("ES256", "k1");
  const keys = staticResolver([k]);
  await rejects(verifyJwt(await signToken(other, claims()), keys, opts), "bad_signature");
  const good = await signToken(k, claims());
  const [h, , s] = good.split(".");
  const tampered = `${h}.${base64UrlEncode(new TextEncoder().encode(JSON.stringify(claims({ sub: "admin" }))))}.${s}`;
  await rejects(verifyJwt(tampered, keys, opts), "bad_signature");
  await rejects(verifyJwt(await signToken(k, claims(), { kid: "nope" }), keys, opts), "unknown_key");
  await rejects(verifyJwt(await signToken(k, claims(), { alg: "none" }), keys, opts), "unsupported_alg");
  await rejects(verifyJwt(await signToken(k, claims(), { alg: "HS256" }), keys, opts), "unsupported_alg");
  await rejects(verifyJwt("a.b", keys, opts), "malformed");
  await rejects(verifyJwt("!!.e30.e30", keys, opts), "malformed");
  await rejects(verifyJwt(`${base64UrlEncode(new TextEncoder().encode("[1]"))}.e30.e30`, keys, opts), "malformed");
});

test("JwksKeyResolver caches, refetches after TTL and on an unknown kid at most once per minute", async () => {
  const a = await makeKey("ES256", "a");
  const b = await makeKey("ES256", "b");
  let published = [a.jwk];
  let fetches = 0;
  let clock = 0;
  const resolver = new JwksKeyResolver("https://example.supabase.co/auth/v1/.well-known/jwks.json", {
    fetchFn: async () => { fetches++; return new Response(JSON.stringify({ keys: published })); },
    clock: () => clock,
  });
  assert.ok(await resolver.getKey("a", "ES256"));
  assert.ok(await resolver.getKey("a", "ES256"));
  assert.equal(fetches, 1);

  // Rotation: "b" appears; first miss within a minute does not refetch.
  published = [a.jwk, b.jwk];
  clock = 30_000;
  assert.equal(await resolver.getKey("b", "ES256"), null);
  assert.equal(fetches, 1);
  clock = 61_000;
  assert.ok(await resolver.getKey("b", "ES256"));
  assert.equal(fetches, 2);

  // Wrong algorithm for the key type is not returned.
  assert.equal(await resolver.getKey("a", "RS256"), null);

  // TTL expiry refetches.
  clock = 61_000 + 10 * 60_000;
  await resolver.getKey("a", "ES256");
  assert.ok(fetches >= 3);

  // End to end with a verified token.
  const t = await signToken(b, claims());
  const c = await verifyJwt(t, resolver, opts);
  assert.equal(c.aud, "authenticated");
});

test("JwksKeyResolver surfaces HTTP failures", async () => {
  const r = new JwksKeyResolver("https://x/jwks", { fetchFn: async () => new Response("down", { status: 503 }) });
  await assert.rejects(r.getKey("a", "ES256"), /HTTP 503/);
});

test("bearerToken parses the Authorization header", () => {
  const req = (v?: string) => new Request("http://x/", v === undefined ? {} : { headers: { authorization: v } });
  assert.equal(bearerToken(req("Bearer abc.def.ghi")), "abc.def.ghi");
  assert.equal(bearerToken(req("bearer   xyz")), "xyz");
  assert.equal(bearerToken(req("Basic Zm9v")), null);
  assert.equal(bearerToken(req("Bearer a b")), null);
  assert.equal(bearerToken(req()), null);
});
