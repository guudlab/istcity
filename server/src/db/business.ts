/**
 * Business calls behind the Phase 5 endpoints (architecture §17.6). Reads run as `icitylive_api`;
 * writes go through game.open_business / buy_upgrade / start_event / complete_event, which the API
 * role may only execute. Costs shown to the client come from the same integer maths as the database.
 */
import { brandIn } from "../economy/brands.ts";
import { asApi, type Sql, type Tx } from "./client.ts";
import { HttpError } from "../http/responses.ts";
import {
  allowedTypes, businessType, cleanBusinessName, defaultBusinessName, levelCost, openCost, upgradeCost, validateCatalog,
  type BusinessCatalog,
} from "../economy/business.ts";
import { BUSINESS_COLS, ensurePlayer, eventOf, unwrap, type BusinessInfo, type EventInfo } from "./economy.ts";

const iso = (v: unknown): string => new Date(v as string).toISOString();

/** The catalog of the newest economy version, or 503 before the first Phase 5 import. */
export async function catalog(tx: Tx | Sql): Promise<{ economy_version: number; catalog: BusinessCatalog }> {
  const [r] = await tx`select economy_version, config -> 'businesses' as c from game.economy_versions order by economy_version desc limit 1`;
  if (r === undefined || r.c === null) throw new HttpError("economy_unavailable", "businesses not configured");
  return { economy_version: Number(r.economy_version), catalog: validateCatalog(r.c) };
}

/** The catalog for clients: everything except the blocked-word list. */
export function publicCatalog(c: BusinessCatalog): Omit<BusinessCatalog, "name"> & { name: { min: number; max: number } } {
  return { ...c, name: { min: c.name.min, max: c.name.max } };
}

/** One owned property with what the business screen needs (§17.6, §17.7). */
export interface PropertyDetail {
  property_id: string; building_id: string | null; region: string; chunk: [number, number] | null;
  category: string | null; area_m2: number | null; place: string | null;
  price_paid: number; income_per_hour: number; cap_hours: number; pending: number;
  last_collected_at: string; full_at: string; server_time: string;
  business: BusinessInfo | null; event: EventInfo | null;
  /** Akçe costs for the next actions; null when not possible. */
  costs: { open: number | null; level: number | null; upgrades: Record<string, number> };
  /** Types this building may host (only when it has no business). */
  allowed_types: string[];
  default_name: string | null;
  events_today: number; events_daily_limit: number;
}

/** The detail of a property the player owns, or 404/403. Offers due events first. */
export async function propertyDetail(sql: Sql, userId: string, propertyId: string): Promise<PropertyDetail> {
  return await asApi(sql, async (tx) => {
    const { catalog: cat } = await catalog(tx);
    await tx`select game.refresh_events(${userId})`;
    const [r] = await tx.unsafe(`
      select o.property_id::text as property_id, o.owner_id::text as owner_id, p.region, b.building_id, b.chunk_i, b.chunk_j,
             b.category, b.area_m2, coalesce(b.address, b.name, m.name) as place,
             o.price_paid, o.income_per_hour, o.cap_hours, o.last_collected_at, now() as server_time,
             game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours) as pending,
             o.last_collected_at + make_interval(hours => o.cap_hours) as full_at, ${BUSINESS_COLS},
             (select count(*) from game.business_events d where d.owner_id = $2 and d.status = 'done'
                and d.completed_at >= game.istanbul_day_start())::int as events_today
      from game.ownership o
      join game.properties p using (property_id)
      left join map.snapshots s on s.region = p.region and s.is_current
      left join game.property_buildings pb on pb.property_id = o.property_id and pb.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
      left join map.mahalleler m on m.snapshot_id = b.snapshot_id and m.mahalle_key = b.mahalle_key
      where o.property_id = $1`, [propertyId, userId]);
    if (r === undefined) throw new HttpError("not_found", "no such owned property");
    if (r.owner_id !== userId) throw new HttpError("not_owner", "not your property");
    const business = (r.business ?? null) as BusinessInfo | null;
    const price = Number(r.price_paid);
    const area = r.area_m2 === null ? null : Number(r.area_m2);
    const types = business === null && r.category !== null ? allowedTypes(cat, r.category as string, area ?? 0) : [];
    const upgrades: Record<string, number> = {};
    if (business !== null) {
      for (const u of businessType(cat, business.type)?.upgrades ?? []) {
        if (!business.upgrades.includes(u.id)) upgrades[u.id] = upgradeCost(cat, price, business.type, u.id)!;
      }
    }
    return {
      property_id: r.property_id as string, building_id: (r.building_id ?? null) as string | null, region: r.region as string,
      chunk: r.chunk_i === null ? null : [Number(r.chunk_i), Number(r.chunk_j)] as [number, number],
      category: (r.category ?? null) as string | null, area_m2: area, place: (r.place ?? null) as string | null,
      price_paid: price, income_per_hour: Number(r.income_per_hour), cap_hours: Number(r.cap_hours), pending: Number(r.pending),
      last_collected_at: iso(r.last_collected_at), full_at: iso(r.full_at), server_time: iso(r.server_time),
      business, event: eventOf(r.event),
      costs: {
        open: business === null && types.length > 0 ? openCost(cat, price) : null,
        level: business === null ? null : levelCost(cat, price, business.level),
        upgrades,
      },
      allowed_types: types.map((t) => t.id),
      default_name: types.length > 0 ? defaultBusinessName(cat, types[0], (r.place ?? null) as string | null) : null,
      events_today: Number(r.events_today), events_daily_limit: cat.events.daily_limit,
    };
  });
}

