/**
 * Ledger health check (architecture §15.4, ROADMAP 4.8): every transaction sums to zero,
 * every wallet equals its ledger postings, no owner has more properties than the limit,
 * every ownership has its purchase transaction. Read-only.
 * Phase 5 (§17, ROADMAP 5.9): stored income and cap equal the catalog formula for every
 * ownership (rate_drift), every business belongs to its building's owner (business_owner),
 * no player has more paid events on one Istanbul day than the daily limit (event_over_limit),
 * and every paid event has its ledger transaction (event_unbooked). Phase 6 (§18): money in
 * escrow equals the open offers (escrow_drift).
 */
import type { Sql } from "../db/client.ts";

/** Problems found; all zero means healthy. */
export interface LedgerReport {
  transactions: number; unbalanced: number; wallet_drift: number; orphan_ownership: number;
  over_limit: number; retired_owned: number;
  rate_drift: number; business_owner: number; event_over_limit: number; event_unbooked: number; escrow_drift: number; cap_table: number; total_balance: number; system: Record<string, number>;
}

/** Runs the checks as the connecting role. */
export async function ledgerCheck(sql: Sql, maxProperties: number): Promise<LedgerReport> {
  const [r] = await sql`
    select
      (select count(*) from game.ledger_tx)::int as transactions,
      (select count(*) from (select tx_id from game.ledger_postings group by tx_id having sum(amount) <> 0) x)::int as unbalanced,
      (select count(*) from game.wallets w
         left join (select substr(account, 8)::uuid as user_id, sum(amount) as s from game.ledger_postings where account like 'player:%' group by 1) l using (user_id)
        where w.balance <> coalesce(l.s, 0))::int as wallet_drift,
      (select count(*) from game.ownership o left join game.ledger_tx t on t.tx_id = o.purchase_tx where t.tx_id is null)::int as orphan_ownership,
      (select count(*) from (select owner_id from game.ownership group by owner_id having count(*) > ${maxProperties}) x)::int as over_limit,
      (select count(*) from game.ownership o join game.properties p using (property_id) where p.retired_snapshot is not null)::int as retired_owned,
      (select coalesce(sum(balance), 0) from game.wallets)::bigint as total_balance`;
  // Same expression as game.recompute_income (economy v2+); skipped before businesses exist.
  const [b] = await sql`
    with cat as (select game.business_catalog() as c),
    expected as (
      select o.property_id, o.income_per_hour, o.cap_hours,
        case when t.t is null then o.base_income_per_hour
             else greatest(1, game.div_round(o.base_income_per_hour::numeric * game.h100(t.t -> 'income_factor')
               * game.h100((select c from cat) -> 'levels' -> 'income_mult' -> (least(greatest(bz.level, 1), ((select c from cat) #>> '{levels,max}')::int) - 1))
               * (100 + game.upgrade_sum((select c from cat), o.property_id, bz.type, 'income_pct')), 1000000)) end as want_iph,
        case when t.t is null then ((select c from cat) ->> 'base_cap_hours')::int
             else ((select c from cat) ->> 'base_cap_hours')::int
               + (least(greatest(bz.level, 1), ((select c from cat) #>> '{levels,max}')::int) - 1) * ((select c from cat) #>> '{levels,cap_hours_per_level}')::int
               + game.upgrade_sum((select c from cat), o.property_id, bz.type, 'cap_hours')::int end as want_cap
      from game.ownership o
      left join game.businesses bz using (property_id)
      left join lateral (select game.business_type((select c from cat), bz.type) as t) t on true
      where (select c from cat) is not null)
    select
      (select count(*) from expected where income_per_hour <> want_iph or cap_hours <> want_cap)::int as rate_drift,
      (select count(*) from game.businesses bz join game.ownership o using (property_id) where bz.owner_id <> o.owner_id)::int as business_owner,
      (select count(*) from (select e.owner_id, date_trunc('day', e.completed_at at time zone 'Europe/Istanbul') as d
         from game.business_events e where e.status = 'done' group by 1, 2
         having count(*) > coalesce(((select c from cat) #>> '{events,daily_limit}')::int, 8)) x)::int as event_over_limit,
      (select count(*) from game.business_events e left join game.ledger_tx t on t.tx_id = e.tx_id
         where e.status = 'done' and t.tx_id is null)::int as event_unbooked,
      (select abs(coalesce((select sum(amount) from game.ledger_postings where account like 'escrow:%'), 0)
         - coalesce((select sum(amount) from game.offers where status = 'open'), 0)))::bigint as escrow_drift`;
  // Partnerships (§21.6): buildings whose cap table is out of bounds, or whose manager is also a partner.
  const [c] = await sql`
    select count(*)::int as n from (
      select s.property_id from game.shares s join game.ownership o using (property_id)
       group by s.property_id, o.owner_id
      having sum(s.units) > coalesce((select (config #>> '{partnership,max_sold_units}')::int from game.economy_versions order by economy_version desc limit 1), 5)
          or count(*) > coalesce((select (config #>> '{partnership,max_partners}')::int from game.economy_versions order by economy_version desc limit 1), 4)
          or bool_or(s.user_id = o.owner_id)) x`;
  const sys = await sql`select account, sum(amount)::bigint as s from game.ledger_postings where account like 'system:%' group by account order by account`;
  return {
    transactions: r.transactions, unbalanced: r.unbalanced, wallet_drift: r.wallet_drift, orphan_ownership: r.orphan_ownership,
    over_limit: r.over_limit, retired_owned: r.retired_owned,
    rate_drift: b.rate_drift, business_owner: b.business_owner, event_over_limit: b.event_over_limit, event_unbooked: b.event_unbooked, escrow_drift: Number(b.escrow_drift), cap_table: Number(c.n), total_balance: Number(r.total_balance),
    system: Object.fromEntries(sys.map((s) => [s.account as string, Number(s.s)])),
  };
}

/** True when nothing is wrong (retired owned properties are a review item, not an error). */
export function healthy(r: LedgerReport): boolean {
  return r.unbalanced === 0 && r.wallet_drift === 0 && r.orphan_ownership === 0 && r.over_limit === 0
    && (r.rate_drift ?? 0) === 0 && (r.business_owner ?? 0) === 0 && (r.event_over_limit ?? 0) === 0 && (r.event_unbooked ?? 0) === 0 && (r.escrow_drift ?? 0) === 0 && (r.cap_table ?? 0) === 0;
}
