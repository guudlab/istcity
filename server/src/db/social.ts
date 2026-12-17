/**
 * Social calls behind the Phase 6 endpoints (architecture §18.9). Reads run as `icitylive_api`;
 * every write goes through a security-definer function of migration `phase6_social`. Names and
 * chat text are cleaned here (blocked words come from the business catalog's list).
 */
import { brandIn } from "../economy/brands.ts";
import { asApi, type Sql } from "./client.ts";
import { HttpError } from "../http/responses.ts";
import { cleanChat, cleanDisplayName, guestName, levelOf, priceBounds, validateSocial, xpForLevel, type SocialConfig } from "../economy/social.ts";
import { ensurePlayer, unwrap } from "./economy.ts";
import type { Player } from "../app.ts";

const iso = (v: unknown): string | null => (v === null || v === undefined ? null : new Date(v as string).toISOString());

/** Social numbers and the blocked-word list of the newest economy version. */
async function config(sql: Sql): Promise<{ social: SocialConfig; blocked: string[] }> {
  const [c] = await asApi(sql, (tx) => tx`select config from game.economy_versions order by economy_version desc limit 1`);
  if (c === undefined) throw new HttpError("economy_unavailable", "economy not configured");
  const cfg = c.config as Record<string, unknown>;
  const social = validateSocial(cfg.social ?? DEFAULT_SOCIAL);
  const blocked = ((cfg.businesses as { name?: { blocked_words?: string[] } } | undefined)?.name?.blocked_words) ?? [];
  return { social, blocked };
}

/** Same numbers as economy/config.json `social`, used before economy v3 is imported (the SQL has the same defaults). */
export const DEFAULT_SOCIAL: SocialConfig = {
  trade_fee: 0.05, min_offer: 0.5, max_offer: 10, offer_hours: 48, max_open_offers: 5, like_tip_pct: 0.01,
  tips_per_owner_day: 20, name_cooldown_days: 7, chat_gap_s: 3, chat_per_10min: 20, chat_keep: 200, reports_to_hide: 3,
  chat_channels: ["genel", "sultanahmet"],
};

/** ensurePlayer plus the linked flag from the verified token (§18.1). */
export async function ensureSocialPlayer(sql: Sql, p: Player): Promise<void> {
  await ensurePlayer(sql, p.userId);
  await asApi(sql, (tx) => tx`update game.players set linked = ${!p.isAnonymous} where user_id = ${p.userId} and linked is distinct from ${!p.isAnonymous}`);
}

/** Public label of a player: the display name or "Misafir 1234". */
export function nameOf(userId: string, displayName: string | null): string {
  return displayName ?? guestName(userId);
}

export interface Profile {
  user_id: string; display_name: string | null; name: string; xp: number; level: number; level_xp: number; next_level_xp: number;
  linked: boolean; worth: number; buildings: number; rank: number | null; name_changed_at: string | null;
}

/** The caller's own profile (§18.1–18.2). */
export async function profile(sql: Sql, p: Player): Promise<Profile> {
  await ensureSocialPlayer(sql, p);
  const [r] = await asApi(sql, (tx) => tx`
    select n.user_id::text as user_id, n.display_name, n.xp, n.level, n.worth, n.buildings, pl.linked, pl.name_changed_at,
           (select count(*) + 1 from game.net_worth x where x.worth > n.worth)::int as rank
    from game.net_worth n join game.players pl using (user_id) where n.user_id = ${p.userId}`);
  const xp = Number(r.xp);
  const level = levelOf(xp);
  return {
    user_id: p.userId, display_name: r.display_name ?? null, name: nameOf(p.userId, r.display_name ?? null), xp, level,
    level_xp: xpForLevel(level), next_level_xp: xpForLevel(level + 1), linked: r.linked === true, worth: Number(r.worth),
    buildings: Number(r.buildings), rank: Number(r.rank), name_changed_at: iso(r.name_changed_at),
  };
}

