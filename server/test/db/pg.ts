/**
 * Integration-test database helper. Needs TEST_DATABASE_URL pointing at a
 * PostGIS server where the user may create databases (CI: postgis/postgis
 * service container). Each call makes a fresh database, applies the Supabase
 * base fixture and every migration in order, and returns a client.
 */
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import postgres from "postgres";
import { connect, type Sql } from "../../src/db/client.ts";

const here = import.meta.dirname;
const MIGRATIONS = join(here, "..", "..", "supabase", "migrations");

/** Admin URL from the environment, or null when integration tests cannot run. */
export function testDatabaseUrl(): string | null {
  const u = process.env.TEST_DATABASE_URL;
  return u === undefined || u === "" ? null : u;
}

/** True in CI, where a missing database must fail instead of skipping. */
export const REQUIRE_DB = process.env.CI === "true";

/** Migration files in apply order. */
export function migrationFiles(): string[] {
  return readdirSync(MIGRATIONS).filter((f) => f.endsWith(".sql")).sort();
}

/** Creates a fresh database with all migrations applied. */
export async function freshDatabase(label: string): Promise<{ sql: Sql; url: string; drop: () => Promise<void> }> {
  const admin = testDatabaseUrl();
  if (admin === null) throw new Error("TEST_DATABASE_URL is not set");
  const name = `t_${label}_${process.pid}_${Date.now() % 1e8}`.toLowerCase().replace(/[^a-z0-9_]/g, "_");
  const root = postgres(admin, { max: 1, onnotice: () => {} });
  await root.unsafe(`create database ${name}`);
  const url = new URL(admin);
  url.pathname = `/${name}`;
  const sql = connect(url.toString(), { max: 4 });
  await sql.unsafe(readFileSync(join(here, "supabase_base.sql"), "utf8"));
  for (const f of migrationFiles()) await sql.unsafe(readFileSync(join(MIGRATIONS, f), "utf8"));
  return {
    sql,
    url: url.toString(),
    drop: async () => {
      await sql.end();
      await root.unsafe(`drop database if exists ${name} with (force)`);
      await root.end();
    },
  };
}
