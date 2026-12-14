/**
 * Landmark overrides (TECHNICAL_ARCHITECTURE.md §13.5): OSM id → name, form and a compact
 * procedural description that the client turns into domes and minarets. The description
 * travels in the chunk as a string, e.g. "hall=22;dome=11.7,43;half=4;min=6,64", so the
 * client needs no second copy of landmarks.json. A non-empty spec also marks the building
 * as a landmark (not for sale, GDD §3); the server keeps the final say (Phase 3).
 */
import type { Form } from "./classify.ts";

export interface Landmark {
  name?: string; form?: Form; hall: number;
  dome?: [number, number]; half?: number; minarets?: [number, number];
}
export type LandmarkTable = Record<string, Landmark>;

/** Parses landmarks.json; keys starting with "_" are comments. Throws on bad entries. */
export function parseLandmarks(json: unknown): LandmarkTable {
  const out: LandmarkTable = {};
  for (const [id, v] of Object.entries(json as Record<string, unknown>)) {
    if (id.startsWith("_")) continue;
    const l = v as Landmark;
    if (!(typeof l.hall === "number" && l.hall > 0)) throw new Error(`landmark ${id}: hall must be a positive number`);
    if (l.dome && !(l.dome.length === 2 && l.dome[0] > 0 && l.dome[1] > l.hall)) throw new Error(`landmark ${id}: dome top must be above the hall`);
    if (l.minarets && !(l.minarets.length === 2 && l.minarets[0] >= 0 && l.minarets[0] <= 8)) throw new Error(`landmark ${id}: 0..8 minarets`);
    out[id] = l;
  }
  return out;
}

/** Compact spec string for the chunk (format in the file header). */
export function landmarkSpec(l: Landmark): string {
  const parts = [`hall=${l.hall}`];
  if (l.dome) parts.push(`dome=${l.dome[0]},${l.dome[1]}`);
  if (l.half) parts.push(`half=${l.half}`);
  if (l.minarets) parts.push(`min=${l.minarets[0]},${l.minarets[1]}`);
  return parts.join(";");
}