/** Sets the display name (game.set_profile). */
export async function setProfile(sql: Sql, p: Player, raw: unknown): Promise<Profile> {
  await ensureSocialPlayer(sql, p);
  const { blocked } = await config(sql);
  const name = cleanDisplayName(String(raw ?? ""), blocked);
  if (name === null) throw new HttpError("bad_name", "name must be 3-20 letters, digits, spaces, _ or ., and polite");
  if (brandIn(name) !== null) throw new HttpError("brand_name", "real brand names cannot be used (§22.2)");
  unwrap(await asApi(sql, async (tx) => (await tx`select game.set_profile(${p.userId}, ${name}) as r`)[0].r as Record<string, unknown>));
  return await profile(sql, p);
}

/** Another player's public card. */
export async function publicPlayer(sql: Sql, userId: string): Promise<{ user_id: string; name: string; level: number; buildings: number; worth: number }> {
  const rows = await asApi(sql, (tx) => tx`select display_name, xp, worth, buildings from game.net_worth where user_id = ${userId}`);
  if (rows.length === 0) throw new HttpError("not_found", "no such player");
  const r = rows[0];
  return { user_id: userId, name: nameOf(userId, r.display_name ?? null), level: levelOf(Number(r.xp)), buildings: Number(r.buildings), worth: Number(r.worth) };
}

/** What anyone may see about an owned building (§18.3): owner, business, likes, listing, offer bounds. */
export async function publicProperty(sql: Sql, p: Player, propertyId: string): Promise<Record<string, unknown>> {
  const { social } = await config(sql);
  const rows = await asApi(sql, (tx) => tx`
    select o.owner_id::text as owner_id, o.price_paid, o.income_per_hour, pl.display_name, pl.xp,
           b.type, b.name as business_name, b.level,
           (select count(*) from game.likes l where l.property_id = o.property_id)::int as likes,
           exists (select 1 from game.likes l where l.property_id = o.property_id and l.user_id = ${p.userId}
                     and l.day = (now() at time zone 'Europe/Istanbul')::date) as liked_today,
           (select jsonb_build_object('listing_id', li.listing_id, 'price', li.price) from game.listings li
             where li.property_id = o.property_id and li.status = 'active') as listing,
           (select jsonb_build_object('offer_id', f.offer_id, 'amount', f.amount, 'expires_at', f.expires_at) from game.offers f
             where f.property_id = o.property_id and f.buyer_id = ${p.userId} and f.status = 'open' and f.expires_at > now()) as my_offer
    from game.ownership o
    join game.players pl on pl.user_id = o.owner_id
    left join game.businesses b on b.property_id = o.property_id
    where o.property_id = ${propertyId}`);
  if (rows.length === 0) throw new HttpError("not_found", "not owned by anyone");
  const r = rows[0];
  return {
    property_id: propertyId,
    owner: { user_id: r.owner_id, name: nameOf(r.owner_id, r.display_name ?? null), level: levelOf(Number(r.xp)), is_me: r.owner_id === p.userId },
    business: r.type === null ? null : { type: r.type, name: r.business_name, level: Number(r.level) },
    income_per_hour: Number(r.income_per_hour), likes: Number(r.likes), liked_today: r.liked_today === true,
    listing: r.listing === null ? null : { listing_id: r.listing.listing_id, price: Number(r.listing.price) },
    my_offer: r.my_offer === null ? null : { offer_id: r.my_offer.offer_id, amount: Number(r.my_offer.amount), expires_at: iso(r.my_offer.expires_at) },
    offer_bounds: priceBounds(social, Number(r.price_paid)),
  };
}

/** One like (game.like_property). */
export async function like(sql: Sql, p: Player, propertyId: string): Promise<{ likes: number; tip: number; replayed: boolean }> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.like_property(${p.userId}, ${propertyId}) as r`)[0].r as Record<string, unknown>));
  return { likes: Number(r.likes), tip: Number(r.tip), replayed: r.replayed === true };
}

/** Makes an offer with escrow (game.make_offer). */
export async function makeOffer(sql: Sql, p: Player, propertyId: string, amount: number, key: string): Promise<Record<string, unknown>> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.make_offer(${p.userId}, ${propertyId}, ${amount}, ${key}) as r`)[0].r as Record<string, unknown>));
  return { offer_id: r.offer_id, property_id: r.property_id, amount: Number(r.amount), expires_at: iso(r.expires_at), balance: Number(r.balance), replayed: r.replayed === true };
}

