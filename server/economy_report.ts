/**
 * Prints the price/income distribution of the buildings that curation puts on sale
 * (ROADMAP 4.1), straight from a pipeline export, without a database.
 *
 * Usage: node economy_report.ts ../tools/osm-pipeline/out/historical_peninsula.buildings.ndjson.gz
 * Same curation rules and zones as the import, so the set matches the live for-sale list
 * (except for buildings whose property id differs, which does not change the set).
 */
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { parseExport } from "./src/import/parse.ts";
import { curate, parseOverrides, type Zone } from "./src/curation/rules.ts";
import { validateEconomy } from "./src/economy/config.ts";
import { economyReport, type PricedInput } from "./src/economy/report.ts";

const file = process.argv[2];
if (!file) { console.error("usage: node economy_report.ts <region>.buildings.ndjson.gz"); process.exit(2); }
const here = import.meta.dirname;
const bytes = readFileSync(file);
const parsed = parseExport(file.endsWith(".gz") ? gunzipSync(bytes).toString("utf8") : bytes.toString("utf8"));
const cfg = validateEconomy(JSON.parse(readFileSync(`${here}/economy/config.json`, "utf8")));
const zones = (JSON.parse(readFileSync(`${here}/curation/zones.json`, "utf8")) as { zones: Zone[] }).zones.filter((z) => z.region === parsed.header.region);
const overrides = parseOverrides(readFileSync(`${here}/curation/overrides.csv`, "utf8"));
const byId = new Map(parsed.buildings.map((b) => [b.id, b]));
const out = curate(parsed.buildings.map((b) => ({
  property_id: b.id, building_id: b.id, use: b.use, area_m2: b.area_m2, frontage_m: b.fr > 0 ? b.fr : null,
  landmark_dist_m: b.ld, eligible: b.el, mahalle_key: b.mahalle,
})), zones, overrides);
const zoneFactor = new Map(zones.map((z) => [z.zone_id, z.price_factor ?? 1]));
const items: PricedInput[] = out.filter((o) => o.listing === "for_sale").map((o) => {
  const b = byId.get(o.property_id)!;
  return { building_id: b.id, category: b.cat, mahalle_key: b.mahalle ?? "?", area_m2: b.area_m2, frontage_m: b.fr > 0 ? b.fr : null, landmark_dist_m: b.ld, zone_factor: zoneFactor.get(o.zone_id!) ?? 1 };
});
const r = economyReport(items, cfg);
const fmt = (n: number) => n.toLocaleString("tr-TR");
const line = (name: string, s: typeof r.all) => console.log(`${name.padEnd(16)} n=${String(s.n).padStart(5)}  min ${fmt(s.min)}  p25 ${fmt(s.p25)}  median ${fmt(s.median)}  p75 ${fmt(s.p75)}  p90 ${fmt(s.p90)}  max ${fmt(s.max)}`);
console.log(`economy v${cfg.economy_version}, region ${parsed.header.region}`);
line("price (Akçe)", r.all);
line("income/h", r.income_per_hour);
line("payback h", r.payback_hours);
console.log(`affordable with the ${fmt(cfg.starting_grant)} grant: ${r.affordable_with_grant} of ${r.all.n}; total value ${fmt(r.all.sum)}`);
for (const [k, s] of Object.entries(r.by_mahalle)) line(k, s);
