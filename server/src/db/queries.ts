/**
 * Read-only queries behind the /v1 endpoints (architecture §14.7, §15.6). Each runs as
 * `icitylive_api` through `asApi`. Only `touchPlayer` writes (its own bookkeeping row);
 * economy writes are in economy.ts.
 */
import { asApi, type Sql } from "./client.ts";

/** Listing values the API returns (game.property_curation.listing). */
export type Listing = "for_sale" | "not_for_sale" | "landmark" | "zone_closed" | "owned";

/** Current snapshot per region with its OSM timestamp. */
export async function currentSnapshots(sql: Sql): Promise<Array<{ region: string; snapshot_id: number; osm_timestamp: string }>> {
  return (await asApi(sql, (tx) => tx`select region, snapshot_id, osm_timestamp from map.snapshots where is_current order by region`))
    .map((r) => ({ region: r.region as string, snapshot_id: Number(r.snapshot_id), osm_timestamp: new Date(r.osm_timestamp as string).toISOString() }));
}

/** Records that the player was seen; creates the row on first contact. Returns created_at. */
export async function touchPlayer(sql: Sql, userId: string): Promise<string> {
  const [r] = await asApi(sql, (tx) => tx`
    insert into game.players (user_id) values (${userId})
    on conflict (user_id) do update set last_seen_at = now()
    returning created_at`);
  return new Date(r.created_at as string).toISOString();
}

/** Players seen in the last [windowS] seconds (the HUD's "çevrimiçi" count). */
export async function onlineCount(sql: Sql, windowS: number): Promise<number> {
  const [r] = await asApi(sql, (tx) => tx`
    select count(*)::int as n from game.players where last_seen_at > now() - make_interval(secs => ${windowS})`);
  return r.n as number;
}

/** Zones with their building and for-sale counts. */
export async function zones(sql: Sql): Promise<Array<{ zone_id: string; region: string; name: string; state: string; opened_at: string | null; for_sale: number; buildings: number }>> {
  return (await asApi(sql, (tx) => tx`
    select z.zone_id, z.region, z.name, z.state, z.opened_at,
           count(c.property_id) filter (where c.listing = 'for_sale')::int as for_sale,
           count(c.property_id)::int as buildings
    from game.zones z left join game.property_curation c on c.zone_id = z.zone_id
    group by z.zone_id order by z.region, z.zone_id`))
    .map((r) => ({
      zone_id: r.zone_id as string, region: r.region as string, name: r.name as string, state: r.state as string,
      opened_at: r.opened_at === null ? null : new Date(r.opened_at as string).toISOString(), for_sale: r.for_sale as number, buildings: r.buildings as number,
    }));
}

/** One chunk's building → property overlay, with the version parts of its ETag. */
export interface ChunkOverlay {
  snapshot_id: number; run_id: number | null;
  /** Changes whenever a property in the chunk changes owner (part of the ETag). */
  owners_version: string;
  items: Array<{ building_id: string; property_id: string; listing: Listing | null; mine?: boolean }>;
}

/**
 * Overlay for chunk (i, j) of `region`'s current snapshot, or null when the region has none.
 * Owned properties show `listing: "owned"` and `mine` (Phase 4, §15.6).
 */
export async function chunkOverlay(sql: Sql, region: string, i: number, j: number, userId: string | null = null): Promise<ChunkOverlay | null> {
  return await asApi(sql, async (tx) => {
    const s = await tx`
      select s.snapshot_id, (select max(run_id) from game.curation_runs r where r.snapshot_id = s.snapshot_id) as run_id
      from map.snapshots s where s.region = ${region} and s.is_current`;
    if (s.length === 0) return null;
    const sid = Number(s[0].snapshot_id);
    const items = await tx`
      select b.building_id, pb.property_id::text as property_id, c.listing, o.owner_id::text as owner_id,
             extract(epoch from o.acquired_at) as acquired
      from map.buildings b
      join game.property_buildings pb on pb.snapshot_id = b.snapshot_id and pb.building_id = b.building_id
      left join game.property_curation c on c.property_id = pb.property_id
      left join game.ownership o on o.property_id = pb.property_id
      where b.snapshot_id = ${sid} and b.chunk_i = ${i} and b.chunk_j = ${j}
      order by b.building_id`;
    let owned = 0, latest = 0;
    const out = items.map((r) => {
      if (r.owner_id === null) return { building_id: r.building_id as string, property_id: r.property_id as string, listing: (r.listing ?? null) as Listing | null };
      owned++;
      latest = Math.max(latest, Math.round(Number(r.acquired) * 1000));
      return { building_id: r.building_id as string, property_id: r.property_id as string, listing: "owned" as Listing, mine: r.owner_id === userId };
    });
    return {
      snapshot_id: sid, run_id: s[0].run_id === null ? null : Number(s[0].run_id),
      owners_version: `${owned}.${latest.toString(36)}`, items: out,
    };
  });
}

