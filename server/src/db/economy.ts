/**
 * Economy calls behind the Phase 4 endpoints (architecture §15.6). Reads run as
 * `icitylive_api`; every write goes through the database functions of §15.4
 * (game.grant_starting / purchase / collect), which the API role may only execute.
 */
import { asApi, type Sql, type Tx } from "./client.ts";
import { HttpError, isErrorCode } from "../http/responses.ts";

/** Wallet summary for the HUD. Times are ISO strings from the database clock. */
export interface Wallet {
  balance: number; pending: number; income_per_hour: number; cap_hours: number;
  properties: number; full_at: string | null; server_time: string;
}

/** One owned property with its store. */
export interface OwnedProperty {
  property_id: string; building_id: string | null; region: string; chunk: [number, number] | null;
  price_paid: number; income_per_hour: number; pending: number; full_at: string; acquired_at: string;
}

const iso = (v: unknown): string => new Date(v as string).toISOString();

/** Throws the function's error as an HttpError; returns the result when ok. */
function unwrap(r: Record<string, unknown>): Record<string, unknown> {
  if (r.ok === true) return r;
  const { ok: _ok, error, ...details } = r;
  if (isErrorCode(error)) throw new HttpError(error, String(error).replace(/_/g, " "), details);
  if (error === "no_wallet" || error === "no_player") throw new HttpError("bad_request", "call /v1/me first");
  throw new Error(`unexpected economy result ${JSON.stringify(r)}`);
}

/** Creates the player (if new) and their wallet with the starting grant; returns the balance. */
export async function ensurePlayer(sql: Sql, userId: string): Promise<{ created_at: string; balance: number }> {
  return await asApi(sql, async (tx) => {
    const [p] = await tx`
      insert into game.players (user_id) values (${userId})
      on conflict (user_id) do update set last_seen_at = now()
      returning created_at`;
    const [g] = await tx`select game.grant_starting(${userId}) as r`;
    const r = g.r as Record<string, unknown>;
    // Without an economy config (Phase 3 database) the player still works, with no wallet.
    if (r.ok !== true && r.error !== "economy_unavailable") unwrap(r);
    return { created_at: iso(p.created_at), balance: r.ok === true ? Number(r.balance) : 0 };
  });
}

/** Pending-income SQL for alias `o` (same maths as src/economy/price.ts and game.collect). */
const PENDING = "(o.income_per_hour * least(greatest(floor(extract(epoch from (now() - o.last_collected_at))), 0), $2::bigint)) / 3600";

async function capSeconds(tx: Tx): Promise<{ cap_s: number; cap_hours: number }> {
  const [e] = await tx`select config #>> '{income,cap_hours}' as h from game.economy_versions order by economy_version desc limit 1`;
  if (e === undefined) throw new HttpError("economy_unavailable", "economy not configured");
  const cap_hours = Number(e.h);
  return { cap_s: Math.round(cap_hours * 3600), cap_hours };
}

/** Balance, pending income over all properties, and when every store is full. */
export async function wallet(sql: Sql, userId: string): Promise<Wallet> {
  return await asApi(sql, async (tx) => {
    const { cap_s, cap_hours } = await capSeconds(tx);
    const [w] = await tx.unsafe(`
      select w.balance, now() as server_time,
             coalesce((select sum(${PENDING}) from game.ownership o where o.owner_id = $1), 0) as pending,
             coalesce((select sum(o.income_per_hour) from game.ownership o where o.owner_id = $1), 0) as iph,
             (select count(*) from game.ownership o where o.owner_id = $1) as n,
             (select max(o.last_collected_at) + make_interval(secs => $2::double precision) from game.ownership o where o.owner_id = $1) as full_at
      from game.wallets w where w.user_id = $1`, [userId, cap_s]);
    if (w === undefined) throw new HttpError("bad_request", "call /v1/me first");
    return {
      balance: Number(w.balance), pending: Number(w.pending), income_per_hour: Number(w.iph), cap_hours,
      properties: Number(w.n), full_at: w.full_at === null ? null : iso(w.full_at), server_time: iso(w.server_time),
    };
  });
}

/** The player's properties, newest first. */
export async function ownedProperties(sql: Sql, userId: string): Promise<OwnedProperty[]> {
  return await asApi(sql, async (tx) => {
    const { cap_s } = await capSeconds(tx);
    const rows = await tx.unsafe(`
      select o.property_id::text as property_id, p.region, b.building_id, b.chunk_i, b.chunk_j,
             o.price_paid, o.income_per_hour, o.acquired_at, ${PENDING} as pending,
             o.last_collected_at + make_interval(secs => $2::double precision) as full_at
      from game.ownership o
      join game.properties p using (property_id)
      left join map.snapshots s on s.region = p.region and s.is_current
      left join game.property_buildings pb on pb.property_id = o.property_id and pb.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
      where o.owner_id = $1
      order by o.acquired_at desc, o.property_id`, [userId, cap_s]);
    return rows.map((r) => ({
      property_id: r.property_id as string, building_id: (r.building_id ?? null) as string | null, region: r.region as string,
      chunk: r.chunk_i === null ? null : [Number(r.chunk_i), Number(r.chunk_j)] as [number, number],
      price_paid: Number(r.price_paid), income_per_hour: Number(r.income_per_hour), pending: Number(r.pending),
      full_at: iso(r.full_at), acquired_at: iso(r.acquired_at),
    }));
  });
}

/** Buys a property (game.purchase). Throws HttpError for every refusal. */
export async function purchase(sql: Sql, userId: string, propertyId: string, expectedPrice: number, key: string): Promise<{ property_id: string; price: number; income_per_hour: number; balance: number; replayed: boolean }> {
  await ensurePlayer(sql, userId);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.purchase(${userId}, ${propertyId}, ${expectedPrice}, ${key}) as r`)[0].r as Record<string, unknown>));
  return { property_id: String(r.property_id), price: Number(r.price), income_per_hour: Number(r.income_per_hour), balance: Number(r.balance), replayed: r.replayed === true };
}

/** Collects all income (game.collect). */
export async function collect(sql: Sql, userId: string, key: string): Promise<{ collected: number; properties: number; balance: number; replayed: boolean }> {
  await ensurePlayer(sql, userId);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.collect(${userId}, ${key}) as r`)[0].r as Record<string, unknown>));
  return { collected: Number(r.collected), properties: Number(r.properties), balance: Number(r.balance), replayed: r.replayed === true };
}
