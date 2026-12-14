/**
 * Ledger health check (architecture §15.4, ROADMAP 4.8): every transaction sums to zero,
 * every wallet equals its ledger postings, no owner has more properties than the limit,
 * every ownership has its purchase transaction. Read-only.
 */
import type { Sql } from "../db/client.ts";

/** Problems found; all zero means healthy. */
export interface LedgerReport {
  transactions: number; unbalanced: number; wallet_drift: number; orphan_ownership: number;
  over_limit: number; retired_owned: number; total_balance: number; system: Record<string, number>;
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
  const sys = await sql`select account, sum(amount)::bigint as s from game.ledger_postings where account like 'system:%' group by account order by account`;
  return {
    transactions: r.transactions, unbalanced: r.unbalanced, wallet_drift: r.wallet_drift, orphan_ownership: r.orphan_ownership,
    over_limit: r.over_limit, retired_owned: r.retired_owned, total_balance: Number(r.total_balance),
    system: Object.fromEntries(sys.map((s) => [s.account as string, Number(s.s)])),
  };
}

/** True when nothing is wrong (retired owned properties are a review item, not an error). */
export function healthy(r: LedgerReport): boolean {
  return r.unbalanced === 0 && r.wallet_drift === 0 && r.orphan_ownership === 0 && r.over_limit === 0;
}
