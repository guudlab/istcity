/**
 * Builds Godot map chunks for a region from its committed raw snapshot.
 *
 * Usage: node build.ts --region historical_peninsula_poc [--out ../../client/data/map]
 * Output: <out>/<region>/manifest.json and <out>/<region>/chunks/<i>_<j>.bin (format: src/binary.ts)
 */
import { readFileSync, writeFileSync, mkdirSync, rmSync, existsSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildRegion, type RegionConfig } from "./src/pipeline.ts";
import { checkBudgets } from "./src/budgets.ts";
import { encodeChunk } from "./src/binary.ts";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const arg = (name: string, def?: string) => { const i = args.indexOf(`--${name}`); return i >= 0 ? args[i + 1] : def; };
const region = arg("region");
if (!region) { console.error("usage: node build.ts --region <id> [--out DIR]"); process.exit(2); }

const cfg = JSON.parse(readFileSync(join(here, "regions", `${region}.json`), "utf8")) as RegionConfig;
const snapshot = `${region}.osm.json.gz`;
const rawPath = join(here, "raw", snapshot);
if (!existsSync(rawPath)) { console.error(`missing ${rawPath}; run: node fetch.ts --region ${region}`); process.exit(1); }
const raw = JSON.parse(gunzipSync(readFileSync(rawPath)).toString("utf8"));

const { manifest, chunks } = buildRegion(raw, cfg, snapshot);
const outDir = resolve(arg("out", join(here, "..", "..", "client", "data", "map"))!, region);
rmSync(join(outDir, "chunks"), { recursive: true, force: true });
mkdirSync(join(outDir, "chunks"), { recursive: true });
let bytes = 0;
const sizes = new Map<string, number>();
for (const [key, doc] of chunks) {
  const b = encodeChunk(doc, cfg.chunk_size_m);
  bytes += b.length;
  sizes.set(key, b.length);
  writeFileSync(join(outDir, "chunks", `${key}.bin`), b);
}
for (const c of manifest.chunks) c.bytes = sizes.get(`${c.i}_${c.j}`);
const m = JSON.stringify(manifest, null, 2) + "\n";
writeFileSync(join(outDir, "manifest.json"), m);

const s = manifest.stats;
console.log(`region ${region} (osm_base ${manifest.source.osm_base})`);
console.log(`  buildings ${s.buildings}, roads ${s.roads}, chunks ${s.chunks}, chunk data ${(bytes / 1024).toFixed(0)} KiB`);
console.log(`  vertices ${s.vertices_in} -> ${s.vertices_out}; max/chunk: ${s.max_buildings_per_chunk} buildings, ${s.max_footprint_vertices_per_chunk} footprint vertices`);
console.log(`  heights: ${JSON.stringify(s.height_source)}; self-intersecting ${s.self_intersecting}`);
console.log(`  dropped: ${JSON.stringify(s.dropped)}`);
console.log(`  categories: ${JSON.stringify(s.categories)}`);
const problems = checkBudgets(manifest, bytes);
for (const p of problems) console.warn(`  BUDGET: ${p}`);
process.exit(problems.length ? 1 : 0);
