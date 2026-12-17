/**
 * Prints the price/income distribution of the buildings that curation puts on sale
 * (ROADMAP 4.1), straight from a pipeline export, without a database.
 *
 * Also prints business paybacks, simulated players (ROADMAP 5.1) and the daily engagement rewards (7.1).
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

// ---- Phase 5: businesses (ROADMAP 5.1) ----
import { validateCatalog } from "./src/economy/business.ts";
import { businessReport, simulatePlayer, type ListedBuilding } from "./src/economy/report.ts";
import { listPrice, incomePerHour } from "./src/economy/price.ts";
import { dailyFaucet, validateEngagement } from "./src/economy/engagement.ts";

const eng = validateEngagement(JSON.parse(readFileSync(`${here}/economy/engagement.json`, "utf8")));

const cat = validateCatalog(JSON.parse(readFileSync(`${here}/economy/businesses.json`, "utf8")));
const listed: ListedBuilding[] = items.map((b) => {
  const price = listPrice(b, cfg, b.zone_factor);
  return { building_id: b.building_id, category: b.category, area_m2: b.area_m2, price, income_per_hour: incomePerHour(price, b.category, cfg) };
});
const br = businessReport(listed, cat);
console.log(`\nbusinesses (catalog v${cat.economy_version}): buildings per type ${JSON.stringify(br.eligible_by_type)}, without any type ${br.no_type}`);
console.log("payback in hours of accrual (median, p25–p75):");
for (const r of br.payback) console.log(`  ${r.type.padEnd(11)} ${r.action.padEnd(18)} cost ${String(Math.round(r.cost_share * 100)).padStart(3)} %  ${String(r.payback_h.median).padStart(4)} h  (${r.payback_h.p25}–${r.payback_h.p75})`);
for (const habits of [
  { name: "casual (2 sessions, 2 events/day)", sessions_per_day: 2, events_per_day: 2 },
  { name: "regular (3 sessions, 4 events/day)", sessions_per_day: 3, events_per_day: 4 },
  { name: "keen (6 sessions, 8 events/day)", sessions_per_day: 6, events_per_day: 8 },
]) {
  const days = simulatePlayer(listed, cat, { ...habits, days: 60, buy_from_quantile: 0.4, max_properties: cfg.max_properties_per_player, starting_grant: cfg.starting_grant });
  console.log(`\nsimulated player, ${habits.name}:`);
  for (const d of days.filter((d) => [1, 2, 3, 7, 14, 30, 60].includes(d.day))) {
    console.log(`  day ${String(d.day).padStart(2)}: ${d.buildings} buildings, ${d.businesses} businesses, levels ${d.levels}, upgrades ${d.upgrades}, ${fmt(d.income_per_hour)} Akçe/h, earned ${fmt(d.earned)} (events ${fmt(d.earned_events)}), spent ${fmt(d.spent)}, balance ${fmt(d.balance)}`);
  }
  // ---- Phase 7 (ROADMAP 7.1 checkpoint): daily rewards next to what the day earned ----
  console.log(`  engagement rewards if everything is claimed (economy v${eng.economy_version}; not reinvested by the simulation):`);
  for (const d of days.filter((d) => [1, 7, 30, 60].includes(d.day))) {
    const earnedToday = d.earned - (days[d.day - 2]?.earned ?? 0);
    const f = dailyFaucet(eng, d.income_per_hour);
    console.log(`    day ${String(d.day).padStart(2)}: streak ~${fmt(f.streak_per_day)} + tasks ${fmt(f.tasks_per_day)} = ${fmt(f.total_per_day)} Akçe/day vs earned that day ${fmt(earnedToday)} (+${Math.round((100 * f.total_per_day) / Math.max(1, earnedToday))} %)`);
  }
}

// ---- Phase 8 (ROADMAP 8.1 checkpoint): share payback vs. owning ----
import { partnershipReport } from "./src/economy/report.ts";
if (cfg.partnership) {
  const pr = partnershipReport(listed, cat, cfg.partnership);
  const pc = cfg.partnership;
  console.log(`\npartnerships (economy v${cfg.economy_version}): ${pc.units} shares, manager cut ${Math.round(pc.manager_cut * 100)} %, fee ${Math.round(pc.trade_fee * 100)} %`);
  console.log(`selling ${pc.max_sold_units} shares at unit value raises ${Math.round(pr[0]?.raise_share * 100)} % of the book value at once`);
  console.log("payback in hours of accrual, owner (book value) vs one share at unit value (median, p25–p75):");
  for (const r of pr) console.log(`  ${r.type.padEnd(11)} ${r.state.padEnd(8)} owner ${String(r.owner_payback_h.median).padStart(4)} h (${r.owner_payback_h.p25}–${r.owner_payback_h.p75})  share ${String(r.share_payback_h.median).padStart(4)} h (${r.share_payback_h.p25}–${r.share_payback_h.p75})`);
}
