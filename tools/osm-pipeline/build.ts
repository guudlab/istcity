/**
 * Builds Godot map chunks for a region from its committed raw snapshot.
 *
 * Usage: node build.ts --region historical_peninsula_poc [--out ../../client/data/map] [--export-buildings]
 * --export-buildings also writes out/<region>.buildings.ndjson.gz for the server import (src/export.ts, architecture §14.4).
 * Output: <out>/<region>/manifest.json and <out>/<region>/chunks/<i>_<j>.bin (format: src/binary.ts)
 */
import { readFileSync, writeFileSync, mkdirSync, rmSync, existsSync } from "node:fs";
import { gunzipSync, gzipSync } from "node:zlib";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildRegion, type RegionConfig } from "./src/pipeline.ts";
import { checkBudgets } from "./src/budgets.ts";
import { encodeChunk } from "./src/binary.ts";
import { parseLandmarks } from "./src/landmarks.ts";
import { parseFloorCsv } from "./src/districts.ts";
import { buildLodTiles, encodeLodTile, TILE_CHUNKS } from "./src/lod.ts";
import { buildContext, regionRect, CONTEXT_TILE_CHUNKS } from "./src/context.ts";
import { exportBuildings, extractMahalleler, mahalleIndex } from "./src/export.ts";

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

const landmarks = parseLandmarks(JSON.parse(readFileSync(join(here, "landmarks.json"), "utf8")));
// İBB neighbourhood floor statistics (§13.9, data/README.md), for regions that name a district.
const floors = cfg.ibb_district
  ? parseFloorCsv(readFileSync(join(here, "data", "ibb_mahalle_bina_2017.csv"), "utf8"), cfg.ibb_district)
  : new Map();
const { manifest, chunks } = buildRegion(raw, cfg, snapshot, landmarks, floors);
manifest.stats.landmarks.sort();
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
rmSync(join(outDir, "lod"), { recursive: true, force: true });
mkdirSync(join(outDir, "lod"), { recursive: true });
const tiles = buildLodTiles(chunks);
let lodBytes = 0;
manifest.lod = { tile_chunks: TILE_CHUNKS, tiles: [] };
for (const key of [...tiles.keys()].sort()) {
  const t = tiles.get(key)!;
  const b = encodeLodTile(t, cfg.chunk_size_m);
  lodBytes += b.length;
  writeFileSync(join(outDir, "lod", `${key}.bin`), b);
  manifest.lod.tiles.push({ i: t.tile[0], j: t.tile[1], buildings: t.buildings.length, dropped: t.dropped, triangles: t.triangles, bytes: b.length });
}
// Context ring (§13.11): only when the region names one and its snapshot is committed.
rmSync(join(outDir, "context"), { recursive: true, force: true });
const ctxSnapshot = `${region}.context.osm.json.gz`;
const ctxPath = join(here, "raw", ctxSnapshot);
let ctxBytes = 0;
if (cfg.context && existsSync(ctxPath)) {
  const ctxRaw = JSON.parse(gunzipSync(readFileSync(ctxPath)).toString("utf8"));
  const ctx = buildContext(ctxRaw, cfg, ctxSnapshot);
  mkdirSync(join(outDir, "context"), { recursive: true });
  const cr = regionRect({ ...cfg, bbox: cfg.context.bbox });
  const r2 = (v: number) => Math.round(v * 100) / 100;
  manifest.context = { tile_chunks: CONTEXT_TILE_CHUNKS, bbox: cfg.context.bbox,
    bounds_m: { min_x: r2(cr.minX), min_z: r2(cr.minZ), max_x: r2(cr.maxX), max_z: r2(cr.maxZ) }, source: { osm_base: ctx.osmBase, snapshot: ctxSnapshot }, buildings: ctx.buildings, tiles: [] };
  for (const key of [...ctx.tiles.keys()].sort()) {
    const t = ctx.tiles.get(key)!;
    const b = encodeLodTile(t, cfg.chunk_size_m);
    ctxBytes += b.length;
    writeFileSync(join(outDir, "context", `${key}.bin`), b);
    manifest.context.tiles.push({ i: t.tile[0], j: t.tile[1], buildings: t.buildings.length, dropped: t.dropped, triangles: t.triangles, bytes: b.length });
  }
} else if (cfg.context) {
  console.warn(`  no context snapshot ${ctxSnapshot}; run: node fetch.ts --region ${region} --context`);
}
// Neighbourhood outlines for the client's location label (architecture §14.8).
const mahalleler = extractMahalleler(raw);
writeFileSync(join(outDir, "mahalleler.json"), JSON.stringify(mahalleIndex(mahalleler, cfg.ibb_district ?? "")) + "\n");
const m = JSON.stringify(manifest, null, 2) + "\n";
writeFileSync(join(outDir, "manifest.json"), m);

