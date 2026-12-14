/** Server configuration from environment variables (architecture §14.1, §14.10). */

/** Settings the API needs; no secrets are required in Phase 3 step 3.1. */
export interface ServerConfig {
  /** Project URL, e.g. https://<ref>.supabase.co (no trailing slash). */
  supabaseUrl: string;
  /** Expected `iss` claim: `<supabaseUrl>/auth/v1`. */
  issuer: string;
  /** Expected `aud` claim for signed-in players. */
  audience: string;
  /** JWKS endpoint of Supabase Auth. */
  jwksUrl: string;
  /** Build/version string reported by /v1/health. */
  version: string;
}

/** Builds the config from an env lookup; throws when SUPABASE_URL is missing or not http(s). */
export function loadConfig(env: (name: string) => string | undefined): ServerConfig {
  const raw = env("SUPABASE_URL");
  if (raw === undefined || raw.trim() === "") throw new Error("SUPABASE_URL is not set");
  const url = new URL(raw.trim());
  if (url.protocol !== "https:" && url.protocol !== "http:") throw new Error("SUPABASE_URL must be http(s)");
  const supabaseUrl = url.origin + url.pathname.replace(/\/+$/, "");
  return {
    supabaseUrl,
    issuer: `${supabaseUrl}/auth/v1`,
    audience: env("JWT_AUDIENCE") ?? "authenticated",
    jwksUrl: `${supabaseUrl}/auth/v1/.well-known/jwks.json`,
    version: env("API_VERSION") ?? "dev",
  };
}
