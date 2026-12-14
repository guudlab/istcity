/** Test fixture: the pipeline's mini.osm.json exported like build.ts --export-buildings. */
import { readFileSync } from "node:fs";
import { buildRegion, type RegionConfig } from "../../../tools/osm-pipeline/src/pipeline.ts";
import { exportBuildings, extractMahalleler } from "../../../tools/osm-pipeline/src/export.ts";

const mini = JSON.parse(readFileSync(new URL("../../../tools/osm-pipeline/test/fixtures/mini.osm.json", import.meta.url), "utf8"));
const cfg: RegionConfig = {
  id: "test", name: "Test",
  bbox: { south: 41.0030, west: 28.9660, north: 41.0130, east: 28.9840 },
  chunk_size_m: 250, simplify_tolerance_m: 0.3, min_footprint_area_m2: 4,
};

/** mini.osm.json plus a mahalle over its eastern part, exported like build.ts --export-buildings. */
export function fixtureExport(mutate?: (els: Array<Record<string, unknown>>) => void): string {
  const els = (mini.elements as Array<Record<string, unknown>>).map((e) => ({ ...e }));
  const ring = [[41.004, 28.9775], [41.012, 28.9775], [41.012, 28.983], [41.004, 28.983]];
  ring.forEach(([lat, lon], k) => els.push({ type: "node", id: 9400 + k, lat, lon }));
  els.push({ type: "way", id: 9410, nodes: [9400, 9401, 9402, 9403, 9400] });
  els.push({ type: "relation", id: 9420, members: [{ type: "way", ref: 9410, role: "outer" }],
    tags: { type: "boundary", boundary: "administrative", admin_level: "8", name: "Sultanahmet Mahallesi" } });
  mutate?.(els);
  const raw = { osm3s: mini.osm3s, elements: els };
  const { chunks, manifest } = buildRegion(raw, cfg, "mini.osm.json");
  return exportBuildings(chunks, cfg, extractMahalleler(raw), { snapshot: "mini.osm.json", osm_timestamp: manifest.source.osm_base }).join("\n") + "\n";
}

