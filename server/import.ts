/**
 * Imports a building export into PostGIS (architecture §14.4).
 *
 * Usage: DATABASE_URL=postgres://... node import.ts ../tools/osm-pipeline/out/historical_peninsula.buildings.ndjson.gz
 * The `Backend import` workflow (step 3.7) runs this with the SUPABASE_DB_URL secret.
 * After the load, in the same transaction: property identity (§14.5). Then curation
 * (§14.6) from curation/zones.json and curation/overrides.csv, with list prices from
 * economy/config.json + businesses.json + engagement.json (§15.2, §17.1, §20); it re-runs when those files changed even if the snapshot did not.
 */
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { connect } from "./src/db/client.ts";
import { parseExport } from "./src/import/parse.ts";
import { loadExport } from "./src/import/load.ts";
import { assignProperties } from "./src/identity/apply.ts";
import { curateRegion } from "./src/curation/apply.ts";
import { parseOverrides, type Zone } from "./src/curation/rules.ts";
import { mergeEconomy } from "./src/economy/config.ts";

const file = process.argv[2];
const url = process.env.DATABASE_URL;
if (!file || !url) {
  console.error("usage: DATABASE_URL=postgres://... node import.ts <region>.buildings.ndjson.gz");
  process.exit(2);
}
const bytes = readFileSync(file);
const text = file.endsWith(".gz") ? gunzipSync(bytes).toString("utf8") : bytes.toString("utf8");
const parsed = parseExport(text);
const sql = connect(url, { max: 1 });
try {
  const t0 = Date.now();
  const r = await loadExport(sql, parsed, text, process.env.GITHUB_SHA ?? "local",
    (tx, sid, prev) => assignProperties(tx, parsed.header.region, sid, prev));
  console.log(`${parsed.header.region}: snapshot ${r.snapshotId} ${r.created ? "imported" : "already imported (no change)"}: ` +
    `${r.buildings} buildings, ${r.mahalleler} mahalleler, ${Date.now() - t0} ms`);
  if (r.after) console.log(`  properties: ${JSON.stringify(r.after)}`);
  const here = import.meta.dirname;
  const zones = (JSON.parse(readFileSync(`${here}/curation/zones.json`, "utf8")) as { zones: Zone[] }).zones;
  const overrides = parseOverrides(readFileSync(`${here}/curation/overrides.csv`, "utf8"));
  const economy = mergeEconomy(JSON.parse(readFileSync(`${here}/economy/config.json`, "utf8")), JSON.parse(readFileSync(`${here}/economy/businesses.json`, "utf8")), JSON.parse(readFileSync(`${here}/economy/engagement.json`, "utf8")));
  const c = await curateRegion(sql, parsed.header.region, zones, overrides, economy);
  console.log(`  curation ${c.skipped ? "unchanged" : `run ${c.run_id}`}: ${JSON.stringify(c.listings)}` +
    (c.skipped ? "" : `; ${c.priced} prices (economy v${economy.economy_version})`));
  if (c.retired_owned > 0) console.log(`  ⚠ ${c.retired_owned} owned properties were retired by this snapshot: review game.ownership_events (event retired_review)`);
  for (const [k, v] of Object.entries(c.by_mahalle).sort()) console.log(`    ${k}: ${v.for_sale}/${v.buildings} for sale (${(v.share * 100).toFixed(1)} %)`);
} finally {
  await sql.end();
}
