/**
 * Business catalog and formulas (architecture §17.1, §17.3). Pure: no database, no clock.
 * The committed catalog is `server/economy/businesses.json`; the database functions of step 5.2
 * do the same integer maths, and the client mirrors it for display only.
 */

/** What an upgrade changes. */
export type UpgradeEffect = "income_pct" | "event_reward_pct" | "cap_hours";
/** One-time upgrade of a business type ("Geliştirmeler"). */
export interface UpgradeDef { id: string; name: string; icon: string; cost: number; effect: UpgradeEffect; value: number; flavour: string }
/** A business type. */
export interface BusinessType {
  id: string; name: string; icon: string; income_factor: number;
  categories: string[]; min_area_m2: number;
  event: { id: string; title: string; task: string };
  upgrades: UpgradeDef[];
}
/** Server-timed active events (§17.3). */
export interface EventConfig {
  reward_hours: number; window_s: number; grace_s: number; min_s_per_task: number;
  tasks_min: number; tasks_max: number; spacing_min_minutes: number; spacing_max_minutes: number;
  offer_expires_minutes: number; daily_limit: number;
}
/** The whole catalog file. */
export interface BusinessCatalog {
  economy_version: number; open_cost: number; base_cap_hours: number;
  levels: { max: number; cost: number[]; income_mult: number[]; cap_hours_per_level: number };
  events: EventConfig;
  name: { min: number; max: number; blocked_words: string[] };
  types: BusinessType[];
}
/** The business state of one owned property (none = plain rent). */
export interface BusinessState { type: string; level: number; upgrades: readonly string[] }

const ID = /^[a-z][a-z0-9_]{1,31}$/;
const EFFECTS: readonly UpgradeEffect[] = ["income_pct", "event_reward_pct", "cap_hours"];
const share = (v: unknown): boolean => typeof v === "number" && Number.isFinite(v) && v > 0 && v <= 2;
const posInt = (v: unknown): boolean => Number.isSafeInteger(v) && (v as number) > 0;

/** Throws with the first broken field; returns the catalog typed when it is valid. */
export function validateCatalog(raw: unknown): BusinessCatalog {
  const c = raw as BusinessCatalog;
  const fail = (field: string): never => { throw new Error(`business catalog: bad ${field}`); };
  if (typeof c !== "object" || c === null) fail("file");
  if (!posInt(c.economy_version)) fail("economy_version");
  if (!share(c.open_cost) || !twoDecimals(c.open_cost)) fail("open_cost");
  if (!posInt(c.base_cap_hours) || c.base_cap_hours > 72) fail("base_cap_hours");
  const l = c.levels ?? fail("levels");
  if (!posInt(l.max) || l.max > 20) fail("levels.max");
  if (!Array.isArray(l.cost) || l.cost.length !== l.max - 1 || !l.cost.every((x) => share(x) && twoDecimals(x))) fail("levels.cost");
  if (!Array.isArray(l.income_mult) || l.income_mult.length !== l.max || l.income_mult[0] !== 1 || !l.income_mult.every(twoDecimals)) fail("levels.income_mult");
  for (let i = 1; i < l.income_mult.length; i++) if (!(l.income_mult[i] > l.income_mult[i - 1]) || l.income_mult[i] > 10) fail("levels.income_mult");
  if (!Number.isSafeInteger(l.cap_hours_per_level) || l.cap_hours_per_level < 0) fail("levels.cap_hours_per_level");
  const e = c.events ?? fail("events");
  if (!share(e.reward_hours) || !twoDecimals(e.reward_hours)) fail("events.reward_hours");
  for (const k of ["window_s", "grace_s", "min_s_per_task", "tasks_min", "tasks_max", "spacing_min_minutes", "spacing_max_minutes", "offer_expires_minutes", "daily_limit"] as const) {
    if (!posInt(e[k])) fail(`events.${k}`);
  }
  if (e.tasks_max < e.tasks_min) fail("events.tasks_max");
  if (e.spacing_max_minutes < e.spacing_min_minutes) fail("events.spacing_max_minutes");
  if (e.tasks_max * e.min_s_per_task > e.window_s) fail("events.min_s_per_task");
  const n = c.name ?? fail("name");
  if (!posInt(n.min) || !(n.max >= n.min) || n.max > 40 || !Array.isArray(n.blocked_words)) fail("name");
  if (!Array.isArray(c.types) || c.types.length === 0) fail("types");
  const seen = new Set<string>();
  for (const t of c.types) {
    if (!ID.test(t.id) || seen.has(t.id)) fail(`types.id ${t.id}`);
    seen.add(t.id);
    if (!t.name || !ID.test(t.icon)) fail(`types.${t.id}.name/icon`);
    if (!(t.income_factor >= 1 && t.income_factor <= 5) || !twoDecimals(t.income_factor)) fail(`types.${t.id}.income_factor`);
    if (!Array.isArray(t.categories) || t.categories.length === 0) fail(`types.${t.id}.categories`);
    if (!(t.min_area_m2 >= 0)) fail(`types.${t.id}.min_area_m2`);
    if (!t.event || !ID.test(t.event.id) || !t.event.title || !t.event.task) fail(`types.${t.id}.event`);
    if (!Array.isArray(t.upgrades) || t.upgrades.length === 0) fail(`types.${t.id}.upgrades`);
    const ups = new Set<string>();
    for (const u of t.upgrades) {
      if (!ID.test(u.id) || ups.has(u.id) || u.id === "level") fail(`types.${t.id}.upgrades.id ${u.id}`);
      ups.add(u.id);
      if (!u.name || !ID.test(u.icon) || !share(u.cost) || !twoDecimals(u.cost) || !twoDecimals(u.value) || !EFFECTS.includes(u.effect)) fail(`types.${t.id}.upgrades.${u.id}`);
      const ok = u.effect === "cap_hours" ? posInt(u.value) && u.value <= 24 : share(u.value);
      if (!ok) fail(`types.${t.id}.upgrades.${u.id}.value`);
    }
  }
  return c;
}

