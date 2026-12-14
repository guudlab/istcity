/**
 * Data-side budget checks derived from TECHNICAL_ARCHITECTURE.md §11.
 * Rough triangle estimate per building: walls 2 per edge + roof (n - 2).
 */
import type { Manifest } from "./pipeline.ts";

/** Max estimated triangles per chunk (≈ 300k on screen / ~9 chunks typically in view). */
export const MAX_TRIANGLES_PER_CHUNK = 60_000;
/** PoC map data size budget for the APK. */
export const MAX_REGION_BYTES = 10 * 1024 * 1024;

/** Returns human-readable budget violations (empty when within budget). */
export function checkBudgets(m: Manifest, totalBytes: number): string[] {
  const out: string[] = [];
  const estTris = m.stats.max_footprint_vertices_per_chunk * 3;
  if (estTris > MAX_TRIANGLES_PER_CHUNK) out.push(`~${estTris} triangles in the densest chunk > ${MAX_TRIANGLES_PER_CHUNK}`);
  if (totalBytes > MAX_REGION_BYTES) out.push(`${totalBytes} bytes of chunk data > ${MAX_REGION_BYTES}`);
  return out;
}
