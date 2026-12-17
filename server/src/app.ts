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
import * as biz from "./db/business.ts";
import * as soc from "./db/social.ts";
import * as eng from "./db/engagement.ts";
import * as part from "./db/partnership.ts";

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

/** A player counts as online when seen within this many seconds (client heartbeat: 60 s). */
export const ONLINE_WINDOW_S = 300;

const KEY_RE = /^[A-Za-z0-9_-]{8,100}$/;
const ID_RE = /^[a-z][a-z0-9_]{1,31}$/;

/** A positive whole number field of the body, or 400. */
function positiveInt(body: Record<string, unknown>, field: string): number {
  const v = body[field];
  if (!Number.isSafeInteger(v) || (v as number) <= 0) throw new HttpError("bad_request", `${field} must be a positive integer`);
  return v as number;
}

/** A catalog id field of the body (type, upgrade), or 400. */
function catalogId(body: Record<string, unknown>, field: string): string {
  const v = body[field];
  if (typeof v !== "string" || !(ID_RE.test(v) || v === "level")) throw new HttpError("bad_request", `${field} must be a catalog id`);
  return v;
}

/** A UUID path parameter, lower-cased, or 404. */
function uuidParam(v: string, what: string): string {
  if (!UUID_RE.test(v)) throw new HttpError("not_found", `no such ${what}`);
  return v.toLowerCase();
}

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
      // Also the client's heartbeat (once a minute): answers with how many players were seen recently,
      // and makes sure the player has a wallet with the starting grant (Phase 4).
      // Phase 7 (§20.5): also the dots for the bell (unread) and the daily icon (claimable),
      // and the inputs of the phone reminders (streak, next_event_at).
      const [me, online, dots] = await withDb(deps, async (db) => {
        const m = await eco.ensurePlayer(db, p.userId);
        return [m, await q.onlineCount(db, ONLINE_WINDOW_S), await eng.counts(db, p.userId)] as const;
      });
      return json({ user_id: p.userId, is_anonymous: p.isAnonymous, created_at: me.created_at, online, online_window_s: ONLINE_WINDOW_S,
        wallet: { balance: me.balance }, unread: dots.unread, claimable: dots.claimable,
        streak: dots.streak, next_event_at: dots.next_event_at });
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
      return json({ collected: r.collected, paid_out: r.paid_out, properties: r.properties, replayed: r.replayed, wallet: { balance: r.balance } });
    })
    // ---- Phase 5: businesses (§17.6) ----
    .on("GET", "/v1/catalog/businesses", async (req) => {
      await requirePlayer(req, deps);
      const c = await withDb(deps, (db) => biz.catalog(db));
      const etag = `"businesses-${c.economy_version}"`;
      const headers = { etag, "cache-control": "private, max-age=300" };
      if (req.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers });
      return json({ ...biz.publicCatalog(c.catalog), economy_version: c.economy_version }, 200, headers);
    })
    .on("GET", "/v1/me/properties/:id", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      return json(await withDb(deps, (db) => biz.propertyDetail(db, p.userId, id)));
    })
    .on("POST", "/v1/me/properties/:id/business", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      if (typeof body.name !== "string") throw new HttpError("bad_request", "name must be a string");
      const r = await withDb(deps, (db) => biz.openBusiness(db, p.userId, id, catalogId(body, "type"), body.name as string, positiveInt(body, "expected_cost"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/properties/:id/upgrade", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => biz.buyUpgrade(db, p.userId, id, catalogId(body, "upgrade"), positiveInt(body, "expected_cost"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/properties/:id/collect", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => eco.collect(db, p.userId, idempotencyKey(body), id));
      return json({ collected: r.collected, paid_out: r.paid_out, properties: r.properties, replayed: r.replayed, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/events/:id/start", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "event");
      return json(await withDb(deps, (db) => biz.startEvent(db, p.userId, id)));
    })
    .on("POST", "/v1/me/events/:id/complete", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "event");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => biz.completeEvent(db, p.userId, id, idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/properties/:id/purchase", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!UUID_RE.test(params.id)) throw new HttpError("not_found", "no such property");
      const body = await readBody(req);
      const price = body.expected_price;
      if (!Number.isSafeInteger(price) || (price as number) <= 0) throw new HttpError("bad_request", "expected_price must be a positive integer");
      const r = await withDb(deps, (db) => eco.purchase(db, p.userId, params.id.toLowerCase(), price as number, idempotencyKey(body)));
      return json({ property: { property_id: r.property_id, price: r.price, income_per_hour: r.income_per_hour, owner: { is_me: true } }, replayed: r.replayed, wallet: { balance: r.balance } });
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
    })
    // Phase 6 (§18.9): names, visits, offers, market, chat, reports, leaderboard.
    .on("GET", "/v1/me/profile", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, (db) => soc.profile(db, p)));
    })
    .on("POST", "/v1/me/profile", async (req) => {
      const p = await requirePlayer(req, deps);
      const body = await readBody(req);
      return json(await withDb(deps, (db) => soc.setProfile(db, p, body.display_name)));
    })
    .on("GET", "/v1/players/:id", async (req, params) => {
      await requirePlayer(req, deps);
      const id = uuidParam(params.id, "player");
      return json(await withDb(deps, async (db) => ({ ...(await soc.publicPlayer(db, id)), badges: await eng.badges(db, id) })));
    })
    .on("GET", "/v1/properties/:id/public", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      return json(await withDb(deps, (db) => soc.publicProperty(db, p, id)));
    })
    .on("POST", "/v1/properties/:id/like", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      return json(await withDb(deps, (db) => soc.like(db, p, id)));
    })
    .on("POST", "/v1/properties/:id/offers", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => soc.makeOffer(db, p, id, positiveInt(body, "amount"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("GET", "/v1/me/offers", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, (db) => soc.myOffers(db, p)));
    })
    .on("POST", "/v1/offers/:id/:action", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "offer");
      if (!["accept", "reject", "withdraw"].includes(params.action)) throw new HttpError("not_found", "no such action");
      const body = await readBody(req);
      const key = params.action === "accept" ? idempotencyKey(body) : null;
      const r = await withDb(deps, (db) => soc.offerAction(db, p, id, params.action, key));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/properties/:id/listing", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      const price = body.price === null ? null : positiveInt(body, "price");
      return json(await withDb(deps, (db) => soc.setListing(db, p, id, price)));
    })
    .on("GET", "/v1/market", async (req) => {
      const p = await requirePlayer(req, deps);
      const u = new URL(req.url);
      if (u.searchParams.get("kind") === "shares") {
        const pg = Math.min(Math.max(Number.parseInt(u.searchParams.get("page") ?? "0", 10) || 0, 0), 100);
        return json(await withDb(deps, (db) => part.shareMarket(db, p, pg)));
      }
      const sort = (u.searchParams.get("sort") ?? "new") as soc.MarketSort;
      if (!["new", "price", "income"].includes(sort)) throw new HttpError("bad_request", "sort must be new, price or income");
      const page = Math.min(Math.max(Number.parseInt(u.searchParams.get("page") ?? "0", 10) || 0, 0), 100);
      return json(await withDb(deps, (db) => soc.market(db, p, sort, page)));
    })
    .on("POST", "/v1/market/:id/buy", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "listing");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => soc.buyListing(db, p, id, positiveInt(body, "expected_price"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    // ---- Phase 8: partnerships (§21.8) ----
    .on("GET", "/v1/properties/:id/partners", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      return json(await withDb(deps, (db) => part.partners(db, p, id)));
    })
    .on("POST", "/v1/me/properties/:id/shares", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      const invitee = body.invitee_name === undefined || body.invitee_name === null ? null : body.invitee_name;
      if (invitee !== null && (typeof invitee !== "string" || invitee.trim().length < 3 || invitee.length > 20)) {
        throw new HttpError("bad_request", "invitee_name must be a display name");
      }
      return json(await withDb(deps, (db) => part.createListing(db, p, id, positiveInt(body, "units"), positiveInt(body, "unit_price"), invitee as string | null)));
    })
    .on("POST", "/v1/share-listings/:id/:action", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "listing");
      if (params.action === "cancel" || params.action === "decline") {
        return json(await withDb(deps, (db) => part.closeListing(db, p, id, params.action as "cancel" | "decline")));
      }
      if (params.action !== "buy") throw new HttpError("not_found", "no such action");
      const body = await readBody(req);
      const r = await withDb(deps, (db) => part.buyListing(db, p, id, positiveInt(body, "expected_price"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/properties/:id/buyout", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const id = uuidParam(params.id, "property");
      const body = await readBody(req);
      if (typeof body.partner_id !== "string") throw new HttpError("bad_request", "partner_id must be a player id");
      const partner = uuidParam(body.partner_id, "partner");
      const r = await withDb(deps, (db) => part.buyout(db, p, id, partner, positiveInt(body, "expected_price"), idempotencyKey(body)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("GET", "/v1/me/partnerships", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, (db) => part.myPartnerships(db, p)));
    })
    .on("GET", "/v1/chat/:channel", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!ID_RE.test(params.channel)) throw new HttpError("not_found", "no such channel");
      const after = Math.max(Number.parseInt(new URL(req.url).searchParams.get("after") ?? "0", 10) || 0, 0);
      return json(await withDb(deps, (db) => soc.chat(db, p, params.channel, after)));
    })
    .on("POST", "/v1/chat/:channel", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!ID_RE.test(params.channel)) throw new HttpError("not_found", "no such channel");
      const body = await readBody(req);
      return json(await withDb(deps, (db) => soc.postChat(db, p, params.channel, body.body)));
    })
    .on("POST", "/v1/reports", async (req) => {
      const p = await requirePlayer(req, deps);
      const body = await readBody(req);
      if (typeof body.kind !== "string" || typeof body.target !== "string") throw new HttpError("bad_request", "kind and target are required");
      await withDb(deps, (db) => soc.report(db, p, body.kind as string, body.target as string, typeof body.reason === "string" ? body.reason : ""));
      return json({ ok: true });
    })
    .on("GET", "/v1/leaderboard", async (req) => {
      const p = await requirePlayer(req, deps);
      const kind = new URL(req.url).searchParams.get("kind") ?? "worth";
      if (kind !== "worth" && kind !== "level") throw new HttpError("bad_request", "kind must be worth or level");
      return json(await withDb(deps, (db) => soc.leaderboard(db, p, kind)));
    })
    // Phase 7 (§20.7): login streak and daily tasks. Claims are keyed by the Istanbul day on the
    // server, so a repeated claim replays the first answer and needs no client key.
    .on("GET", "/v1/me/daily", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, (db) => eng.daily(db, p)));
    })
    .on("POST", "/v1/me/daily/streak", async (req) => {
      const p = await requirePlayer(req, deps);
      const r = await withDb(deps, (db) => eng.claimStreak(db, p));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/daily/tasks/:slot/claim", async (req, params) => {
      const p = await requirePlayer(req, deps);
      const slot = Number.parseInt(params.slot, 10);
      if (!/^[0-9]{1,2}$/.test(params.slot) || slot < 1 || slot > 10) throw new HttpError("not_found", "no such task");
      const r = await withDb(deps, (db) => eng.claimTask(db, p, slot));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    .on("POST", "/v1/me/daily/bonus", async (req) => {
      const p = await requirePlayer(req, deps);
      const r = await withDb(deps, (db) => eng.claimBonus(db, p));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    // Phase 7 (§20.4): achievements; a tier is claimed once, keyed `ach:<id>:<tier>` on the server.
    .on("GET", "/v1/me/achievements", async (req) => {
      const p = await requirePlayer(req, deps);
      return json(await withDb(deps, (db) => eng.achievements(db, p)));
    })
    .on("POST", "/v1/me/achievements/:id/:tier/claim", async (req, params) => {
      const p = await requirePlayer(req, deps);
      if (!/^[a-z][a-z_]{1,23}$/.test(params.id) || !/^[1-5]$/.test(params.tier)) throw new HttpError("not_found", "no such achievement");
      const r = await withDb(deps, (db) => eng.claimAchievement(db, p, params.id, Number(params.tier)));
      return json({ ...r, wallet: { balance: r.balance } });
    })
    // Phase 7 (§20.5): the in-game inbox.
    .on("GET", "/v1/me/notifications", async (req) => {
      const p = await requirePlayer(req, deps);
      const b = new URL(req.url).searchParams.get("before");
      const before = b === null ? null : Number.parseInt(b, 10);
      if (before !== null && (!Number.isSafeInteger(before) || before <= 0)) throw new HttpError("bad_request", "before must be a positive integer");
      return json(await withDb(deps, (db) => eng.notifications(db, p, before)));
    })
    .on("POST", "/v1/me/notifications/read", async (req) => {
      const p = await requirePlayer(req, deps);
      const body = await readBody(req);
      return json(await withDb(deps, (db) => eng.markRead(db, p, positiveInt(body, "up_to"))));
    });
  return (req: Request) => router.handle(req);
}
