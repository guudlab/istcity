/**
 * Partnership calls behind the Phase 8 endpoints (architecture §21.8). Reads run as
 * `icitylive_api`; every write goes through a security-definer function of migrations
 * `phase8_shares` / `phase8_share_trades`, which lock the building and every holder's wallet in a
 * fixed order (§21.6). A Postgres deadlock is still retried once here, as a second net.
 */
import { asApi, type Sql } from "./client.ts";
import { HttpError } from "../http/responses.ts";
import { levelOf } from "../economy/social.ts";
import { unwrap } from "./economy.ts";
import { ensureSocialPlayer, nameOf } from "./social.ts";
import type { Player } from "../app.ts";

type Row = Record<string, unknown>;
const iso = (v: unknown): string | null => (v === null || v === undefined ? null : new Date(v as string).toISOString());

/** Runs a write once more when Postgres picked it as a deadlock victim (SQLSTATE 40P01). */
export async function retryDeadlock<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    if ((e as { code?: string }).code === "40P01") return await fn();
    throw e;
  }
}

/** Calls one write function and unwraps its {ok, …} answer. */
async function write(sql: Sql, fn: string, args: unknown[]): Promise<Row> {
  const ph = args.map((_, i) => `$${i + 1}`).join(", ");
  return unwrap(await retryDeadlock(() => asApi(sql, async (tx) => (await tx.unsafe(`select game.${fn}(${ph}) as r`, args as never[]))[0].r as Row)));
}

/** Holder card: name and level. */
const holder = (id: string, name: unknown, xp: unknown, units: number) => ({ user_id: id, name: nameOf(id, (name ?? null) as string | null), level: levelOf(Number(xp)), units });

/** Cap table of a building with its unit value, price bounds and the listings the caller may see (§21.8). */
export async function partners(sql: Sql, p: Player, propertyId: string): Promise<Row> {
  return await asApi(sql, async (tx) => {
    const [o] = await tx`
      select o.owner_id::text as owner_id, pl.display_name, pl.xp, game.units_of(o.property_id, o.owner_id) as units,
             game.unit_price_bounds(o.property_id) as bounds, game.partnership('units', 10)::int as total,
             o.income_per_hour
      from game.ownership o join game.players pl on pl.user_id = o.owner_id where o.property_id = ${propertyId}`;
    if (o === undefined) throw new HttpError("not_found", "not owned by anyone");
    await tx`select game.expire_share_listings(${propertyId})`;
    const parts = await tx`
      select s.user_id::text as user_id, s.units, pl.display_name, pl.xp,
             (select sp.amount from game.split(${propertyId}, ${o.income_per_hour}::bigint) sp where sp.user_id = s.user_id) as iph
      from game.shares s join game.players pl using (user_id) where s.property_id = ${propertyId} order by s.units desc, s.acquired_at`;
    const lists = await tx`
      select l.listing_id::text as listing_id, l.seller_id::text as seller_id, l.units, l.unit_price, l.invitee_id::text as invitee_id,
             l.expires_at, sp.display_name as seller_name, ip.display_name as invitee_name
      from game.share_listings l join game.players sp on sp.user_id = l.seller_id left join game.players ip on ip.user_id = l.invitee_id
      where l.property_id = ${propertyId} and l.status = 'active'
        and (l.invitee_id is null or l.invitee_id = ${p.userId} or l.seller_id = ${p.userId})
      order by l.created_at`;
    const b = o.bounds as Row;
    const managerIph = (await tx`select amount from game.split(${propertyId}, ${o.income_per_hour}::bigint) where user_id = ${o.owner_id}`)[0];
    return {
      property_id: propertyId, units: Number(o.total), unit_value: Number(b.unit_value),
      unit_price: { min: Number(b.min), max: Number(b.max) },
      manager: { ...holder(o.owner_id as string, o.display_name, o.xp, Number(o.units)), income_per_hour: Number(managerIph?.amount ?? 0), is_me: o.owner_id === p.userId },
      partners: parts.map((r) => ({ ...holder(r.user_id as string, r.display_name, r.xp, Number(r.units)), income_per_hour: Number(r.iph), is_me: r.user_id === p.userId })),
      listings: lists.map((l) => ({
        listing_id: l.listing_id, units: Number(l.units), unit_price: Number(l.unit_price), price: Number(l.units) * Number(l.unit_price),
        expires_at: iso(l.expires_at), is_mine: l.seller_id === p.userId,
        seller: { user_id: l.seller_id, name: nameOf(l.seller_id as string, (l.seller_name ?? null) as string | null) },
        invitee: l.invitee_id === null ? null : { user_id: l.invitee_id, name: nameOf(l.invitee_id as string, (l.invitee_name ?? null) as string | null) },
      })),
    };
  });
}