/** Result of an open or upgrade: the property's new numbers and the wallet. */
export interface BusinessWrite {
  property_id: string; cost: number; settled: number; business: BusinessInfo;
  income_per_hour: number; cap_hours: number; balance: number; replayed: boolean;
}

function writeResult(r: Record<string, unknown>): BusinessWrite {
  return {
    property_id: String(r.property_id), cost: Number(r.cost), settled: Number(r.settled), business: r.business as BusinessInfo,
    income_per_hour: Number(r.income_per_hour), cap_hours: Number(r.cap_hours), balance: Number(r.balance), replayed: r.replayed === true,
  };
}

/** Opens a business (game.open_business); the name is cleaned and checked here (§17.1). */
export async function openBusiness(sql: Sql, userId: string, propertyId: string, type: string, rawName: string, expectedCost: number, key: string): Promise<BusinessWrite> {
  await ensurePlayer(sql, userId);
  const r = await asApi(sql, async (tx) => {
    const { catalog: cat } = await catalog(tx);
    const name = cleanBusinessName(cat, rawName);
    if (name === null) throw new HttpError("bad_name", `name must be ${cat.name.min}-${cat.name.max} letters, digits, spaces or ' . - & /, and polite`);
    if (brandIn(name) !== null) throw new HttpError("brand_name", "real brand names cannot be used (§22.2)");
    return (await tx`select game.open_business(${userId}, ${propertyId}, ${type}, ${name}, ${expectedCost}, ${key}) as r`)[0].r as Record<string, unknown>;
  });
  return writeResult(unwrap(r));
}

/** Buys an upgrade or the next level (game.buy_upgrade). */
export async function buyUpgrade(sql: Sql, userId: string, propertyId: string, upgrade: string, expectedCost: number, key: string): Promise<BusinessWrite> {
  await ensurePlayer(sql, userId);
  const r = await asApi(sql, async (tx) => (await tx`select game.buy_upgrade(${userId}, ${propertyId}, ${upgrade}, ${expectedCost}, ${key}) as r`)[0].r as Record<string, unknown>);
  return writeResult(unwrap(r));
}

/** Starts an offered event (game.start_event). */
export async function startEvent(sql: Sql, userId: string, eventId: string): Promise<{ event_id: string; tasks: number; started_at: string; window_s: number; min_s: number }> {
  await ensurePlayer(sql, userId);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.start_event(${userId}, ${eventId}) as r`)[0].r as Record<string, unknown>));
  return { event_id: String(r.event_id), tasks: Number(r.tasks), started_at: iso(r.started_at), window_s: Number(r.window_s), min_s: Number(r.min_s) };
}

/** Completes a started event and pays its reward (game.complete_event). */
export async function completeEvent(sql: Sql, userId: string, eventId: string, key: string): Promise<{ event_id: string; property_id: string; reward: number; balance: number; events_today: number; replayed: boolean }> {
  await ensurePlayer(sql, userId);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.complete_event(${userId}, ${eventId}, ${key}) as r`)[0].r as Record<string, unknown>));
  return { event_id: String(r.event_id), property_id: String(r.property_id), reward: Number(r.reward), balance: Number(r.balance), events_today: Number(r.events_today), replayed: r.replayed === true };
}
