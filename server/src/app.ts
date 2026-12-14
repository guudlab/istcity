/**
 * The API application: routes and shared request context (architecture §14.7).
 * Runtime-neutral; `dev.ts` (Node) and `supabase/functions/api/index.ts` (Deno)
 * only adapt it to their servers.
 */
import { Router } from "./http/router.ts";
import { json, HttpError } from "./http/responses.ts";
import { bearerToken, JwtError, verifyJwt, type AccessClaims, type KeyResolver } from "./auth/jwt.ts";
import type { ServerConfig } from "./config.ts";
import type { Sql } from "./db/client.ts";
import * as q from "./db/queries.ts";
import * as eco from "./db/economy.ts";

/** Dependencies injected into the app (tests pass stubs). */
export interface AppDeps {
  config: ServerConfig;
  keys: KeyResolver;
  /** Database pool; null when the API runs without one (endpoints that need it answer 503). */
  db: Sql | null;
  /** Seconds since the epoch; defaults to the clock. */
  now?: () => number;
}

/** Signed-in player derived from a verified token. */
export interface Player {
  userId: string;
  isAnonymous: boolean;
}

/**
 * Verifies the request's bearer token and returns the player, or throws
 * `HttpError("unauthenticated")`. Anonymous Supabase users count as players.
 */
