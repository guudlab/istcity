/**
 * Imports a building export into PostGIS (architecture §14.4).
 *
 * Usage: DATABASE_URL=postgres://... node import.ts ../tools/osm-pipeline/out/historical_peninsula.buildings.ndjson.gz
 * The `Backend import` workflow (step 3.7) runs this with the SUPABASE_DB_URL secret.
 * Later steps add identity matching (§14.5) and curation (§14.6) after the load.
 */
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { connect } from "./src/db/client.ts";
import { parseExport } from "./src/import/parse.ts";
import { loadExport } from "./src/import/load.ts";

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
  const r = await loadExport(sql, parsed, text, process.env.GITHUB_SHA ?? "local");
  console.log(`${parsed.header.region}: snapshot ${r.snapshotId} ${r.created ? "imported" : "already imported (no change)"}: ` +
    `${r.buildings} buildings, ${r.mahalleler} mahalleler, ${Date.now() - t0} ms`);
} finally {
  await sql.end();
}
