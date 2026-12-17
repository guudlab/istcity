/**
 * Price and income distribution of the for-sale buildings (ROADMAP 4.1 checkpoint).
 * Pure: takes curated buildings, returns quantiles per mahalle and overall.
 */
import type { EconomyConfig } from "./config.ts";
import { incomePerHour, listPrice, type PriceInput } from "./price.ts";
import { bookValue, unitValue, type PartnershipConfig } from "./partnership.ts";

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

// ---- Phase 5 (ROADMAP 5.1 checkpoint): business paybacks and a simulated player ----

import {
  allowedTypes, businessIncome, capHours, eventReward, hundredths, levelCost, openCost, upgradeCost,
  type BusinessCatalog, type BusinessState, type BusinessType,
} from "./business.ts";

/** A for-sale building as the business report sees it (price and rent already computed). */
export interface ListedBuilding { building_id: string; category: string; area_m2: number; price: number; income_per_hour: number }
/** Payback of one action in hours of accrual (cost ÷ extra Akçe per hour). */
export interface PaybackRow { type: string; action: string; cost_share: number; payback_h: Spread }
/** What the 5.1 checkpoint prints. */
export interface BusinessReport { eligible_by_type: Record<string, number>; no_type: number; payback: PaybackRow[] }

/** Paybacks of opening, each level and each upgrade, over every for-sale building that allows the type. */
export function businessReport(items: readonly ListedBuilding[], cat: BusinessCatalog): BusinessReport {
  const eligible_by_type: Record<string, number> = {};
  let no_type = 0;
  const rows = new Map<string, { type: string; action: string; cost_share: number; v: number[] }>();
  const add = (type: string, action: string, share: number, cost: number, gain: number) => {
    const k = `${type}/${action}`;
    const r = rows.get(k) ?? { type, action, cost_share: share, v: [] };
    r.v.push(gain > 0 ? Math.round(cost / gain) : Number.MAX_SAFE_INTEGER);
    rows.set(k, r);
  };
  for (const b of items) {
    const types = allowedTypes(cat, b.category, b.area_m2);
    if (types.length === 0) no_type++;
    for (const t of types) {
      eligible_by_type[t.id] = (eligible_by_type[t.id] ?? 0) + 1;
      const opened: BusinessState = { type: t.id, level: 1, upgrades: [] };
      add(t.id, "open", cat.open_cost, openCost(cat, b.price), businessIncome(cat, b.income_per_hour, opened) - b.income_per_hour);
      for (let l = 1; l < cat.levels.max; l++) {
        const from = businessIncome(cat, b.income_per_hour, { ...opened, level: l });
        const to = businessIncome(cat, b.income_per_hour, { ...opened, level: l + 1 });
        add(t.id, `level ${l}→${l + 1}`, cat.levels.cost[l - 1], levelCost(cat, b.price, l)!, to - from);
      }
      for (const u of t.upgrades) {
        if (u.effect !== "income_pct") continue;
        const gain = businessIncome(cat, b.income_per_hour, { ...opened, upgrades: [u.id] }) - businessIncome(cat, b.income_per_hour, opened);
        add(t.id, u.id, u.cost, upgradeCost(cat, b.price, t.id, u.id)!, gain);
      }
    }
  }
  const payback = [...rows.values()].map((r) => ({ type: r.type, action: r.action, cost_share: r.cost_share, payback_h: spread(r.v) }));
  return { eligible_by_type, no_type, payback };
}

/** Assumptions of the simulated player. */
export interface PlayerHabits { sessions_per_day: number; events_per_day: number; days: number; buy_from_quantile: number; max_properties: number; starting_grant: number }
/** State of the simulated player at the end of a day. */
export interface PlayerDay { day: number; buildings: number; businesses: number; levels: number; upgrades: number; income_per_hour: number; balance: number; earned: number; spent: number; earned_events: number }

interface SimProp { b: ListedBuilding; type: BusinessType | null; state: BusinessState | null }

/**
 * A player who opens the app `sessions_per_day` times (evenly spaced, so stores never overflow when
 * the gap ≤ cap), plays `events_per_day` events on their best business and, in each session, spends
 * on whatever pays back fastest (buy the next building, open, level, upgrade) while affordable.
 * Buildings are bought from the sorted price list starting at `buy_from_quantile`. Deterministic.
 */
