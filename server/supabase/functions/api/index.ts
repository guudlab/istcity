/**
 * Supabase Edge Function entry (Deno). Deployed as `api`; the gateway JWT
 * check is off (config.toml) because /v1/health is public and the app verifies
 * player tokens itself (architecture §14.7).
 */
import { createApp } from "../../../src/app.ts";
import { loadConfig } from "../../../src/config.ts";
import { JwksKeyResolver } from "../../../src/auth/jwt.ts";
import { connect } from "../../../src/db/client.ts";

const config = loadConfig((n) => Deno.env.get(n));
// SUPABASE_DB_URL is provided to every Edge Function by the platform.
const dbUrl = Deno.env.get("SUPABASE_DB_URL");
const handle = createApp({ config, keys: new JwksKeyResolver(config.jwksUrl), db: dbUrl ? connect(dbUrl, { max: 1 }) : null });

Deno.serve(handle);
