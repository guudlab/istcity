/**
 * Phase 6 social rules (architecture §18): config validation, player level, display names,
 * chat filtering, offer bounds and the trade fee. Pure; the database functions in
 * migration `phase6_social` mirror the numbers (level_of, price_bounds, pay_seller).
 */
import { fold } from "./business.ts";

/** `social` block of economy/config.json. */
export interface SocialConfig {
  trade_fee: number; min_offer: number; max_offer: number; offer_hours: number; max_open_offers: number;
  like_tip_pct: number; tips_per_owner_day: number; name_cooldown_days: number;
  chat_gap_s: number; chat_per_10min: number; chat_keep: number; reports_to_hide: number;
  chat_channels: string[];
}

const num = (v: unknown, lo: number, hi: number): boolean => typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi;

/** Throws with the first broken field. */
export function validateSocial(raw: unknown): SocialConfig {
  const s = raw as SocialConfig;
  const fail = (f: string): never => { throw new Error(`social config: bad ${f}`); };
  if (typeof s !== "object" || s === null) fail("social");
  if (!num(s.trade_fee, 0, 0.5)) fail("trade_fee");
  if (!num(s.min_offer, 0.01, 1) || !num(s.max_offer, 1, 100)) fail("min_offer/max_offer");
  if (!num(s.offer_hours, 1, 720) || !num(s.max_open_offers, 1, 50)) fail("offer_hours/max_open_offers");
  if (!num(s.like_tip_pct, 0, 0.5) || !num(s.tips_per_owner_day, 0, 1000)) fail("like_tip_pct/tips_per_owner_day");
  if (!num(s.name_cooldown_days, 0, 365)) fail("name_cooldown_days");
  if (!num(s.chat_gap_s, 0, 600) || !num(s.chat_per_10min, 1, 1000) || !num(s.chat_keep, 10, 10000)) fail("chat limits");
  if (!num(s.reports_to_hide, 1, 100)) fail("reports_to_hide");
  if (!Array.isArray(s.chat_channels) || s.chat_channels.length === 0 || !s.chat_channels.every((c) => /^[a-z][a-z0-9_]{1,31}$/.test(c))) fail("chat_channels");
  return s;
}

/** Player level from XP (§18.2): floor(sqrt(xp / 50)) + 1. Same as game.level_of. */
export function levelOf(xp: number): number {
  return Math.floor(Math.sqrt(Math.max(0, xp) / 50)) + 1;
}

/** XP needed to reach [level]. */
export function xpForLevel(level: number): number {
  return 50 * (Math.max(1, level) - 1) ** 2;
}

/**
 * Cleans a display name (§18.1): trim, single spaces; 3–20 characters; letters, digits, space,
 * `_` and `.`; no blocked word. Returns the name or null.
 */
export function cleanDisplayName(raw: string, blocked: readonly string[]): string | null {
  const name = String(raw ?? "").normalize("NFC").trim().replace(/\s+/g, " ");
  const len = [...name].length;
  if (len < 3 || len > 20 || !/^[\p{L}\p{N} _.]+$/u.test(name) || !/[\p{L}]/u.test(name)) return null;
  const set = new Set(blocked.map(fold));
  if (fold(name).split(/[^\p{L}\p{N}]+/u).some((w) => set.has(w))) return null;
  return name;
}

/** Guest label for a player without a name: "Misafir 4821" from the user id. */
export function guestName(userId: string): string {
  const digits = userId.replace(/[^0-9]/g, "");
  return `Misafir ${(digits.slice(-4) || "0000").padStart(4, "0")}`;
}

/**
 * Cleans a chat message (§18.6): trim, single spaces, control characters removed, 1–200
 * characters; blocked words are replaced by `***`. Returns null when nothing is left.
 */
export function cleanChat(raw: string, blocked: readonly string[]): string | null {
  // deno-lint-ignore no-control-regex
  const text = String(raw ?? "").normalize("NFC").replace(/[\u0000-\u001f\u007f]/g, " ").trim().replace(/\s+/g, " ");
  if ([...text].length < 1 || [...text].length > 200) return null;
  const set = new Set(blocked.map(fold));
  return text.split(/(\s+)/).map((w) => set.has(fold(w).replace(/[^\p{L}\p{N}]/gu, "")) ? "***" : w).join("");
}

/** Offer and listing bounds (§18.4): min_offer × and max_offer × the price the owner paid. */
export function priceBounds(s: SocialConfig, pricePaid: number): { min: number; max: number } {
  return { min: Math.max(1, Math.ceil(pricePaid * s.min_offer)), max: Math.floor(pricePaid * s.max_offer) };
}

/** Trade fee in whole Akçe, rounded half up (game.pay_seller). */
export function tradeFee(s: SocialConfig, amount: number): number {
  const pct = Math.round(s.trade_fee * 100);
  return Math.floor((2 * amount * pct + 100) / 200);
}

/** Owner tip for one like (§18.3): like_tip_pct of the hourly income, at least 1. */
export function likeTip(s: SocialConfig, incomePerHour: number): number {
  const hundredths = Math.round(incomePerHour * s.like_tip_pct * 100);
  return Math.max(1, Math.floor((2 * hundredths + 100) / 200));
}
