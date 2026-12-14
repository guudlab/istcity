/** JSON response helpers shared by every handler (architecture §14.7). */

/** Error codes the API can return; the HTTP status is fixed per code. */
export type ErrorCode = "unauthenticated" | "not_found" | "method_not_allowed" | "db_unavailable" | "internal";

const STATUS: Record<ErrorCode, number> = {
  unauthenticated: 401,
  not_found: 404,
  method_not_allowed: 405,
  db_unavailable: 503,
  internal: 500,
};

/** A JSON response with no-store caching unless headers say otherwise. */
export function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...headers },
  });
}

/** A JSON error `{error: {code, message}}` with the status that belongs to `code`. */
export function errorResponse(code: ErrorCode, message: string, headers: Record<string, string> = {}): Response {
  return json({ error: { code, message } }, STATUS[code], headers);
}

/** Thrown by handlers to end a request with a JSON error. */
export class HttpError extends Error {
  readonly code: ErrorCode;
  constructor(code: ErrorCode, message: string) {
    super(message);
    this.code = code;
  }
}
