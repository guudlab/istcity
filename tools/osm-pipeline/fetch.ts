/**
 * Downloads a raw OSM snapshot for a region from the Overpass API and stores it
 * gzipped in raw/<region>.osm.json.gz so builds are reproducible offline.
 *
 * Usage: node fetch.ts --region historical_peninsula_poc [--endpoint URL]
 */
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { overpassQuery, type RegionConfig } from "./src/pipeline.ts";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const arg = (name: string, def?: string) => { const i = args.indexOf(`--${name}`); return i >= 0 ? args[i + 1] : def; };
const region = arg("region");
if (!region) { console.error("usage: node fetch.ts --region <id> [--endpoint URL]"); process.exit(2); }

const cfg = JSON.parse(readFileSync(join(here, "regions", `${region}.json`), "utf8")) as RegionConfig;
const endpoints = arg("endpoint") ? [arg("endpoint")!] : [
  "https://overpass-api.de/api/interpreter",
  "https://overpass.kumi.systems/api/interpreter",
  "https://overpass.private.coffee/api/interpreter",
];
const query = overpassQuery(cfg);
/** Overpass servers are often busy for a minute (HTTP 502/504, or an XML error page):
 *  try every endpoint, then wait and go round again. */
const ROUNDS = 3;
const WAIT_S = [0, 45, 120];

let body: string | null = null;
for (let round = 0; round < ROUNDS && !body; round++) {
  if (WAIT_S[round] > 0) {
    console.log(`all endpoints busy; waiting ${WAIT_S[round]} s (round ${round + 1} of ${ROUNDS})`);
    await new Promise((r) => setTimeout(r, WAIT_S[round] * 1000));
  }
  for (const url of endpoints) {
    try {
      console.log(`POST ${url}`);
      const res = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "icitylive-osm-pipeline/0.1" },
        body: new URLSearchParams({ data: query }),
      });
      const text = await res.text();
      if (!res.ok) { console.error(`  HTTP ${res.status}: ${text.slice(0, 200).replace(/\s+/g, " ")}`); continue; }
      try { JSON.parse(text); } catch {
        // Overpass reports overload and timeouts as an XML/HTML page with HTTP 200.
        console.error(`  not JSON: ${text.slice(0, 300).replace(/\s+/g, " ")}`);
        continue;
      }
      body = text;
      break;
    } catch (e) { console.error(`  failed: ${(e as Error).message}`); }
  }
}
if (!body) { console.error("All Overpass endpoints failed."); process.exit(1); }

const out = join(here, "raw", `${region}.osm.json.gz`);
mkdirSync(dirname(out), { recursive: true });
// Re-serialise with stable formatting, then gzip with a fixed mtime-free header (deterministic).
const data = JSON.parse(body);
writeFileSync(out, gzipSync(JSON.stringify(data), { level: 9 }));
console.log(`wrote ${out}: ${data.elements.length} elements, osm_base ${data.osm3s?.timestamp_osm_base ?? "?"}`);
