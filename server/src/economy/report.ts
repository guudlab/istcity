/**
 * Price and income distribution of the for-sale buildings (ROADMAP 4.1 checkpoint).
 * Pure: takes curated buildings, returns quantiles per mahalle and overall.
 */
import type { EconomyConfig } from "./config.ts";
import { incomePerHour, listPrice, type PriceInput } from "./price.ts";

/** One for-sale building with what the price needs. */
export interface PricedInput extends PriceInput { building_id: string; category: string; mahalle_key: string; zone_factor: number }
/** Quantiles of a list of whole numbers. */
export interface Spread { n: number; min: number; p25: number; median: number; p75: number; p90: number; max: number; sum: number }
/** Report for the checkpoint. */
export interface EconomyReport { all: Spread; income_per_hour: Spread; payback_hours: Spread; by_mahalle: Record<string, Spread>; affordable_with_grant: number }

/** Nearest-rank quantiles; an empty list gives zeros. */
export function spread(values: readonly number[]): Spread {
  const v = [...values].sort((a, b) => a - b);
  const q = (f: number) => (v.length === 0 ? 0 : v[Math.min(v.length - 1, Math.max(0, Math.ceil(f * v.length) - 1))]);
  return { n: v.length, min: v[0] ?? 0, p25: q(0.25), median: q(0.5), p75: q(0.75), p90: q(0.9), max: v[v.length - 1] ?? 0, sum: v.reduce((s, x) => s + x, 0) };
}

/** Prices every building and summarises. */
export function economyReport(items: readonly PricedInput[], cfg: EconomyConfig): EconomyReport {
  const prices: number[] = [], incomes: number[] = [], payback: number[] = [];
  const byM = new Map<string, number[]>();
  let affordable = 0;
  for (const b of items) {
    const p = listPrice(b, cfg, b.zone_factor);
    const i = incomePerHour(p, b.category, cfg);
    prices.push(p); incomes.push(i); payback.push(Math.round(p / i));
    if (p <= cfg.starting_grant) affordable++;
    const l = byM.get(b.mahalle_key) ?? [];
    l.push(p); byM.set(b.mahalle_key, l);
  }
  const by_mahalle: Record<string, Spread> = {};
  for (const [k, l] of [...byM].sort()) by_mahalle[k] = spread(l);
  return { all: spread(prices), income_per_hour: spread(incomes), payback_hours: spread(payback), by_mahalle, affordable_with_grant: affordable };
}
