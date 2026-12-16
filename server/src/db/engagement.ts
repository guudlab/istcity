/**
 * Daily engagement calls behind the Phase 7 endpoints (architecture §20.7). Reads run as
 * `icitylive_api`; every reward goes through a security-definer function of migration
 * `phase7_daily`. The day's tasks are picked here (pure `pickTasks`) from the facts the database
 * reports and stored once by `game.ensure_daily_tasks`.
 */
import { asApi, type Sql, type Tx } from "./client.ts";
import { HttpError } from "../http/responses.ts";
import { istanbulDay, pickTasks, validateEngagement, type EngagementConfig, type TaskFacts } from "../economy/engagement.ts";
import { unwrap } from "./economy.ts";
import { ensureSocialPlayer, nameOf } from "./social.ts";
import type { Player } from "../app.ts";

type Row = Record<string, unknown>;
const fn = async (sql: Sql, call: (tx: Tx) => Promise<Row[]>): Promise<Row> => (await asApi(sql, call))[0].r as Row;

/** The engagement block of the newest economy version, or 503 before economy v4 is imported. */
async function config(sql: Sql): Promise<EngagementConfig> {
  const [c] = await asApi(sql, (tx) => tx`select config -> 'engagement' as e from game.economy_versions order by economy_version desc limit 1`);
  if (c === undefined || c.e === null || c.e === undefined) throw new HttpError("economy_unavailable", "engagement not configured");
  return validateEngagement(c.e);
}

/** Picks and stores today's tasks if the player has none yet (§20.3). */
async function ensureTasks(sql: Sql, p: Player, eng: EngagementConfig): Promise<void> {
  const facts = (await fn(sql, (tx) => tx`select game.task_facts(${p.userId}) as r`)) as unknown as TaskFacts;
  const picked = pickTasks(eng, p.userId, istanbulDay(new Date()), {
    buildings: Number(facts.buildings), businesses: Number(facts.businesses), empty_buildings: Number(facts.empty_buildings),
    max_properties: Number(facts.max_properties), has_name: facts.has_name === true, linked: facts.linked === true,
  });
  await asApi(sql, (tx) => tx`select game.ensure_daily_tasks(${p.userId}, ${picked.map((k) => k.id)}::text[], ${picked.map((k) => k.target)}::int[])`);
}

/** Streak, today's tasks with progress and the bonus (GET /v1/me/daily). */
export async function daily(sql: Sql, p: Player): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  const eng = await config(sql);
  const [has] = await asApi(sql, (tx) => tx`select exists (select 1 from game.daily_tasks where user_id = ${p.userId} and day = game.istanbul_today()) as x`);
  if (has.x !== true) await ensureTasks(sql, p, eng);
  const { ok: _ok, ...state } = unwrap(await fn(sql, (tx) => tx`select game.daily_state(${p.userId}) as r`));
  return state;
}

/** Shapes a claim answer: amounts as numbers, `replayed` when the claim was already booked. */
function claimResult(r: Row): Row {
  const { ok: _ok, ...rest } = r;
  return { ...rest, amount: Number(r.amount), xp: Number(r.xp), balance: Number(r.balance), replayed: r.replayed === true };
}

/** Claims today's streak reward (game.claim_streak). */
export async function claimStreak(sql: Sql, p: Player): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  return claimResult(unwrap(await fn(sql, (tx) => tx`select game.claim_streak(${p.userId}) as r`)));
}

/** Claims one of today's tasks (game.claim_task). */
export async function claimTask(sql: Sql, p: Player, slot: number): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  return claimResult(unwrap(await fn(sql, (tx) => tx`select game.claim_task(${p.userId}, ${slot}) as r`)));
}

/** Claims today's bonus after every task (game.claim_bonus). */
export async function claimBonus(sql: Sql, p: Player): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  return claimResult(unwrap(await fn(sql, (tx) => tx`select game.claim_bonus(${p.userId}) as r`)));
}

// ---- Achievements (§20.4, step 7.3) ----

/** One achievement as the client sees it. */
export interface AchievementState {
  id: string; name: string; targets: number[]; progress: number; claimed: number; next_target: number | null; claimable: boolean;
}

/** Every achievement with progress and claimed tiers (GET /v1/me/achievements). */
export async function achievements(sql: Sql, p: Player): Promise<{ tiers: Row[]; achievements: AchievementState[] }> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await fn(sql, (tx) => tx`select game.achievements_state(${p.userId}) as r`));
  const list = (r.achievements as Row[]).map((a) => ({
    id: String(a.id), name: String(a.name), targets: (a.targets as number[]).map(Number), progress: Number(a.progress),
    claimed: Number(a.claimed), next_target: a.next_target === null || a.next_target === undefined ? null : Number(a.next_target),
    claimable: a.claimable === true,
  }));
  return { tiers: r.tiers as Row[], achievements: list };
}

