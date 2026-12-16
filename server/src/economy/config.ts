import { validateSocial, type SocialConfig } from "./social.ts";
import { validatePartnership, type PartnershipConfig } from "./partnership.ts";
/**
 * Economy configuration (architecture §15): the numbers behind prices, income and limits.
 * The committed file is `server/economy/config.json`; `validateEconomy` refuses bad values
 * so a typo in a PR fails the tests instead of reaching players.
 */
import { validateCatalog, type BusinessCatalog } from "./business.ts";
import { validateEngagement, type EngagementConfig } from "./engagement.ts";

/** Price constants (§15.2). */
export interface PriceConfig {
  per_m2: number; min_area_m2: number; max_area_m2: number;
  frontage_cap_m: number; frontage_max_bonus: number;
  landmark_full_m: number; landmark_zero_m: number; landmark_max_bonus: number;
  significant_digits: number;
}
/** Income constants (§15.3). */
export interface IncomeConfig {
  rate_per_hour: number; cap_hours: number;
  category_factor: Record<string, number>; default_category_factor: number;
}
/** The whole economy file; `businesses` is economy/businesses.json, merged in by `loadEconomy` (§17.1). */
export interface EconomyConfig {
  economy_version: number; currency: string; starting_grant: number; max_properties_per_player: number;
  price: PriceConfig; income: IncomeConfig; rate_limit: { writes_per_minute: number };
  businesses?: BusinessCatalog;
  social?: SocialConfig;
  partnership?: PartnershipConfig;
  engagement?: EngagementConfig;
}

const posInt = (v: unknown): boolean => Number.isSafeInteger(v) && (v as number) > 0;
const posNum = (v: unknown): boolean => typeof v === "number" && Number.isFinite(v) && v > 0;
const nonNeg = (v: unknown): boolean => typeof v === "number" && Number.isFinite(v) && v >= 0;

/** Throws with the first broken field; returns the config typed when it is valid. */
export function validateEconomy(raw: unknown): EconomyConfig {
  const c = raw as EconomyConfig;
  const fail = (field: string): never => { throw new Error(`economy config: bad ${field}`); };
  if (typeof c !== "object" || c === null) fail("file");
  if (!posInt(c.economy_version)) fail("economy_version");
  if (c.currency !== "AKC") fail("currency");
  if (!posInt(c.starting_grant)) fail("starting_grant");
  if (!posInt(c.max_properties_per_player)) fail("max_properties_per_player");
  const p = c.price ?? fail("price");
  if (!posNum(p.per_m2)) fail("price.per_m2");
  if (!posNum(p.min_area_m2) || !(p.max_area_m2 > p.min_area_m2)) fail("price.min_area_m2/max_area_m2");
  if (!posNum(p.frontage_cap_m) || !nonNeg(p.frontage_max_bonus)) fail("price.frontage");
  if (!nonNeg(p.landmark_full_m) || !(p.landmark_zero_m > p.landmark_full_m) || !nonNeg(p.landmark_max_bonus)) fail("price.landmark");
  if (!Number.isInteger(p.significant_digits) || p.significant_digits < 1 || p.significant_digits > 6) fail("price.significant_digits");
  const i = c.income ?? fail("income");
  if (!posNum(i.rate_per_hour) || i.rate_per_hour > 0.1) fail("income.rate_per_hour");
  if (!posNum(i.cap_hours) || i.cap_hours > 72) fail("income.cap_hours");
  if (typeof i.category_factor !== "object" || i.category_factor === null) fail("income.category_factor");
  for (const [k, v] of Object.entries(i.category_factor)) if (!posNum(v) || v > 5) fail(`income.category_factor.${k}`);
  if (!posNum(i.default_category_factor) || i.default_category_factor > 5) fail("income.default_category_factor");
  if (!posInt(c.rate_limit?.writes_per_minute)) fail("rate_limit.writes_per_minute");
  if (c.social !== undefined) validateSocial(c.social);
  if (c.partnership !== undefined) validatePartnership(c.partnership);
  return c;
}

/**
 * The config stored in game.economy_versions: economy/config.json with the business catalog
 * (economy/businesses.json) under `businesses` and, from economy v4, the engagement rules
 * (economy/engagement.json, §20) under `engagement`. All files must carry the same economy_version.
 */
export function mergeEconomy(rawConfig: unknown, rawCatalog: unknown, rawEngagement?: unknown): EconomyConfig {
  const cfg = validateEconomy(rawConfig);
  const businesses = validateCatalog(rawCatalog);
  if (businesses.economy_version !== cfg.economy_version) {
    throw new Error(`economy config: businesses.json has economy_version ${businesses.economy_version}, config.json ${cfg.economy_version}`);
  }
  if (rawEngagement === undefined) return { ...cfg, businesses };
  const engagement = validateEngagement(rawEngagement);
  if (engagement.economy_version !== cfg.economy_version) {
    throw new Error(`economy config: engagement.json has economy_version ${engagement.economy_version}, config.json ${cfg.economy_version}`);
  }
  return { ...cfg, businesses, engagement };
}
