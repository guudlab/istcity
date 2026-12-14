/**
 * The API application: routes and shared request context (architecture §14.7).
 * Runtime-neutral; `dev.ts` (Node) and `supabase/functions/api/index.ts` (Deno)
 * only adapt it to their servers.
 */
import { Router } from "./http/router.ts";
import { json, HttpError } from "./http/responses.ts";
import { bearerToken, JwtError, verifyJwt, type AccessClaims, type KeyResolver } from "./auth/jwt.ts";
import type { ServerConfig } from "./config.ts";

/** Dependencies injected into the app (tests pass stubs). */
export interface AppDeps {
  config: ServerConfig;
  keys: KeyResolver;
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

/** Builds the request handler for all `/v1` routes. */
export function createApp(deps: AppDeps): (req: Request) => Promise<Response> {
  const router = new Router()
    .on("GET", "/v1/health", () => json({ ok: true, version: deps.config.version, snapshot: null }));
  return (req: Request) => router.handle(req);
}
