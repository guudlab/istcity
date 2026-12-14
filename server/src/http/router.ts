/**
 * Minimal path router (architecture §14.2). Patterns are literal segments and
 * `:name` parameters, e.g. `/v1/properties/:id`. No regexes from user input.
 */
import { errorResponse, HttpError } from "./responses.ts";

/** Path parameters captured by a route, by name. */
export type Params = Record<string, string>;
/** A request handler. Throw `HttpError` to answer with a JSON error. */
export type Handler = (req: Request, params: Params) => Response | Promise<Response>;

interface Route { method: string; parts: string[]; handler: Handler }

/**
 * Prefixes the platform may leave in front of our own paths: Supabase calls the
 * function at `/functions/v1/api/...` and passes `/api/...` to it.
 */
export const STRIP_PREFIXES: readonly string[] = ["/functions/v1/api", "/api"];

/** Removes a known platform prefix from `path`; `/api/v1/x` → `/v1/x`. */
export function stripPrefix(path: string, prefixes: readonly string[] = STRIP_PREFIXES): string {
  for (const p of prefixes) {
    if (path === p) return "/";
    if (path.startsWith(p + "/")) return path.slice(p.length);
  }
  return path;
}

/** Splits a path into non-empty segments, decoding each one. */
export function splitPath(path: string): string[] {
  return path.split("/").filter((s) => s.length > 0).map((s) => {
    try { return decodeURIComponent(s); } catch { return s; }
  });
}

/** Matches `segments` against a pattern; returns the parameters or null. */
export function matchParts(pattern: string[], segments: string[]): Params | null {
  if (pattern.length !== segments.length) return null;
  const params: Params = {};
  for (let i = 0; i < pattern.length; i++) {
    const p = pattern[i];
    if (p.startsWith(":")) params[p.slice(1)] = segments[i];
    else if (p !== segments[i]) return null;
  }
  return params;
}

/** Routes requests to handlers; unknown paths → 404, wrong method → 405. */
export class Router {
  private readonly routes: Route[] = [];

  /** Registers `handler` for `method` (GET also answers HEAD) on `pattern`. */
  on(method: string, pattern: string, handler: Handler): this {
    this.routes.push({ method: method.toUpperCase(), parts: splitPath(pattern), handler });
    return this;
  }

  /** Handles one request; never throws. */
  async handle(req: Request): Promise<Response> {
    const segments = splitPath(stripPrefix(new URL(req.url).pathname));
    const method = req.method.toUpperCase();
    let pathMatched = false;
    for (const r of this.routes) {
      const params = matchParts(r.parts, segments);
      if (params === null) continue;
      pathMatched = true;
      if (r.method !== method && !(r.method === "GET" && method === "HEAD")) continue;
      try {
        const res = await r.handler(req, params);
        return method === "HEAD" ? new Response(null, { status: res.status, headers: res.headers }) : res;
      } catch (e) {
        if (e instanceof HttpError) return errorResponse(e.code, e.message, {}, e.details);
        console.error("unhandled error", e);
        return errorResponse("internal", "internal error");
      }
    }
    if (pathMatched) return errorResponse("method_not_allowed", "method not allowed");
    return errorResponse("not_found", "no such endpoint");
  }
}
