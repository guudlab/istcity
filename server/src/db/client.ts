/**
 * Database access (architecture §14.1, §14.3). One `postgres` pool per process;
 * every API request runs in a transaction as the least-privilege role
 * `icitylive_api` (read-only on map/game, plus its own row in game.players).
 */
import postgres from "postgres";

/** The `postgres` client type. */
export type Sql = postgres.Sql;
/** A transaction-scoped client. */
export type Tx = postgres.TransactionSql;

/**
 * Opens a pool. `prepare: false` because Supabase's transaction pooler
 * (the URL Edge Functions get) does not support prepared statements.
 */
export function connect(url: string, opts: { max?: number } = {}): Sql {
  return postgres(url, { prepare: false, max: opts.max ?? 3, idle_timeout: 20, connect_timeout: 10, onnotice: () => {}, ssl: sslFor(url) });
}

/**
 * TLS mode for a connection URL: an explicit `sslmode` wins; Supabase hosts
 * always get TLS; anything else (local or CI PostGIS) connects without it.
 */
export function sslFor(url: string): "require" | false | undefined {
  const u = new URL(url);
  if (u.searchParams.has("sslmode")) return undefined;
  return /\.supabase\.(co|com)$/.test(u.hostname) ? "require" : false;
}

/** Runs `fn` in a transaction as `icitylive_api`; commits on success. */
export async function asApi<T>(sql: Sql, fn: (tx: Tx) => Promise<T>): Promise<T> {
  return (await sql.begin(async (tx) => {
    await tx`set local role icitylive_api`;
    return fn(tx);
  })) as T;
}