/** Accept (seller, with key), reject (seller) or withdraw (buyer). */
export async function offerAction(sql: Sql, p: Player, offerId: string, action: string, key: string | null): Promise<Record<string, unknown>> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await asApi(sql, async (tx) => action === "accept"
    ? (await tx`select game.accept_offer(${p.userId}, ${offerId}, ${key}) as r`)[0].r as Record<string, unknown>
    : (await tx`select game.close_offer_by(${p.userId}, ${offerId}, ${action}) as r`)[0].r as Record<string, unknown>));
  return { ...r, ok: undefined, balance: Number(r.balance) };
}

/** The caller's offers, incoming and outgoing; expired ones are refunded first. */
export async function myOffers(sql: Sql, p: Player): Promise<{ incoming: unknown[]; outgoing: unknown[] }> {
  await ensureSocialPlayer(sql, p);
  return await asApi(sql, async (tx) => {
    await tx`select game.expire_offers(${p.userId}, null)`;
    const rows = await tx`
      select f.offer_id::text as offer_id, f.property_id::text as property_id, f.amount, f.status, f.created_at, f.expires_at,
             f.buyer_id::text as buyer_id, f.seller_id::text as seller_id, pb.display_name as buyer_name, ps.display_name as seller_name,
             bz.name as business_name, b.name as building_name, b.address, b.building_id, b.chunk_i, b.chunk_j, pr.region
      from game.offers f
      join game.players pb on pb.user_id = f.buyer_id
      join game.players ps on ps.user_id = f.seller_id
      join game.properties pr on pr.property_id = f.property_id
      left join game.businesses bz on bz.property_id = f.property_id
      left join map.snapshots s on s.region = pr.region and s.is_current
      left join game.property_buildings g on g.property_id = f.property_id and g.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = g.snapshot_id and b.building_id = g.building_id
      where (f.buyer_id = ${p.userId} or f.seller_id = ${p.userId})
        and (f.status = 'open' or f.closed_at > now() - interval '7 days')
      order by f.created_at desc limit 100`;
    const out = (r: Record<string, unknown>) => ({
      offer_id: r.offer_id, property_id: r.property_id, amount: Number(r.amount), status: r.status,
      created_at: iso(r.created_at), expires_at: iso(r.expires_at),
      buyer: { user_id: r.buyer_id, name: nameOf(r.buyer_id as string, (r.buyer_name ?? null) as string | null) },
      seller: { user_id: r.seller_id, name: nameOf(r.seller_id as string, (r.seller_name ?? null) as string | null) },
      title: (r.business_name ?? r.building_name ?? r.address ?? "Bina") as string,
      building_id: r.building_id ?? null, region: r.region, chunk: r.chunk_i === null || r.chunk_i === undefined ? null : [Number(r.chunk_i), Number(r.chunk_j)],
    });
    return {
      incoming: rows.filter((r) => r.seller_id === p.userId).map(out),
      outgoing: rows.filter((r) => r.buyer_id === p.userId).map(out),
    };
  });
}