/**
 * PropertyInfo. Phase 4: `price` and `income_per_hour` when for sale (else null),
 * `owner` = `{is_me}` when owned (no names until Phase 6), listing `owned` then.
 */
export interface PropertyInfo {
  property_id: string; building_id: string; region: string;
  zone: { id: string; name: string; state: string } | null;
  mahalle: { key: string; name: string } | null;
  listing: Listing | null; owner: { is_me: boolean } | null; price: number | null; income_per_hour: number | null;
  facts: { category: string; use: string; area_m2: number; frontage_m: number | null; landmark_dist_m: number | null; height_m: number; name: string | null; address: string | null };
}

/** A live property in its region's current snapshot, or null. */
export async function property(sql: Sql, propertyId: string, userId: string | null = null): Promise<PropertyInfo | null> {
  const rows = await asApi(sql, (tx) => tx`
    select p.property_id::text as property_id, p.region, b.building_id, b.category, b.use, b.area_m2, b.frontage_m, b.landmark_dist_m,
           b.height_m, b.name, b.address, b.mahalle_key, m.name as mahalle_name,
           c.listing, z.zone_id, z.name as zone_name, z.state as zone_state,
           o.owner_id::text as owner_id, o.income_per_hour as owned_iph, pp.price, pp.income_per_hour
    from game.properties p
    join map.snapshots s on s.region = p.region and s.is_current
    join game.property_buildings pb on pb.property_id = p.property_id and pb.snapshot_id = s.snapshot_id
    join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
    left join map.mahalleler m on m.snapshot_id = b.snapshot_id and m.mahalle_key = b.mahalle_key
    left join game.property_curation c on c.property_id = p.property_id
    left join game.zones z on z.zone_id = c.zone_id
    left join game.ownership o on o.property_id = p.property_id
    left join game.property_prices pp on pp.property_id = p.property_id and pp.run_id = c.run_id
    where p.property_id = ${propertyId} and p.retired_snapshot is null`);
  if (rows.length === 0) return null;
  const r = rows[0];
  const num = (v: unknown) => (v === null ? null : Number(v));
  return {
    property_id: r.property_id as string, building_id: r.building_id as string, region: r.region as string,
    zone: r.zone_id === null ? null : { id: r.zone_id as string, name: r.zone_name as string, state: r.zone_state as string },
    mahalle: r.mahalle_key === null ? null : { key: r.mahalle_key as string, name: (r.mahalle_name ?? r.mahalle_key) as string },
    ...(r.owner_id !== null
      ? { listing: "owned" as Listing, owner: { is_me: r.owner_id === userId }, price: null, income_per_hour: Number(r.owned_iph) }
      : {
        listing: (r.listing ?? null) as Listing | null, owner: null,
        price: r.listing === "for_sale" && r.zone_state === "open" ? num(r.price) : null,
        income_per_hour: r.listing === "for_sale" && r.zone_state === "open" ? num(r.income_per_hour) : null,
      }),
    facts: {
      category: r.category as string, use: r.use as string, area_m2: Number(r.area_m2), frontage_m: num(r.frontage_m),
      landmark_dist_m: num(r.landmark_dist_m), height_m: Number(r.height_m), name: (r.name ?? null) as string | null, address: (r.address ?? null) as string | null,
    },
  };
}