const s = manifest.stats;
console.log(`region ${region} (osm_base ${manifest.source.osm_base})`);
console.log(`  buildings ${s.buildings}, roads ${s.roads}, chunks ${s.chunks}, chunk data ${(bytes / 1024).toFixed(0)} KiB`);
console.log(`  vertices ${s.vertices_in} -> ${s.vertices_out}; max/chunk: ${s.max_buildings_per_chunk} buildings, ${s.max_footprint_vertices_per_chunk} footprint vertices`);
console.log(`  heights: ${JSON.stringify(s.height_source)}; self-intersecting ${s.self_intersecting}`);
console.log(`  dropped: ${JSON.stringify(s.dropped)}`);
console.log(`  categories: ${JSON.stringify(s.categories)}`);
const maxTile = Math.max(0, ...manifest.lod.tiles.map((t) => t.triangles));
console.log(`  lod: ${manifest.lod.tiles.length} tiles, ${(lodBytes / 1024).toFixed(0)} KiB, max ${maxTile} triangles/tile, dropped ${manifest.lod.tiles.reduce((a, t) => a + t.dropped, 0)}`);
if (manifest.context) {
  const c = manifest.context;
  console.log(`  context: ${c.tiles.length} tiles, ${c.buildings} buildings, ${(ctxBytes / 1024).toFixed(0)} KiB, max ${Math.max(0, ...c.tiles.map((t) => t.triangles))} triangles/tile, dropped ${c.tiles.reduce((a, t) => a + t.dropped, 0)}`);
}
console.log(`  landmarks: ${manifest.stats.landmarks.length} of ${Object.keys(landmarks).length} in this region`);
console.log(`  İBB neighbourhoods used: ${manifest.stats.districts_used.length} of ${floors.size}; POI categories: ${manifest.stats.poi_categorised}; inside landmark grounds: ${manifest.stats.in_site}`);
// Landmarks inside the bbox whose id is not in the data: an OSM edit changed the id.
const missing = Object.keys(landmarks).filter((id) => !manifest.stats.landmarks.includes(id));
if (missing.length) console.warn(`  landmarks not found (fine if outside this region): ${missing.join(", ")}`);
if (args.includes("--export-buildings")) {
  const lines = exportBuildings(chunks, cfg, mahalleler, { snapshot, osm_timestamp: manifest.source.osm_base });
  mkdirSync(join(here, "out"), { recursive: true });
  const outFile = join(here, "out", `${region}.buildings.ndjson.gz`);
  const gz = gzipSync(lines.join("\n") + "\n", { level: 9 });
  writeFileSync(outFile, gz);
  const head = JSON.parse(lines[0]) as { buildings: number; mahalleler: number };
  console.log(`  export: ${outFile} (${head.buildings} buildings, ${head.mahalleler} mahalleler, ${(gz.length / 1024).toFixed(0)} KiB)`);
}
const problems = checkBudgets(manifest, bytes);
for (const p of problems) console.warn(`  BUDGET: ${p}`);
process.exit(problems.length ? 1 : 0);