/** Lists shares (game.create_share_listing); `inviteeName` is a display name, matched ignoring case. */
export async function createListing(sql: Sql, p: Player, propertyId: string, units: number, unitPrice: number, inviteeName: string | null): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  let invitee: string | null = null;
  if (inviteeName !== null) {
    const [u] = await asApi(sql, (tx) => tx`select user_id::text as id from game.players where lower(display_name) = lower(${inviteeName.trim()})`);
    if (u === undefined) throw new HttpError("not_found", "no player with that name");
    invitee = u.id as string;
  }
  const r = await write(sql, "create_share_listing", [p.userId, propertyId, units, unitPrice, invitee]);
  return { listing_id: r.listing_id, property_id: r.property_id, units: Number(r.units), unit_price: Number(r.unit_price),
    price: Number(r.price), invitee_id: r.invitee_id ?? null, expires_at: iso(r.expires_at) };
}

/** Cancel (seller) or decline (invitee) (game.close_share_listing). */
export async function closeListing(sql: Sql, p: Player, listingId: string, action: "cancel" | "decline"): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  const r = await write(sql, "close_share_listing", [p.userId, listingId, action]);
  return { listing_id: r.listing_id, status: r.status };
}

/** Buys a share listing (game.buy_share_listing). */
export async function buyListing(sql: Sql, p: Player, listingId: string, expected: number, key: string): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  const r = await write(sql, "buy_share_listing", [p.userId, listingId, expected, key]);
  return { listing_id: r.listing_id, property_id: r.property_id, units: Number(r.units), price: Number(r.price), fee: Number(r.fee),
    settled: Number(r.settled), balance: Number(r.balance), replayed: r.replayed === true };
}

/** The manager buys a partner out (game.buyout_partner). */
export async function buyout(sql: Sql, p: Player, propertyId: string, partnerId: string, expected: number, key: string): Promise<Row> {
  await ensureSocialPlayer(sql, p);
  const r = await write(sql, "buyout_partner", [p.userId, propertyId, partnerId, expected, key]);
  return { property_id: r.property_id, partner_id: r.partner_id, units: Number(r.units), price: Number(r.price), fee: Number(r.fee),
    settled: Number(r.settled), balance: Number(r.balance), replayed: r.replayed === true };
}

