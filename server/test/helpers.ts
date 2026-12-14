/** Test helpers: locally generated signing keys and token minting (no network). */
import { base64UrlEncode, importJwk, type Jwk, type KeyResolver } from "../src/auth/jwt.ts";

/** A key pair with its public JWK, as Supabase would publish it. */
export interface TestKey { alg: "ES256" | "RS256"; kid: string; privateKey: CryptoKey; jwk: Jwk }

/** Generates an ES256 or RS256 signing key with `kid`. */
export async function makeKey(alg: "ES256" | "RS256", kid: string): Promise<TestKey> {
  const params = alg === "ES256"
    ? { name: "ECDSA", namedCurve: "P-256" }
    : { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" };
  const pair = (await crypto.subtle.generateKey(params, true, ["sign", "verify"])) as CryptoKeyPair;
  const pub = (await crypto.subtle.exportKey("jwk", pair.publicKey)) as Jwk;
  return { alg, kid, privateKey: pair.privateKey, jwk: { kty: pub.kty, crv: pub.crv, x: pub.x, y: pub.y, n: pub.n, e: pub.e, kid, alg, use: "sig" } };
}

/** Signs `claims` with `key`; `header` overrides header fields. */
export async function signToken(key: TestKey, claims: Record<string, unknown>, header: Record<string, unknown> = {}): Promise<string> {
  const enc = (o: unknown) => base64UrlEncode(new TextEncoder().encode(JSON.stringify(o)));
  const h = enc({ alg: key.alg, kid: key.kid, typ: "JWT", ...header });
  const p = enc(claims);
  const algo = key.alg === "ES256" ? { name: "ECDSA", hash: "SHA-256" } : { name: "RSASSA-PKCS1-v1_5" };
  const sig = new Uint8Array(await crypto.subtle.sign(algo, key.privateKey, new TextEncoder().encode(`${h}.${p}`)));
  return `${h}.${p}.${base64UrlEncode(sig)}`;
}

/** A resolver over fixed keys (no JWKS fetch). */
export function staticResolver(keys: TestKey[]): KeyResolver {
  return {
    async getKey(kid, alg) {
      const k = keys.find((t) => t.kid === kid && t.alg === alg);
      return k === undefined ? null : importJwk(k.jwk, alg);
    },
  };
}

export const ISSUER = "https://example.supabase.co/auth/v1";
export const NOW = 1_800_000_000;

/** Typical Supabase access-token claims, valid at `NOW`. */
export function claims(over: Record<string, unknown> = {}): Record<string, unknown> {
  return { sub: "00000000-0000-4000-8000-000000000001", aud: "authenticated", iss: ISSUER, exp: NOW + 3600, iat: NOW, role: "authenticated", is_anonymous: true, ...over };
}
