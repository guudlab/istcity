/**
 * Phase 7 daily engagement rules (architecture §20): config validation, the login streak, daily
 * task picking and rewards, achievement tiers and the daily reward faucet for the economy report.
 * Pure. The database functions of migration `phase7_engagement` (step 7.2) book what these compute:
 * the API picks the day's tasks here and stores them once; claims re-check the amounts in SQL.
 */
import { divRound, hundredths } from "./business.ts";

/** What a task kind needs before it can be picked (§20.3). */
export type TaskNeed = "building" | "business" | "empty_building" | "room" | "name" | "linked";
/** One task kind of the catalog. */
export interface TaskKind { id: string; target: number; needs: TaskNeed }
/** One achievement tier (bronze, silver, gold). */
export interface AchievementTier { id: string; akce: number; xp: number }
/** One achievement: three ascending targets, one per tier. */
export interface Achievement { id: string; name: string; targets: number[] }
/** economy/engagement.json. */
export interface EngagementConfig {
  economy_version: number;
  streak: { rewards: number[]; xp: number };
  tasks: {
    per_day: number; reward_hours: number; reward_min: number; xp: number;
    bonus_hours: number; bonus_min: number; bonus_xp: number; kinds: TaskKind[];
  };
  achievements: { tiers: AchievementTier[]; list: Achievement[] };
  notifications: {
    keep: number; keep_days: number; max_scheduled: number;
    quiet_start_hour: number; quiet_end_hour: number; streak_reminder_hour: number;
  };
}

const NEEDS: readonly TaskNeed[] = ["building", "business", "empty_building", "room", "name", "linked"];
const ID = /^[a-z][a-z_]{1,23}$/;
const int = (v: unknown, lo: number, hi: number): boolean => Number.isSafeInteger(v) && (v as number) >= lo && (v as number) <= hi;
const num = (v: unknown, lo: number, hi: number): boolean => typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi;
const twoDecimals = (v: number): boolean => Math.abs(v * 100 - Math.round(v * 100)) < 1e-9;

/** Throws with the first broken field; returns the config typed when it is valid. */
export function validateEngagement(raw: unknown): EngagementConfig {
  const c = raw as EngagementConfig;
  const fail = (f: string): never => { throw new Error(`engagement config: bad ${f}`); };
  if (typeof c !== "object" || c === null) fail("file");
  if (!int(c.economy_version, 1, 1e6)) fail("economy_version");
  const s = c.streak ?? fail("streak");
  if (!Array.isArray(s.rewards) || s.rewards.length < 1 || s.rewards.length > 31 || !s.rewards.every((r) => int(r, 1, 1e6))) fail("streak.rewards");
  if (!int(s.xp, 0, 1000)) fail("streak.xp");
  const t = c.tasks ?? fail("tasks");
  if (!num(t.reward_hours, 0, 24) || !twoDecimals(t.reward_hours) || !int(t.reward_min, 0, 1e6) || !int(t.xp, 0, 1000)) fail("tasks.reward");
  if (!num(t.bonus_hours, 0, 48) || !twoDecimals(t.bonus_hours) || !int(t.bonus_min, 0, 1e6) || !int(t.bonus_xp, 0, 1000)) fail("tasks.bonus");
  if (!Array.isArray(t.kinds)) fail("tasks.kinds");
  const kindIds = new Set<string>();
  for (const k of t.kinds) {
    if (!ID.test(k?.id ?? "") || kindIds.has(k.id)) fail(`tasks.kinds.${k?.id}`);
    if (!int(k.target, 1, 100) || !NEEDS.includes(k.needs)) fail(`tasks.kinds.${k.id}`);
    kindIds.add(k.id);
  }
  if (!int(t.per_day, 1, t.kinds.length)) fail("tasks.per_day");
  const a = c.achievements ?? fail("achievements");
  if (!Array.isArray(a.tiers) || a.tiers.length < 1 || a.tiers.length > 5) fail("achievements.tiers");
  for (const tier of a.tiers) if (!ID.test(tier?.id ?? "") || !int(tier.akce, 0, 1e7) || !int(tier.xp, 0, 1e5)) fail(`achievements.tiers.${tier?.id}`);
  if (!Array.isArray(a.list) || a.list.length === 0) fail("achievements.list");
  const achIds = new Set<string>();
  for (const x of a.list) {
    if (!ID.test(x?.id ?? "") || achIds.has(x.id) || typeof x.name !== "string" || x.name.length === 0) fail(`achievements.list.${x?.id}`);
    if (!Array.isArray(x.targets) || x.targets.length !== a.tiers.length) fail(`achievements.list.${x.id}.targets`);
    x.targets.forEach((v, i) => { if (!int(v, 1, 1e12) || (i > 0 && v <= x.targets[i - 1])) fail(`achievements.list.${x.id}.targets`); });
    achIds.add(x.id);
  }
  const n = c.notifications ?? fail("notifications");
  if (!int(n.keep, 1, 10000) || !int(n.keep_days, 1, 365) || !int(n.max_scheduled, 0, 64)) fail("notifications.keep");
  if (!int(n.quiet_start_hour, 0, 23) || !int(n.quiet_end_hour, 0, 23) || !int(n.streak_reminder_hour, 0, 23)) fail("notifications.hours");
  return c;
}

// ---- Istanbul calendar days (§17.3; Turkey has no DST since 2016, but Intl handles it either way) ----

const dayFmt = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Istanbul", year: "numeric", month: "2-digit", day: "2-digit" });

/** The Istanbul calendar day of an instant as `YYYY-MM-DD` (same day as game.istanbul_day_start). */
export function istanbulDay(at: Date): string {
  return dayFmt.format(at);
}

