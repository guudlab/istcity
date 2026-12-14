/**
 * Supabase access-token verification without a library (architecture §14.7).
 * Supabase signs with asymmetric keys (ES256 by default, RS256 optional) and
 * publishes them at `<SUPABASE_URL>/auth/v1/.well-known/jwks.json`.
 * Works on Node 24 and Deno through WebCrypto.
 */

/** Why a token was refused; logged, never shown to players in detail. */
export type JwtErrorReason =
  | "malformed" | "unsupported_alg" | "unknown_key" | "bad_signature"
  | "expired" | "not_yet_valid" | "wrong_issuer" | "wrong_audience" | "no_subject";

/** Thrown by `verifyJwt` when a token must be refused. */
export class JwtError extends Error {
  readonly reason: JwtErrorReason;
  constructor(reason: JwtErrorReason, message: string = reason) {
    super(message);
    this.reason = reason;
  }
}

/** Claims we read from a Supabase access token. */
export interface AccessClaims {
  sub: string;
  aud: string | string[];
  iss: string;
  exp: number;
  iat?: number;
  nbf?: number;
  role?: string;
  is_anonymous?: boolean;
  email?: string;
  [k: string]: unknown;
}

/** One key from a JWKS document (only the fields we use). */
export interface Jwk {
  kty: string; kid?: string; alg?: string; use?: string;
  crv?: string; x?: string; y?: string; n?: string; e?: string;
}

/** Resolves a verification key by `kid` and algorithm. */
export interface KeyResolver {
  /** Returns the key for `kid`, or null when there is no such key. */
  getKey(kid: string | undefined, alg: string): Promise<CryptoKey | null>;
}

/** Options for `verifyJwt`. */
export interface VerifyOptions {
  issuer: string;
  audience: string;
  /** Seconds since the epoch; defaults to the clock. */
  now?: number;
  /** Allowed clock skew in seconds. */
  leewaySeconds?: number;
}

const SUPPORTED_ALGS = new Set(["ES256", "RS256"]);

