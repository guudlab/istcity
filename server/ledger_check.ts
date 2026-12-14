/**
 * Prints the ledger health check (architecture §15.4) and exits 1 when something is wrong.
 * Usage: DATABASE_URL=postgres://... node ledger_check.ts
 */
import { readFileSync } from "node:fs";
import { connect } from "./src/db/client.ts";
import { validateEconomy } from "./src/economy/config.ts";
import { healthy, ledgerCheck } from "./src/economy/check.ts";

const url = process.env.DATABASE_URL;
if (!url) { console.error("usage: DATABASE_URL=postgres://... node ledger_check.ts"); process.exit(2); }
const cfg = validateEconomy(JSON.parse(readFileSync(`${import.meta.dirname}/economy/config.json`, "utf8")));
const sql = connect(url, { max: 1 });
try {
  const r = await ledgerCheck(sql, cfg.max_properties_per_player);
  console.log(JSON.stringify(r, null, 2));
  if (r.retired_owned > 0) console.log(`⚠ ${r.retired_owned} owned properties are retired: review game.ownership_events (retired_review)`);
  console.log(healthy(r) ? "ledger OK" : "LEDGER PROBLEM");
  process.exitCode = healthy(r) ? 0 : 1;
} finally {
  await sql.end();
}