/** Lists (price) or unlists (null) an owned building (game.set_listing). */
export async function setListing(sql: Sql, p: Player, propertyId: string, price: number | null): Promise<Record<string, unknown>> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.set_listing(${p.userId}, ${propertyId}, ${price}::bigint) as r`)[0].r as Record<string, unknown>));
  return { listing: r.listing ?? null };
}

export type MarketSort = "new" | "price" | "income";

/** Player listings, 20 per page, plus the newest game buildings still for sale ("Şehirden"). */
export async function market(sql: Sql, p: Player, sort: MarketSort, page: number): Promise<Record<string, unknown>> {
  const order = sort === "price" ? "l.price asc" : sort === "income" ? "o.income_per_hour desc" : "l.created_at desc";
  return await asApi(sql, async (tx) => {
    const rows = await tx.unsafe(`
      select l.listing_id::text as listing_id, l.property_id::text as property_id, l.price, l.created_at, o.income_per_hour,
             l.seller_id::text as seller_id, pl.display_name, pl.xp, bz.type, bz.name as business_name, bz.level,
             b.name as building_name, b.address, b.category, b.area_m2, b.building_id, b.chunk_i, b.chunk_j, pr.region,
             m.name as mahalle
      from game.listings l
      join game.ownership o on o.property_id = l.property_id
      join game.players pl on pl.user_id = l.seller_id
      join game.properties pr on pr.property_id = l.property_id
      left join game.businesses bz on bz.property_id = l.property_id
      left join map.snapshots s on s.region = pr.region and s.is_current
      left join game.property_buildings g on g.property_id = l.property_id and g.snapshot_id = s.snapshot_id
      left join map.buildings b on b.snapshot_id = g.snapshot_id and b.building_id = g.building_id
      left join map.mahalleler m on m.snapshot_id = b.snapshot_id and m.mahalle_key = b.mahalle_key
      where l.status = 'active'
      order by ${order}, l.listing_id limit 21 offset $1`, [page * 20]);
    const city = await tx`
      select p.property_id::text as property_id, pp.price, pp.income_per_hour, b.name as building_name, b.address, b.category,
             b.area_m2, b.building_id, b.chunk_i, b.chunk_j, p.region, m.name as mahalle
      from game.property_curation c
      join game.zones z on z.zone_id = c.zone_id and z.state = 'open'
      join game.properties p on p.property_id = c.property_id and p.retired_snapshot is null
      join game.property_prices pp on pp.property_id = c.property_id and pp.run_id = c.run_id
      join map.snapshots s on s.region = p.region and s.is_current
      join game.property_buildings g on g.property_id = p.property_id and g.snapshot_id = s.snapshot_id
      join map.buildings b on b.snapshot_id = g.snapshot_id and b.building_id = g.building_id
      left join map.mahalleler m on m.snapshot_id = b.snapshot_id and m.mahalle_key = b.mahalle_key
      where c.listing = 'for_sale' and not exists (select 1 from game.ownership o where o.property_id = c.property_id)
      order by pp.income_per_hour::numeric / pp.price desc, p.property_id limit 10`;
    const place = (r: Record<string, unknown>) => ({
      building_id: r.building_id ?? null, region: r.region, chunk: r.chunk_i === null || r.chunk_i === undefined ? null : [Number(r.chunk_i), Number(r.chunk_j)],
      title: (r.business_name ?? r.building_name ?? r.address ?? "Bina") as string, mahalle: r.mahalle ?? null,
      category: r.category ?? null, area_m2: r.area_m2 === null || r.area_m2 === undefined ? null : Number(r.area_m2),
    });
    return {
      sort, page, has_more: rows.length > 20,
      listings: rows.slice(0, 20).map((r) => ({
        listing_id: r.listing_id, property_id: r.property_id, price: Number(r.price), income_per_hour: Number(r.income_per_hour),
        created_at: iso(r.created_at), is_mine: r.seller_id === p.userId,
        seller: { user_id: r.seller_id, name: nameOf(r.seller_id, r.display_name ?? null), level: levelOf(Number(r.xp)) },
        business: r.type === null ? null : { type: r.type, name: r.business_name, level: Number(r.level) },
        ...place(r),
      })),
      city: city.map((r) => ({ property_id: r.property_id, price: Number(r.price), income_per_hour: Number(r.income_per_hour), ...place(r) })),
    };
  });
}

/** Buys a player listing (game.buy_listing). */
export async function buyListing(sql: Sql, p: Player, listingId: string, expected: number, key: string): Promise<Record<string, unknown>> {
  await ensureSocialPlayer(sql, p);
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.buy_listing(${p.userId}, ${listingId}, ${expected}, ${key}) as r`)[0].r as Record<string, unknown>));
  return { listing_id: r.listing_id, property_id: r.property_id, price: Number(r.price), balance: Number(r.balance), replayed: r.replayed === true };
}

