/**
 * Phase 8 partnership rules (architecture §21): config validation, book value, the income split,
 * share price bounds and the fee. Pure, whole-Akçe integer maths; the database functions in
 * migration `phase8_partnerships` must give the same numbers.
 */
import { hundredths } from "./business.ts";

/** `partnership` block of economy/config.json (§21.1). */
export interface PartnershipConfig {
  units: number; max_sold_units: number; max_partners: number; max_partnerships: number;
  manager_cut: number; min_unit_price: number; max_unit_price: number; trade_fee: number;
  invite_hours: number; listing_days: number; max_listings_per_building: number;
}

/** One holder's share of a payout. */
export interface Holder { user_id: string; units: number }

const int = (v: unknown, lo: number, hi: number): boolean => Number.isSafeInteger(v) && (v as number) >= lo && (v as number) <= hi;
const num = (v: unknown, lo: number, hi: number): boolean => typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi;
const twoDecimals = (v: number): boolean => Math.abs(v * 100 - Math.round(v * 100)) < 1e-9;

/** Throws with the first broken field. Fractions must have at most two decimals (SQL uses hundredths). */
export function validatePartnership(raw: unknown): PartnershipConfig {
  const p = raw as PartnershipConfig;
  const fail = (f: string): never => { throw new Error(`partnership config: bad ${f}`); };
  if (typeof p !== "object" || p === null) fail("partnership");
  if (!int(p.units, 2, 100)) fail("units");
  if (!int(p.max_sold_units, 1, p.units - 1) || p.units - p.max_sold_units < p.max_sold_units) fail("max_sold_units (the manager keeps at least half)");
  if (!int(p.max_partners, 1, p.max_sold_units)) fail("max_partners");
  if (!int(p.max_partnerships, 1, 100)) fail("max_partnerships");
  if (!num(p.manager_cut, 0, 0.5) || !twoDecimals(p.manager_cut)) fail("manager_cut");
  if (!num(p.min_unit_price, 0.01, 1) || !twoDecimals(p.min_unit_price)) fail("min_unit_price");
  if (!num(p.max_unit_price, 1, 100) || !twoDecimals(p.max_unit_price)) fail("max_unit_price");
  if (!num(p.trade_fee, 0, 0.5) || !twoDecimals(p.trade_fee)) fail("trade_fee");
  if (!int(p.invite_hours, 1, 720) || !int(p.listing_days, 1, 60)) fail("invite_hours/listing_days");
  if (!int(p.max_listings_per_building, 1, 20)) fail("max_listings_per_building");
  return p;
}

/** Book value of a building (§21.1): what its owner paid for it plus Akçe spent on its business. */
export function bookValue(price_paid: number, business_spent: number): number {
  return price_paid + business_spent;
}

/** Value of one share: book value / units, rounded down. */
export function unitValue(p: PartnershipConfig, book_value: number): number {
  return Math.floor(book_value / p.units);
}

/** Allowed price of one share (§21.1): min_unit_price × to max_unit_price × the unit value, at least 1. */
export function unitPriceBounds(p: PartnershipConfig, unit_value: number): { min: number; max: number } {
  const min = Math.max(1, Math.ceil((unit_value * hundredths(p.min_unit_price)) / 100));
  const max = Math.max(min, Math.floor((unit_value * hundredths(p.max_unit_price)) / 100));
  return { min, max };
}

/** Fee on a share trade in whole Akçe, rounded half up (same rounding as the §18.4 trade fee). */
export function shareFee(p: PartnershipConfig, amount: number): number {
  return Math.floor((2 * amount * hundredths(p.trade_fee) + 100) / 200);
}

/** Manager's units: everything the partners do not hold. */
export function managerUnits(p: PartnershipConfig, partners: readonly Holder[]): number {
  return p.units - partners.reduce((s, h) => s + h.units, 0);
}

/**
 * Splits `earned` Akçe of one building (§21.1): the manager's cut first, then each partner gets
 * floor(pool × units / total units); the manager gets everything left (own units, cut, remainder).
 * With no partners the manager gets `earned`, exactly the Phase 4/5 payout.
 */
export function splitIncome(p: PartnershipConfig, earned: number, manager_id: string, partners: readonly Holder[]): Map<string, number> {
  const out = new Map<string, number>();
  const cut = Math.floor((earned * hundredths(p.manager_cut)) / 100);
  const pool = earned - cut;
  let paid = 0;
  for (const h of partners) {
    const a = Math.floor((pool * h.units) / p.units);
    out.set(h.user_id, a);
    paid += a;
  }
  out.set(manager_id, earned - paid);
  return out;
}

/** A holder's income per hour for display (§21.4): rate × (1 − cut) × units / total, plus the cut for the manager. */
export function shareIncomePerHour(p: PartnershipConfig, income_per_hour: number, units: number, is_manager: boolean): number {
  const keep = (income_per_hour * (100 - hundredths(p.manager_cut)) * units) / (100 * p.units);
  const cut = is_manager ? (income_per_hour * hundredths(p.manager_cut)) / 100 : 0;
  return Math.round((keep + cut) * 10) / 10;
}

/** A holder's part of the building in net worth (§21.5): book value × units / total, rounded down. */
export function netWorthShare(p: PartnershipConfig, book_value: number, units: number): number {
  return Math.floor((book_value * units) / p.units);
}