/** Claims tier `tier` (1 = bronze) of an achievement (game.claim_achievement). */
export async function claimAchievement(sql: Sql, p: Player, id: string, tier: number): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  return claimResult(unwrap(await fn(sql, (tx) => tx`select game.claim_achievement(${p.userId}, ${id}, ${tier}) as r`)));
}

/** Badges shown on another player's card: count and the three best. */
export async function badges(sql: Sql, userId: string): Promise<{ count: number; top: { id: string; tier: number }[] }> {
  const r = await fn(sql, (tx) => tx`select game.badges(${userId}) as r`);
  return { count: Number(r.count), top: (r.top as Row[]).map((b) => ({ id: String(b.id), tier: Number(b.tier) })) };
}

// ---- Notifications (§20.5, step 7.4) ----

/** One inbox row as the client sees it; `from_name` is the other player's public name. */
export interface Notification {
  id: number; kind: string; property_id: string | null; amount: number | null; count: number | null;
  from: string | null; from_name: string | null; created_at: string; read: boolean;
}

/** The newest 30 notifications, older than `before` when given (GET /v1/me/notifications). */
export async function notifications(sql: Sql, p: Player, before: number | null): Promise<{ notifications: Notification[]; unread: number }> {
  await ensureSocialPlayer(sql, p);
  const rows = await asApi(sql, (tx) => tx`
    select n.id, n.kind, n.payload, n.created_at, n.read_at, pl.display_name as from_display
      from game.notifications n
      left join game.players pl on pl.user_id = (case when n.payload ->> 'from' ~ '^[0-9a-f-]{36}$' then (n.payload ->> 'from')::uuid end)
     where n.user_id = ${p.userId} and (${before}::bigint is null or n.id < ${before}::bigint)
     order by n.id desc limit 30`);
  const [u] = await asApi(sql, (tx) => tx`select count(*)::int as n from game.notifications where user_id = ${p.userId} and read_at is null`);
  return {
    unread: Number(u.n),
    notifications: rows.map((r) => {
      const pl = r.payload as Row;
      const from = typeof pl.from === "string" ? pl.from : null;
      return {
        id: Number(r.id), kind: String(r.kind), property_id: typeof pl.property_id === "string" ? pl.property_id : null,
        amount: pl.amount === undefined ? null : Number(pl.amount), count: pl.count === undefined ? null : Number(pl.count),
        from, from_name: from === null ? null : nameOf(from, (r.from_display as string | null) ?? null),
        created_at: new Date(r.created_at as string).toISOString(), read: r.read_at !== null,
      };
    }),
  };
}

/** Marks notifications up to `upTo` read; returns the remaining unread count. */
export async function markRead(sql: Sql, p: Player, upTo: number): Promise<{ marked: number; unread: number }> {
  await ensureSocialPlayer(sql, p);
  const [m] = await asApi(sql, (tx) => tx`select game.mark_notifications_read(${p.userId}, ${upTo}) as n`);
  const [u] = await asApi(sql, (tx) => tx`select count(*)::int as n from game.notifications where user_id = ${p.userId} and read_at is null`);
  return { marked: Number(m.n), unread: Number(u.n) };
}

/** Heartbeat extras (§20.5): the dots and the reminder inputs. */
export interface Counts {
  unread: number;
  claimable: number;
  /** Live login streak and whether today is claimed. */
  streak: { current: number; claimed_today: boolean };
  /** ISO UTC time of the player's next business event, null without businesses. */
  next_event_at: string | null;
}

/** Heartbeat dots: unread notifications and claimable rewards; zeros on a database without Phase 7. */
export async function counts(sql: Sql, userId: string): Promise<Counts> {
  try {
    const r = await fn(sql, (tx) => tx`select game.me_counts(${userId}) as r`);
    const s = (r.streak ?? {}) as { current?: number; claimed_today?: boolean };
    return {
      unread: Number(r.unread), claimable: Number(r.claimable),
      streak: { current: Number(s.current ?? 0), claimed_today: s.claimed_today === true },
      next_event_at: typeof r.next_event_at === "string" ? r.next_event_at : null,
    };
  } catch (e) {
    console.error("me_counts failed", e);
    return { unread: 0, claimable: 0, streak: { current: 0, claimed_today: false }, next_event_at: null };
  }
}