export function simulatePlayer(items: readonly ListedBuilding[], cat: BusinessCatalog, h: PlayerHabits): PlayerDay[] {
  const market = [...items].sort((a, b) => a.price - b.price);
  let next = Math.min(market.length - 1, Math.floor(market.length * h.buy_from_quantile));
  const props: SimProp[] = [];
  let balance = h.starting_grant, earned = 0, spent = 0, earnedEvents = 0;
  const out: PlayerDay[] = [];
  const gap = 24 / h.sessions_per_day;
  const income = (p: SimProp) => businessIncome(cat, p.b.income_per_hour, p.state);
  const eventsPerSession = h.events_per_day / h.sessions_per_day;
  let eventCarry = 0;
  for (let day = 1; day <= h.days; day++) {
    for (let s = 0; s < h.sessions_per_day; s++) {
      for (const p of props) {
        const got = Math.floor(income(p) * Math.min(gap, capHours(cat, p.state)));
        balance += got; earned += got;
      }
      eventCarry += eventsPerSession;
      while (eventCarry >= 1) {
        eventCarry -= 1;
        const best = props.filter((p) => p.state).sort((a, b) => income(b) - income(a))[0];
        if (best) { const r = eventReward(cat, income(best), best.state!); balance += r; earned += r; earnedEvents += r; }
      }
      for (;;) {
        const options: { cost: number; gain: number; apply: () => void }[] = [];
        if (props.length < h.max_properties && next < market.length) {
          const b = market[next];
          options.push({ cost: b.price, gain: b.income_per_hour, apply: () => { props.push({ b, type: null, state: null }); next++; } });
        }
        for (const p of props) {
          if (!p.state) {
            const t = allowedTypes(cat, p.b.category, p.b.area_m2).sort((a, b) => b.income_factor - a.income_factor)[0];
            if (!t) continue;
            const st: BusinessState = { type: t.id, level: 1, upgrades: [] };
            options.push({ cost: openCost(cat, p.b.price), gain: businessIncome(cat, p.b.income_per_hour, st) - income(p), apply: () => { p.type = t; p.state = st; } });
            continue;
          }
          const lc = levelCost(cat, p.b.price, p.state.level);
          if (lc !== null) {
            const st = { ...p.state, level: p.state.level + 1 };
            options.push({ cost: lc, gain: businessIncome(cat, p.b.income_per_hour, st) - income(p), apply: () => { p.state = st; } });
          }
          for (const u of p.type!.upgrades) {
            if (p.state.upgrades.includes(u.id)) continue;
            const st = { ...p.state, upgrades: [...p.state.upgrades, u.id] };
            const gain = u.effect === "income_pct" ? businessIncome(cat, p.b.income_per_hour, st) - income(p) : 0;
            options.push({ cost: upgradeCost(cat, p.b.price, p.type!.id, u.id)!, gain: Math.max(gain, 0.01), apply: () => { p.state = st; } });
          }
        }
        const best = options.sort((a, b) => a.cost / a.gain - b.cost / b.gain)[0];
        if (!best || best.cost > balance) break;
        balance -= best.cost; spent += best.cost; best.apply();
      }
    }
    const withBiz = props.filter((p) => p.state);
    out.push({
      day, buildings: props.length, businesses: withBiz.length,
      levels: withBiz.reduce((s, p) => s + p.state!.level, 0), upgrades: withBiz.reduce((s, p) => s + p.state!.upgrades.length, 0),
      income_per_hour: props.reduce((s, p) => s + income(p), 0), balance, earned, spent, earned_events: earnedEvents,
    });
  }
  return out;
}

/** One line of the 8.1 checkpoint: share payback vs. owning for one business type and state. */
export interface PartnershipRow { type: string; state: string; owner_payback_h: Spread; share_payback_h: Spread; raise_share: number }

/**
 * Partnership paybacks (ROADMAP 8.1): for every for-sale building and allowed type, with the
 * business just opened and at level 3, the hours of accrual for the owner's book value
 * (book ÷ income) and for one share bought at unit value (unit ÷ partner income per share).
 * `raise_share` is what selling all `max_sold_units` at unit value brings the manager, after the
 * fee, as a share of the book value.
 */
export function partnershipReport(items: readonly ListedBuilding[], cat: BusinessCatalog, p: PartnershipConfig): PartnershipRow[] {
  const rows = new Map<string, { type: string; state: string; o: number[]; s: number[] }>();
  const keepH = 100 - hundredths(p.manager_cut);
  for (const b of items) {
    for (const t of allowedTypes(cat, b.category, b.area_m2)) {
      let spent = openCost(cat, b.price);
      for (const level of [1, 3]) {
        if (level === 3) spent += levelCost(cat, b.price, 1)! + levelCost(cat, b.price, 2)!;
        const income = businessIncome(cat, b.income_per_hour, { type: t.id, level, upgrades: [] });
        const book = bookValue(b.price, spent);
        const k = `${t.id}/${level}`;
        const r = rows.get(k) ?? { type: t.id, state: level === 1 ? "opened" : "level 3", o: [], s: [] };
        r.o.push(Math.round(book / income));
        r.s.push(Math.round((unitValue(p, book) * 100 * p.units) / (income * keepH)));
        rows.set(k, r);
      }
    }
  }
  const raise = (p.max_sold_units * (p.units * 100 - p.units * hundredths(p.trade_fee))) / (p.units * p.units * 100);
  return [...rows.values()].map((r) => ({ type: r.type, state: r.state, owner_payback_h: spread(r.o), share_payback_h: spread(r.s), raise_share: raise }));
}