/** Decodes base64url to bytes. */
export function base64UrlDecode(s: string): Uint8Array<ArrayBuffer> {
  if (!/^[A-Za-z0-9_-]*$/.test(s)) throw new JwtError("malformed", "bad base64url");
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (s.length % 4)) % 4);
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/** Encodes bytes as base64url without padding. */
export function base64UrlEncode(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function parseJsonPart(part: string): Record<string, unknown> {
  try {
    const v = JSON.parse(new TextDecoder().decode(base64UrlDecode(part)));
    if (v === null || typeof v !== "object" || Array.isArray(v)) throw new Error("not an object");
    return v as Record<string, unknown>;
  } catch (e) {
    if (e instanceof JwtError) throw e;
    throw new JwtError("malformed", "bad JSON part");
  }
}

/** WebCrypto import/verify parameters for a JWT algorithm. */
export function algParams(alg: string): { importAlg: EcKeyImportParams | RsaHashedImportParams; verifyAlg: EcdsaParams | AlgorithmIdentifier } {
  if (alg === "ES256") return { importAlg: { name: "ECDSA", namedCurve: "P-256" }, verifyAlg: { name: "ECDSA", hash: "SHA-256" } };
  if (alg === "RS256") return { importAlg: { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, verifyAlg: { name: "RSASSA-PKCS1-v1_5" } };
  throw new JwtError("unsupported_alg", `unsupported alg ${alg}`);
}

/** Imports a public JWK for verifying `alg` signatures. */
export async function importJwk(jwk: Jwk, alg: string): Promise<CryptoKey> {
  const { importAlg } = algParams(alg);
  const { kty, crv, x, y, n, e } = jwk;
  const clean: JsonWebKey = kty === "EC" ? { kty, crv, x, y } : { kty, n, e };
  return crypto.subtle.importKey("jwk", clean, importAlg, false, ["verify"]);
}

function audienceMatches(aud: unknown, expected: string): boolean {
  if (typeof aud === "string") return aud === expected;
  return Array.isArray(aud) && aud.includes(expected);
}

/**
 * Verifies a compact JWS access token: signature (ES256/RS256 only, never
 * `none` or HMAC), expiry, not-before, issuer, audience and subject.
 * Returns the claims or throws `JwtError`.
 */
export async function verifyJwt(token: string, keys: KeyResolver, opts: VerifyOptions): Promise<AccessClaims> {
  const parts = token.split(".");
  if (parts.length !== 3) throw new JwtError("malformed", "expected three parts");
  const header = parseJsonPart(parts[0]);
  const alg = header.alg;
  if (typeof alg !== "string" || !SUPPORTED_ALGS.has(alg)) throw new JwtError("unsupported_alg", `unsupported alg ${String(alg)}`);
  const kid = typeof header.kid === "string" ? header.kid : undefined;
  const key = await keys.getKey(kid, alg);
  if (key === null) throw new JwtError("unknown_key", `no key for kid ${kid ?? "(none)"}`);
  const signature = base64UrlDecode(parts[2]);
  const signed = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  let ok = false;
  try {
    ok = await crypto.subtle.verify(algParams(alg).verifyAlg, key, signature, signed);
  } catch {
    ok = false;
  }
  if (!ok) throw new JwtError("bad_signature");

  const claims = parseJsonPart(parts[1]);
  const now = opts.now ?? Math.floor(Date.now() / 1000);
  const leeway = opts.leewaySeconds ?? 30;
  if (typeof claims.exp !== "number" || claims.exp + leeway <= now) throw new JwtError("expired");
  if (typeof claims.nbf === "number" && claims.nbf - leeway > now) throw new JwtError("not_yet_valid");
  if (claims.iss !== opts.issuer) throw new JwtError("wrong_issuer");
  if (!audienceMatches(claims.aud, opts.audience)) throw new JwtError("wrong_audience");
  if (typeof claims.sub !== "string" || claims.sub.length === 0) throw new JwtError("no_subject");
  return claims as AccessClaims;
}

/** Fetch function shape (global `fetch` in production, a stub in tests). */
export type FetchFn = (url: string) => Promise<Response>;

/**
 * Key resolver backed by a JWKS URL. Caches the key set for `ttlMs`; an
 * unknown `kid` triggers at most one refetch per `minRefetchMs` (key rotation).
 */
export class JwksKeyResolver implements KeyResolver {
  private readonly url: string;
  private readonly fetchFn: FetchFn;
  private readonly ttlMs: number;
  private readonly minRefetchMs: number;
  private readonly clock: () => number;
  private jwks: Jwk[] = [];
  private fetchedAt = -Infinity;
  private readonly imported = new Map<string, CryptoKey>();

  constructor(url: string, opts: { fetchFn?: FetchFn; ttlMs?: number; minRefetchMs?: number; clock?: () => number } = {}) {
    this.url = url;
    this.fetchFn = opts.fetchFn ?? ((u: string) => fetch(u));
    this.ttlMs = opts.ttlMs ?? 10 * 60_000;
    this.minRefetchMs = opts.minRefetchMs ?? 60_000;
    this.clock = opts.clock ?? (() => Date.now());
  }

  private async refresh(): Promise<void> {
    const res = await this.fetchFn(this.url);
    if (!res.ok) throw new Error(`JWKS fetch failed: HTTP ${res.status}`);
    const body = (await res.json()) as { keys?: Jwk[] };
    this.jwks = Array.isArray(body.keys) ? body.keys : [];
    this.fetchedAt = this.clock();
    this.imported.clear();
  }

  private find(kid: string | undefined, alg: string): Jwk | undefined {
    const kty = alg === "ES256" ? "EC" : "RSA";
    return this.jwks.find((k) => k.kty === kty && (kid === undefined || k.kid === kid) && (k.alg === undefined || k.alg === alg) && (k.use === undefined || k.use === "sig"));
  }

  /** @inheritdoc */
  async getKey(kid: string | undefined, alg: string): Promise<CryptoKey | null> {
    const age = this.clock() - this.fetchedAt;
    if (age >= this.ttlMs) await this.refresh();
    let jwk = this.find(kid, alg);
    if (jwk === undefined && this.clock() - this.fetchedAt >= this.minRefetchMs) {
      await this.refresh();
      jwk = this.find(kid, alg);
    }
    if (jwk === undefined) return null;
    const cacheKey = `${alg}:${jwk.kid ?? ""}`;
    let key = this.imported.get(cacheKey);
    if (key === undefined) {
      key = await importJwk(jwk, alg);
      this.imported.set(cacheKey, key);
    }
    return key;
  }
}

/** Reads `Authorization: Bearer <token>`; null when absent or not bearer. */
export function bearerToken(req: Request): string | null {
  const h = req.headers.get("authorization");
  if (h === null) return null;
  const m = /^Bearer\s+(\S+)$/i.exec(h.trim());
  return m === null ? null : m[1];
}