/** Channel check against the config list. */
export async function checkChannel(sql: Sql, channel: string): Promise<void> {
  const { social } = await config(sql);
  if (!social.chat_channels.includes(channel)) throw new HttpError("not_found", "no such channel");
}

/** Messages after `after` (newest 50 when 0), hidden ones left out. */
export async function chat(sql: Sql, p: Player, channel: string, after: number): Promise<Record<string, unknown>> {
  await checkChannel(sql, channel);
  const rows = await asApi(sql, (tx) => tx`
    select * from (
      select c.id, c.body, c.created_at, c.user_id::text as user_id, pl.display_name, pl.xp
      from game.chat_messages c join game.players pl using (user_id)
      where c.channel = ${channel} and not c.hidden and c.id > ${after}
      order by c.id desc limit 50) x order by id`);
  return {
    channel,
    messages: rows.map((r) => ({
      id: Number(r.id), body: r.body, created_at: iso(r.created_at), is_me: r.user_id === p.userId,
      user: { user_id: r.user_id, name: nameOf(r.user_id, r.display_name ?? null), level: levelOf(Number(r.xp)) },
    })),
  };
}

/** Posts a message (game.post_chat) after cleaning it. */
export async function postChat(sql: Sql, p: Player, channel: string, raw: unknown): Promise<{ id: number }> {
  await ensureSocialPlayer(sql, p);
  await checkChannel(sql, channel);
  const { blocked } = await config(sql);
  const body = cleanChat(String(raw ?? ""), blocked);
  if (body === null) throw new HttpError("bad_request", "message must be 1-200 characters");
  const r = unwrap(await asApi(sql, async (tx) => (await tx`select game.post_chat(${p.userId}, ${channel}, ${body}) as r`)[0].r as Record<string, unknown>));
  return { id: Number(r.id) };
}

/** Stores a report (game.report). */
export async function report(sql: Sql, p: Player, kind: string, target: string, reason: string): Promise<void> {
  await ensureSocialPlayer(sql, p);
  unwrap(await asApi(sql, async (tx) => (await tx`select game.report(${p.userId}, ${kind}, ${target}, ${reason}) as r`)[0].r as Record<string, unknown>));
}

let boardCache: { at: number; kind: string; rows: Array<Record<string, unknown>> } | null = null;

/** Top 50 by net worth or XP (cached 60 s) and the caller's own rank (§18.7). */
export async function leaderboard(sql: Sql, p: Player, kind: "worth" | "level", nowMs = Date.now()): Promise<Record<string, unknown>> {
  if (boardCache === null || boardCache.kind !== kind || nowMs - boardCache.at > 60_000) {
    const order = kind === "level" ? "xp desc, worth desc" : "worth desc, xp desc";
    const rows = await asApi(sql, (tx) => tx.unsafe(`
      select user_id::text as user_id, display_name, xp, worth, buildings from game.net_worth
      where buildings > 0 or display_name is not null
      order by ${order}, user_id limit 50`));
    boardCache = {
      at: nowMs, kind,
      rows: rows.map((r, i) => ({ rank: i + 1, user_id: r.user_id, name: nameOf(r.user_id, r.display_name ?? null), level: levelOf(Number(r.xp)), xp: Number(r.xp), worth: Number(r.worth), buildings: Number(r.buildings) })),
    };
  }
  const [me] = await asApi(sql, (tx) => kind === "level"
    ? tx`select (select count(*) + 1 from game.net_worth x where x.xp > n.xp)::int as rank, n.xp, n.worth from game.net_worth n where n.user_id = ${p.userId}`
    : tx`select (select count(*) + 1 from game.net_worth x where x.worth > n.worth)::int as rank, n.xp, n.worth from game.net_worth n where n.user_id = ${p.userId}`);
  return {
    kind, top: boardCache.rows.map((r) => ({ ...r, is_me: r.user_id === p.userId })),
    me: me === undefined ? null : { rank: Number(me.rank), xp: Number(me.xp), level: levelOf(Number(me.xp)), worth: Number(me.worth) },
  };
}