/** Buildings the caller has shares in, with their own part of the income, plus open invitations. */
export async function myPartnerships(sql: Sql, p: Player): Promise<Row> {
  return await asApi(sql, async (tx) => {
    const rows = await tx`
      select m.property_id::text as property_id, m.units, m.pending, m.income_per_hour, m.full_at,
             o.owner_id::text as manager_id, pl.display_name as manager_name, bz.type, bz.name as business_name, bz.level,
             b.building_id, b.chunk_i, b.chunk_j, pr.region, b.name as building_name, b.address
      from game.my_income(${p.userId}) m
      join game.ownership o on o.property_id = m.property_id
      join game.players pl on pl.user_id = o.owner_id
      join game.properties pr on pr.property_id = m.property_id
      left join game.businesses bz on bz.property_id = m.property_id
      left join map.snapshots s on s.region = pr.region and s.is_current
      left join game.property_buildings g on g.property_id = m.property_id and g.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = g.snapshot_id and b.building_id = g.building_id
      where not m.is_manager
      order by m.units desc, m.property_id`;
    const inv = await tx`
      select l.listing_id::text as listing_id, l.property_id::text as property_id, l.units, l.unit_price, l.expires_at,
             l.seller_id::text as seller_id, pl.display_name, bz.name as business_name
      from game.share_listings l join game.players pl on pl.user_id = l.seller_id
      left join game.businesses bz on bz.property_id = l.property_id
      where l.invitee_id = ${p.userId} and l.status = 'active' and l.expires_at > now()
      order by l.created_at desc`;
    return {
      partnerships: rows.map((r) => ({
        property_id: r.property_id, units: Number(r.units), income_per_hour: Number(r.income_per_hour), pending: Number(r.pending), full_at: iso(r.full_at),
        manager: { user_id: r.manager_id, name: nameOf(r.manager_id as string, (r.manager_name ?? null) as string | null) },
        business: r.type === null ? null : { type: r.type, name: r.business_name, level: Number(r.level) },
        building_id: r.building_id ?? null, region: r.region,
        chunk: r.chunk_i === null ? null : [Number(r.chunk_i), Number(r.chunk_j)],
        title: (r.business_name ?? r.building_name ?? r.address ?? "Bina") as string,
      })),
      invitations: inv.map((l) => ({
        listing_id: l.listing_id, property_id: l.property_id, units: Number(l.units), unit_price: Number(l.unit_price),
        price: Number(l.units) * Number(l.unit_price), expires_at: iso(l.expires_at),
        from: { user_id: l.seller_id, name: nameOf(l.seller_id as string, (l.display_name ?? null) as string | null) },
        title: (l.business_name ?? "Bina") as string,
      })),
    };
  });
}

/** Public share listings for Pazar's "Ortaklık" chip, 20 per page, newest first (§21.9). */
export async function shareMarket(sql: Sql, p: Player, page: number): Promise<Row> {
  return await asApi(sql, async (tx) => {
    const rows = await tx`
      select l.listing_id::text as listing_id, l.property_id::text as property_id, l.units, l.unit_price, l.created_at, l.expires_at,
             l.seller_id::text as seller_id, pl.display_name, pl.xp, o.income_per_hour,
             ((o.income_per_hour * (100 - round(game.partnership('manager_cut', 0.10) * 100)) * l.units)
               / (100 * game.partnership('units', 10)))::numeric(12, 1) as share_iph,
             bz.type, bz.name as business_name, bz.level, b.building_id, b.chunk_i, b.chunk_j, pr.region, b.name as building_name,
             m.name as mahalle
      from game.share_listings l
      join game.ownership o on o.property_id = l.property_id
      join game.players pl on pl.user_id = l.seller_id
      join game.properties pr on pr.property_id = l.property_id
      left join game.businesses bz on bz.property_id = l.property_id
      left join map.snapshots s on s.region = pr.region and s.is_current
      left join game.property_buildings g on g.property_id = l.property_id and g.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = g.snapshot_id and b.building_id = g.building_id
      left join map.mahalleler m on m.snapshot_id = b.snapshot_id and m.mahalle_key = b.mahalle_key
      where l.status = 'active' and l.invitee_id is null and l.expires_at > now()
      order by l.created_at desc, l.listing_id limit 21 offset ${page * 20}`;
    return {
      kind: "shares", page, has_more: rows.length > 20,
      listings: rows.slice(0, 20).map((r) => {
        const price = Number(r.units) * Number(r.unit_price);
        const iph = Number(r.share_iph);
        return {
          listing_id: r.listing_id, property_id: r.property_id, units: Number(r.units), unit_price: Number(r.unit_price), price,
          income_per_hour: iph, payback_days: iph > 0 ? Math.round((price / iph / 24) * 10) / 10 : null,
          created_at: iso(r.created_at), expires_at: iso(r.expires_at), is_mine: r.seller_id === p.userId,
          seller: { user_id: r.seller_id, name: nameOf(r.seller_id as string, (r.display_name ?? null) as string | null), level: levelOf(Number(r.xp)) },
          business: r.type === null ? null : { type: r.type, name: r.business_name, level: Number(r.level) },
          building_id: r.building_id ?? null, region: r.region, chunk: r.chunk_i === null ? null : [Number(r.chunk_i), Number(r.chunk_j)],
          title: (r.business_name ?? r.building_name ?? "Bina") as string, mahalle: r.mahalle ?? null,
        };
      }),
    };
  });
}