export async function requirePlayer(req: Request, deps: AppDeps): Promise<Player> {
  const token = bearerToken(req);
  if (token === null) throw new HttpError("unauthenticated", "missing bearer token");
  let claims: AccessClaims;
  try {
    claims = await verifyJwt(token, deps.keys, {
      issuer: deps.config.issuer,
      audience: deps.config.audience,
      now: deps.now?.(),
    });
  } catch (e) {
    if (e instanceof JwtError) throw new HttpError("unauthenticated", e.reason === "expired" ? "token expired" : "invalid token");
    throw e;
  }
  return { userId: claims.sub, isAnonymous: claims.is_anonymous === true };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const REGION_RE = /^[a-z0-9_]{1,64}$/;
const CHUNK_RE = /^(-?\d{1,4})_(-?\d{1,4})$/;

/** Runs a database call; connection failures become 503 `db_unavailable`. */
async function withDb<T>(deps: AppDeps, fn: (db: Sql) => Promise<T>): Promise<T> {
  if (deps.db === null) throw new HttpError("db_unavailable", "database not configured");
  try {
    return await fn(deps.db);
  } catch (e) {
    if (e instanceof HttpError) throw e;
    console.error("database error", e);
    throw new HttpError("db_unavailable", "database unavailable");
  }
}

<<<<<<< Updated upstream
/** A player counts as online when seen within this many seconds (client heartbeat: 60 s). */
export const ONLINE_WINDOW_S = 300;
=======
const KEY_RE = /^[A-Za-z0-9_-]{8,100}$/;

/** Parses a small JSON object body; anything else is 400. */
async function readBody(req: Request): Promise<Record<string, unknown>> {
  const text = await req.text();
  if (text.length > 4096) throw new HttpError("bad_request", "body too large");
  let v: unknown;
  try { v = JSON.parse(text); } catch { throw new HttpError("bad_request", "body must be JSON"); }
  if (typeof v !== "object" || v === null || Array.isArray(v)) throw new HttpError("bad_request", "body must be a JSON object");
  return v as Record<string, unknown>;
}

/** The client's idempotency key (a UUID or similar token, 8–100 chars). */
function idempotencyKey(body: Record<string, unknown>): string {
  const k = body.idempotency_key;
  if (typeof k !== "string" || !KEY_RE.test(k)) throw new HttpError("bad_request", "idempotency_key must be 8-100 characters of [A-Za-z0-9_-]");
  return k;
}
>>>>>>> Stashed changes

/** Builds the request handler for all `/v1` routes. */
export function createApp(deps: AppDeps): (req: Request) => Promise<Response> {
  const router = new Router()
    // Public: liveness plus the current map snapshots (db: false when the database is unreachable).
    .on("GET", "/v1/health", async () => {
      let snapshots: Awaited<ReturnType<typeof q.currentSnapshots>> | null = null;
      if (deps.db !== null) {
        try { snapshots = await q.currentSnapshots(deps.db); } catch (e) { console.error("health db check failed", e); }
      }
      return json({ ok: true, version: deps.config.version, db: snapshots !== null, snapshots: snapshots ?? [] });
    })
    .on("GET", "/v1/me", async (req) => {
      const p = await requirePlayer(req, deps);
<<<<<<< Updated upstream
      // Also the client's heartbeat (once a minute): answers with how many players were seen recently.
      const [createdAt, online] = await withDb(deps, async (db) => [await q.touchPlayer(db, p.userId), await q.onlineCount(db, ONLINE_WINDOW_S)] as const);
      return json({ user_id: p.userId, is_anonymous: p.isAnonymous, created_at: createdAt, online, online_window_s: ONLINE_WINDOW_S });
=======
      const me = await withDb(deps, (db) => eco.ensurePlayer(db, p.userId));
      return json({ user_id: p.userId, is_anonymous: p.isAnonymous, created_at: me.created_at, wallet: { balance: me.balance } });
    })
    .on("GET", "/v1/me/wallet", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, async (db) => { await eco.ensurePlayer(db, p.userId); return eco.wallet(db, p.userId); }));
    })
    .on("GET", "/v1/me/properties", async (req) => {
      const p = await requirePlayer(req, deps);
      return json({ properties: await withDb(deps, (db) => eco.ownedProperties(db, p.userId)) });
    })
    .on("POST", "/v1/me/collect", async (req) => {
      const p = await requirePlayer(req, deps);
      const body = await readBody(req);
      const r = await withDb(deps, (db) => eco.collect(db, p.userId, idempotencyKey(body)));
      return json({ collected: r.collected, properties: r.properties, replayed: r.replayed, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/properties/:id/purchase", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!UUID_RE.test(params.id)) throw new HttpError("not_found", "no such property");
      const body = await readBody(req);
      const price = body.expected_price;
      if (!Number.isSafeInteger(price) || (price as number) <= 0) throw new HttpError("bad_request", "expected_price must be a positive integer");
      const r = await withDb(deps, (db) => eco.purchase(db, p.userId, params.id.toLowerCase(), price as number, idempotencyKey(body)));
      return json({ property: { property_id: r.property_id, price: r.price, income_per_hour: r.income_per_hour, owner: { is_me: true } }, replayed: r.replayed, wallet: { balance: r.balance } });
>>>>>>> Stashed changes
    })
    .on("GET", "/v1/zones", async (req) => {
      await requirePlayer(req, deps);
      return json({ zones: await withDb(deps, (db) => q.zones(db)) }, 200, { "cache-control": "private, max-age=300" });
    })
    .on("GET", "/v1/regions/:region/chunks/:chunk", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const m = CHUNK_RE.exec(params.chunk);
      if (!REGION_RE.test(params.region) || m === null) throw new HttpError("not_found", "no such chunk");
      const [i, j] = [Number(m[1]), Number(m[2])];
      const overlay = await withDb(deps, (db) => q.chunkOverlay(db, params.region, i, j, p.userId));
      if (overlay === null) throw new HttpError("not_found", "no such region");
      const etag = `"${overlay.snapshot_id}-${overlay.run_id ?? 0}-${overlay.owners_version}-${i}_${j}"`;
      const headers = { etag, "cache-control": "private, max-age=60" };
      if (req.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers });
      return json({ region: params.region, chunk: [i, j], snapshot: overlay.snapshot_id, items: overlay.items }, 200, headers);
    })
    .on("GET", "/v1/properties/:id", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!UUID_RE.test(params.id)) throw new HttpError("not_found", "no such property");
      const info = await withDb(deps, (db) => q.property(db, params.id.toLowerCase(), p.userId));
      if (info === null) throw new HttpError("not_found", "no such property");
      return json(info, 200, { "cache-control": "private, max-age=60" });
    });
  return (req: Request) => router.handle(req);
}
