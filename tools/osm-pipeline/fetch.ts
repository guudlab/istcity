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
const endpoints = arg("endpoint") ? [arg("endpoint")!] : ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter"];
const query = overpassQuery(cfg);

let body: string | null = null;
for (const url of endpoints) {
  try {
    console.log(`POST ${url}`);
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "icitylive-osm-pipeline/0.1" },
      body: new URLSearchParams({ data: query }),
    });
    if (!res.ok) { console.error(`  HTTP ${res.status}`); continue; }
    body = await res.text();
    JSON.parse(body); // validate
    break;
  } catch (e) { console.error(`  failed: ${(e as Error).message}`); body = null; }
}
if (!body) { console.error("All Overpass endpoints failed."); process.exit(1); }

const out = join(here, "raw", `${region}.osm.json.gz`);
mkdirSync(dirname(out), { recursive: true });
// Re-serialise with stable formatting, then gzip with a fixed mtime-free header (deterministic).
const data = JSON.parse(body);
writeFileSync(out, gzipSync(JSON.stringify(data), { level: 9 }));
console.log(`wrote ${out}: ${data.elements.length} elements, osm_base ${data.osm3s?.timestamp_osm_base ?? "?"}`);
