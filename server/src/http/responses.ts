/** JSON response helpers shared by every handler (architecture §14.7). */

/** Error codes the API can return; the HTTP status is fixed per code. */
export type ErrorCode = "bad_request" | "unauthenticated" | "insufficient_funds" | "not_found" | "method_not_allowed"
  | "price_changed" | "already_owned" | "not_for_sale" | "limit_reached" | "idempotency_conflict"
  | "rate_limited" | "db_unavailable" | "economy_unavailable" | "internal"
  // Phase 5 (§17.6)
  | "not_owner" | "business_exists" | "type_not_allowed" | "no_business" | "unknown_upgrade" | "already_bought"
  | "max_level" | "bad_name" | "brand_name" | "event_not_ready" | "event_expired" | "event_done" | "too_fast" | "event_limit"
  // Phase 6 (§18.9)
  | "needs_name" | "needs_link" | "own_building" | "offer_exists" | "offer_closed" | "listing_closed" | "name_taken"
  | "name_cooldown" | "bad_amount" | "chat_slow" | "too_many_offers" | "buyer_limit"
  // Phase 7 (§20.7)
  | "not_ready"
  // Phase 8 (§21.8)
  | "has_partners" | "too_many_partners" | "partnership_limit" | "not_enough_units" | "manager_must_keep" | "own_listing"
  | "not_invited" | "not_partner" | "bad_units" | "too_many_listings";

const STATUS: Record<ErrorCode, number> = {
  bad_request: 400,
  unauthenticated: 401,
  insufficient_funds: 402,
  not_found: 404,
  method_not_allowed: 405,
  price_changed: 409,
  already_owned: 409,
  not_for_sale: 409,
  limit_reached: 409,
  idempotency_conflict: 409,
  rate_limited: 429,
  db_unavailable: 503,
  economy_unavailable: 503,
  internal: 500,
  not_owner: 403,
  business_exists: 409,
  type_not_allowed: 409,
  no_business: 409,
  unknown_upgrade: 409,
  already_bought: 409,
  max_level: 409,
  bad_name: 422,
  brand_name: 422,
  event_not_ready: 409,
  event_expired: 409,
  event_done: 409,
  too_fast: 409,
  event_limit: 429,
  needs_name: 403,
  needs_link: 403,
  own_building: 409,
  offer_exists: 409,
  offer_closed: 409,
  listing_closed: 409,
  name_taken: 409,
  name_cooldown: 409,
  buyer_limit: 409,
  bad_amount: 422,
  chat_slow: 429,
  too_many_offers: 429,
  not_ready: 409,
  has_partners: 409,
  too_many_partners: 409,
  partnership_limit: 409,
  not_enough_units: 409,
  manager_must_keep: 409,
  own_listing: 409,
  not_invited: 403,
  not_partner: 403,
  bad_units: 422,
  too_many_listings: 409,
};

/** True when `code` is one of the API's error codes. */
export function isErrorCode(code: unknown): code is ErrorCode {
  return typeof code === "string" && Object.hasOwn(STATUS, code);
}

/** A JSON response with no-store caching unless headers say otherwise. */
export function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...headers },
  });
}

/** A JSON error `{error: {code, message, ...details}}` with the status that belongs to `code`. */
export function errorResponse(code: ErrorCode, message: string, headers: Record<string, string> = {}, details: Record<string, unknown> = {}): Response {
  return json({ error: { ...details, code, message } }, STATUS[code], headers);
}

/** Thrown by handlers to end a request with a JSON error. */
export class HttpError extends Error {
  readonly code: ErrorCode;
  /** Extra fields for the client, e.g. the new price on `price_changed`. */
  readonly details: Record<string, unknown>;
  constructor(code: ErrorCode, message: string, details: Record<string, unknown> = {}) {
    super(message);
    this.code = code;
    this.details = details;
  }
}