/** The type with `id`, or null. */
export function businessType(cat: BusinessCatalog, id: string): BusinessType | null {
  return cat.types.find((t) => t.id === id) ?? null;
}

/** Types a building of `category` and `area_m2` may host, in catalog order. */
export function allowedTypes(cat: BusinessCatalog, category: string, area_m2: number): BusinessType[] {
  return cat.types.filter((t) => t.categories.includes(category) && area_m2 >= t.min_area_m2);
}

/** A factor with at most two decimals as whole hundredths (1.55 → 155). */
export function hundredths(v: number): number {
  return Math.round(v * 100);
}

/** True when `v` has at most two decimals (all catalog factors must, so SQL and TS agree exactly). */
function twoDecimals(v: number): boolean {
  return Math.abs(v * 100 - Math.round(v * 100)) < 1e-9;
}

/** Integer division rounded half up, exact for non-negative safe integers. */
export function divRound(n: number, d: number): number {
  const twice = 2 * n + d, den = 2 * d;
  return (twice - (twice % den)) / den;
}

/**
 * Akçe cost as a share of the price paid, rounded to 3 significant digits, at least 1.
 * Exact integer maths (the share is whole hundredths), identical to game.share_cost in SQL.
 */
export function shareCost(price_paid: number, factor: number): number {
  const n = price_paid * hundredths(factor);            // value × 100, exact
  const whole = (n - (n % 100)) / 100;
  if (whole < 1) return 1;
  const step = 10 ** Math.max(0, String(whole).length - 3);
  return Math.max(1, divRound(n, step * 100) * step);
}

/** Cost to open a business in a building bought for `price_paid`. */
export function openCost(cat: BusinessCatalog, price_paid: number): number {
  return shareCost(price_paid, cat.open_cost);
}

/** Cost to go from `level` to `level + 1`, or null at the top level. */
export function levelCost(cat: BusinessCatalog, price_paid: number, level: number): number | null {
  if (level < 1 || level >= cat.levels.max) return null;
  return shareCost(price_paid, cat.levels.cost[level - 1]);
}

/** Cost of an upgrade of the business's type, or null if the type has no such upgrade. */
export function upgradeCost(cat: BusinessCatalog, price_paid: number, type: string, upgrade: string): number | null {
  const u = businessType(cat, type)?.upgrades.find((x) => x.id === upgrade);
  return u ? shareCost(price_paid, u.cost) : null;
}

