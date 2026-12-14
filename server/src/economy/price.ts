/**
 * List price and hourly income of a property (architecture §15.2, §15.3). Pure.
 * Money is always a whole number of Akçe; only the factors are fractional.
 */
import type { EconomyConfig } from "./config.ts";

/** Facts the price reads (same names as map.buildings / the curation input). */
export interface PriceInput { area_m2: number; frontage_m: number | null; landmark_dist_m: number | null }

const clamp = (v: number, lo: number, hi: number): number => Math.min(hi, Math.max(lo, v));

/** Rounds a positive amount to `digits` significant digits (12 345 → 12 300 with 3). Never below 1. */
export function roundSignificant(v: number, digits: number): number {
  if (!(v > 0)) return 1;
  const step = 10 ** Math.max(0, Math.floor(Math.log10(v)) + 1 - digits);
  return Math.max(1, Math.round(v / step) * step);
}

/** Main-street frontage factor: 1 … 1 + frontage_max_bonus, linear up to frontage_cap_m. */
export function frontageFactor(frontage_m: number | null, cfg: EconomyConfig): number {
  const p = cfg.price;
  return 1 + p.frontage_max_bonus * (Math.min(Math.max(frontage_m ?? 0, 0), p.frontage_cap_m) / p.frontage_cap_m);
}

/** Landmark proximity factor: full bonus up to landmark_full_m, none from landmark_zero_m; unknown distance → 1. */
export function landmarkFactor(dist_m: number | null, cfg: EconomyConfig): number {
  const p = cfg.price;
  if (dist_m === null) return 1;
  return 1 + p.landmark_max_bonus * clamp((p.landmark_zero_m - dist_m) / (p.landmark_zero_m - p.landmark_full_m), 0, 1);
}

/** List price in Akçe. `zoneFactor` comes from zones.json (`price_factor`, default 1). */
export function listPrice(b: PriceInput, cfg: EconomyConfig, zoneFactor = 1): number {
  const p = cfg.price;
  const size = clamp(b.area_m2, p.min_area_m2, p.max_area_m2);
  const raw = p.per_m2 * size * frontageFactor(b.frontage_m, cfg) * landmarkFactor(b.landmark_dist_m, cfg) * zoneFactor;
  return roundSignificant(raw, p.significant_digits);
}

/** Akçe per hour for a property of `category` bought at `price` (at least 1). */
export function incomePerHour(price: number, category: string, cfg: EconomyConfig): number {
  const i = cfg.income;
  const f = Object.hasOwn(i.category_factor, category) ? i.category_factor[category] : i.default_category_factor;
  return Math.max(1, Math.round(price * i.rate_per_hour * f));
}

/**
 * Income earned since `lastCollectedMs` at `nowMs` (server clock), capped at cap_hours.
 * Whole Akçe, rounded down; the database function game.collect does the same maths.
 */
export function pendingIncome(incomePerHourAkce: number, lastCollectedMs: number, nowMs: number, cfg: EconomyConfig): number {
  const secs = Math.floor(clamp(nowMs - lastCollectedMs, 0, cfg.income.cap_hours * 3_600_000) / 1000);
  return Math.floor((incomePerHourAkce * secs) / 3600);
}

/** When the store of a property is full (ms since epoch). */
export function fullAt(lastCollectedMs: number, cfg: EconomyConfig): number {
  return lastCollectedMs + cfg.income.cap_hours * 3_600_000;
}
