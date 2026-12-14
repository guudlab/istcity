/**
 * Node entry for local runs: `SUPABASE_URL=https://<ref>.supabase.co [DATABASE_URL=postgres://...] node dev.ts`.
 * Adapts node:http to the web-standard handler in src/app.ts.
 */
import { createServer } from "node:http";
import { createApp } from "./src/app.ts";
import { loadConfig } from "./src/config.ts";
import { JwksKeyResolver } from "./src/auth/jwt.ts";
import { connect } from "./src/db/client.ts";

const config = loadConfig((n) => process.env[n]);
const dbUrl = process.env.DATABASE_URL;
const handle = createApp({ config, keys: new JwksKeyResolver(config.jwksUrl), db: dbUrl ? connect(dbUrl) : null });
const port = Number(process.env.PORT ?? 8787);

createServer(async (req, res) => {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(c as Buffer);
  const headers = new Headers();
  for (const [k, v] of Object.entries(req.headers)) if (typeof v === "string") headers.set(k, v);
  const body = chunks.length > 0 && req.method !== "GET" && req.method !== "HEAD" ? Buffer.concat(chunks) : undefined;
  const response = await handle(new Request(`http://localhost:${port}${req.url ?? "/"}`, { method: req.method, headers, body }));
  res.writeHead(response.status, Object.fromEntries(response.headers));
  res.end(Buffer.from(await response.arrayBuffer()));
}).listen(port, () => console.log(`iCityLive API on http://localhost:${port}/v1/health`));