/** Whole days from day `a` to day `b` (`YYYY-MM-DD`), e.g. 1 when `b` is the day after `a`. */
export function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
}

// ---- Login streak (§20.2) ----

/** A player's streak row; null before the first claim. */
export interface StreakState { current: number; longest: number; last_day: string }

/** Calendar day (1..n) paid for a streak of `current` days: 1–7, then 1–7 again. */
export function calendarDay(cfg: EngagementConfig, current: number): number {
  return ((Math.max(1, current) - 1) % cfg.streak.rewards.length) + 1;
}

/**
 * The streak after claiming on `today`: grows by one when the last claim was yesterday, otherwise
 * restarts at 1. Null when today was already claimed (the claim function answers `already_claimed`).
 */
export function claimStreak(prev: StreakState | null, today: string): StreakState | null {
  if (prev && prev.last_day === today) return null;
  const current = prev && daysBetween(prev.last_day, today) === 1 ? prev.current + 1 : 1;
  return { current, longest: Math.max(current, prev?.longest ?? 0), last_day: today };
}

/** The streak as it stands on `today` without claiming: 0 when it is already broken. */
export function liveStreak(prev: StreakState | null, today: string): number {
  if (!prev) return 0;
  const gap = daysBetween(prev.last_day, today);
  return gap === 0 || gap === 1 ? prev.current : 0;
}

/** Akçe for claiming streak day `current`. */
export function streakReward(cfg: EngagementConfig, current: number): number {
  return cfg.streak.rewards[calendarDay(cfg, current) - 1];
}

// ---- Daily tasks (§20.3) ----

/** What the server knows about a player when the day's tasks are picked. */
export interface TaskFacts { buildings: number; businesses: number; empty_buildings: number; max_properties: number; has_name: boolean; linked: boolean }

/** Whether a player with `f` can work on a task that needs `need`. */
export function canDo(need: TaskNeed, f: TaskFacts): boolean {
  switch (need) {
    case "building": return f.buildings > 0;
    case "business": return f.businesses > 0;
    case "empty_building": return f.empty_buildings > 0;
    case "room": return f.buildings < f.max_properties;
    case "name": return f.has_name;
    case "linked": return f.linked && f.has_name;
  }
}

/** 32-bit FNV-1a; stable across runtimes, so a re-pick gives the same tasks. */
export function fnv1a(text: string): number {
  let h = 0x811c9dc5;
  for (const byte of new TextEncoder().encode(text)) {
    h ^= byte;
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

/**
 * The day's tasks for a player: up to `per_day` different kinds the player can do, ordered by
 * fnv1a(user | day | kind), so the pick is stable for the day and differs between players and days.
 * A new player with nothing yet gets only what fits (at least `buy`, which needs room).
 */
export function pickTasks(cfg: EngagementConfig, userId: string, day: string, f: TaskFacts): TaskKind[] {
  return cfg.tasks.kinds
    .filter((k) => canDo(k.needs, f))
    .map((k) => ({ k, h: fnv1a(`${userId}|${day}|${k.id}`) }))
    .sort((a, b) => a.h - b.h || (a.k.id < b.k.id ? -1 : 1))
    .slice(0, cfg.tasks.per_day)
    .map((x) => x.k);
}

/** Whole Akçe for `hours` of `incomePerHour`, with a floor; integer maths like eventReward (§17.3). */
function hoursOfIncome(incomePerHour: number, hours: number, floor: number): number {
  return Math.max(floor, divRound(Math.max(0, Math.round(incomePerHour)) * hundredths(hours), 100));
}

/** Akçe for one claimed task: max(reward_min, reward_hours × income). */
export function taskReward(cfg: EngagementConfig, incomePerHour: number): number {
  return hoursOfIncome(incomePerHour, cfg.tasks.reward_hours, cfg.tasks.reward_min);
}

/** Akçe for the day's bonus after all tasks: max(bonus_min, bonus_hours × income). */
export function bonusReward(cfg: EngagementConfig, incomePerHour: number): number {
  return hoursOfIncome(incomePerHour, cfg.tasks.bonus_hours, cfg.tasks.bonus_min);
}

// ---- Achievements (§20.4) ----

/** Number of tiers reached with `progress` (0 = none, tiers.length = all). */
export function tiersReached(a: Achievement, progress: number): number {
  return a.targets.filter((t) => progress >= t).length;
}

/**
 * Whether tier index `tier` (0-based) of `a` can be claimed: reached, not yet claimed and the
 * next in order (`claimed` = number of tiers already claimed).
 */
export function canClaimTier(a: Achievement, progress: number, claimed: number, tier: number): boolean {
  return tier === claimed && tier < a.targets.length && progress >= a.targets[tier];
}

// ---- Faucet (ROADMAP 7.1 checkpoint) ----

/** Akçe a player who claims everything gets per day from engagement, at an hourly income. */
export interface Faucet { streak_per_day: number; tasks_per_day: number; total_per_day: number }

/**
 * Daily engagement payout for a player with `incomePerHour` who claims the streak, every task and
 * the bonus every day. The streak is averaged over one calendar cycle.
 */
export function dailyFaucet(cfg: EngagementConfig, incomePerHour: number): Faucet {
  const streak = Math.round(cfg.streak.rewards.reduce((s, r) => s + r, 0) / cfg.streak.rewards.length);
  const tasks = cfg.tasks.per_day * taskReward(cfg, incomePerHour) + bonusReward(cfg, incomePerHour);
  return { streak_per_day: streak, tasks_per_day: tasks, total_per_day: streak + tasks };
}