function effectSum(cat: BusinessCatalog, b: BusinessState, effect: UpgradeEffect): number {
  const t = businessType(cat, b.type);
  if (!t) return 0;
  let s = 0;
  for (const u of t.upgrades) if (u.effect === effect && b.upgrades.includes(u.id)) s += u.value;
  return s;
}

/**
 * Akçe per hour of an owned property: rent × type × level × (1 + Σ income upgrades), rounded half
 * up, at least 1 (§17.1). Exact integer maths on hundredths, identical to game.business_income in SQL.
 */
export function businessIncome(cat: BusinessCatalog, base_income_per_hour: number, b: BusinessState | null): number {
  if (b === null) return base_income_per_hour;
  const t = businessType(cat, b.type);
  if (!t) return base_income_per_hour;
  const lvl = cat.levels.income_mult[Math.min(Math.max(b.level, 1), cat.levels.max) - 1];
  const n = base_income_per_hour * hundredths(t.income_factor) * hundredths(lvl) * (100 + hundredths(effectSum(cat, b, "income_pct")));
  return Math.max(1, divRound(n, 1_000_000));
}

/** Store cap in hours: base + per level above 1 + cap upgrades (§17.1). */
export function capHours(cat: BusinessCatalog, b: BusinessState | null): number {
  if (b === null) return cat.base_cap_hours;
  const lvl = Math.min(Math.max(b.level, 1), cat.levels.max);
  return cat.base_cap_hours + (lvl - 1) * cat.levels.cap_hours_per_level + effectSum(cat, b, "cap_hours");
}

/** Akçe paid for a completed event: reward_hours of income × (1 + Σ event upgrades), rounded half up, at least 1 (§17.3). */
export function eventReward(cat: BusinessCatalog, income_per_hour: number, b: BusinessState): number {
  const n = income_per_hour * hundredths(cat.events.reward_hours) * (100 + hundredths(effectSum(cat, b, "event_reward_pct")));
  return Math.max(1, divRound(n, 10_000));
}

/** Whether a completion `elapsed_s` after the start is accepted for an event of `tasks` orders. */
export function eventTiming(cat: BusinessCatalog, tasks: number, elapsed_s: number): "ok" | "too_fast" | "expired" {
  const e = cat.events;
  if (elapsed_s < tasks * e.min_s_per_task) return "too_fast";
  if (elapsed_s > e.window_s + e.grace_s) return "expired";
  return "ok";
}

/** Lower-case with Turkish dotted/dotless i, for the blocked-word check. */
export function fold(s: string): string {
  return s.replace(/İ/g, "i").replace(/I/g, "ı").toLocaleLowerCase("tr-TR");
}

/**
 * Cleans a business name (trim, single spaces) and checks it (§17.1): length, allowed characters
 * (letters, digits, space and ' . - & /), no blocked word as a whole word. Returns the clean name or null.
 */
export function cleanBusinessName(cat: BusinessCatalog, raw: string): string | null {
  const name = raw.normalize("NFC").trim().replace(/\s+/g, " ");
  const len = [...name].length;
  if (len < cat.name.min || len > cat.name.max) return null;
  if (!/^[\p{L}\p{N} '.&/-]+$/u.test(name) || !/[\p{L}\p{N}]/u.test(name)) return null;
  const words = fold(name).split(/[^\p{L}\p{N}]+/u).filter(Boolean);
  const blocked = new Set(cat.name.blocked_words.map(fold));
  if (words.some((w) => blocked.has(w))) return null;
  return name;
}

/** Default name: street (or mahalle) + type, cut to the maximum length ("Divanyolu Kafe"). */
export function defaultBusinessName(cat: BusinessCatalog, type: BusinessType, place: string | null): string {
  const street = (place ?? "").replace(/\s+(Caddesi|Cad\.?|Sokağı|Sokak|Sk\.?|Mahallesi|Mah\.?)$/u, "").trim();
  const name = street ? `${street} ${type.name}` : type.name;
  const clean = cleanBusinessName(cat, name);
  if (clean) return clean;
  return cleanBusinessName(cat, type.name.slice(0, cat.name.max)) ?? type.id;
}
