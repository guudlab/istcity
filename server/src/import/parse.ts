/**
 * Parses and validates the pipeline's building export (tools/osm-pipeline/src/export.ts,
 * architecture §14.4). Pure; rejects anything unexpected before it reaches the database.
 */

/** Format this importer understands. */
export const EXPORT_FORMAT = "icitylive-buildings";
export const EXPORT_VERSION = 1;

/** Ring of [lon, lat] points, closed. */
export type LonLatRing = Array<[number, number]>;

/** First line of the export. */
export interface ExportHeader {
  format: string; version: number; region: string; name: string; snapshot: string;
  osm_timestamp: string | null; chunk_size_m: number; buildings: number; mahalleler: number;
}
/** One neighbourhood outline. */
export interface ExportMahalle { key: string; name: string; osm_id: string; polygons: LonLatRing[][] }
/** One building with its descriptive facts. */
export interface ExportBuilding {
  id: string; polygon: LonLatRing[]; centroid: [number, number]; area_m2: number;
  cat: string; use: string; fr: number; ld: number | null; h: number; el: boolean;
  mahalle: string | null; chunk: [number, number]; name?: string; addr?: string;
}
/** A whole parsed export. */
export interface ParsedExport { header: ExportHeader; mahalleler: ExportMahalle[]; buildings: ExportBuilding[] }

const USES = new Set(["residential", "retail", "office", "landmark", "other"]);
const ID_RE = /^[wr][0-9]+(_[0-9]+)?$/;

function fail(line: number, msg: string): never {
  throw new Error(`export line ${line}: ${msg}`);
}

function isNum(v: unknown): v is number { return typeof v === "number" && Number.isFinite(v); }

function checkRing(r: unknown, line: number): LonLatRing {
  if (!Array.isArray(r) || r.length < 4) fail(line, "ring needs at least 4 points");
  for (const p of r) {
    if (!Array.isArray(p) || p.length !== 2 || !isNum(p[0]) || !isNum(p[1]) || Math.abs(p[0]) > 180 || Math.abs(p[1]) > 90) fail(line, "bad [lon, lat] point");
  }
  const a = r[0], b = r[r.length - 1];
  if (a[0] !== b[0] || a[1] !== b[1]) fail(line, "ring is not closed");
  return r as LonLatRing;
}

/** Parses the NDJSON text; throws with the line number on the first problem. */
export function parseExport(text: string): ParsedExport {
  const lines = text.split("\n").filter((l) => l.trim() !== "");
  if (lines.length === 0) throw new Error("export is empty");
  const header = JSON.parse(lines[0]) as ExportHeader & { type?: string };
  if (header.type !== "header" || header.format !== EXPORT_FORMAT) fail(1, "not an iCityLive building export");
  if (header.version !== EXPORT_VERSION) fail(1, `export version ${header.version}, importer understands ${EXPORT_VERSION}`);
  if (typeof header.region !== "string" || !/^[a-z0-9_]+$/.test(header.region)) fail(1, "bad region id");
  const mahalleler: ExportMahalle[] = [];
  const buildings: ExportBuilding[] = [];
  const seen = new Set<string>();
  for (let i = 1; i < lines.length; i++) {
    const n = i + 1;
    let r: Record<string, unknown>;
    try { r = JSON.parse(lines[i]); } catch { fail(n, "not JSON"); }
    if (r.type === "mahalle") {
      if (typeof r.key !== "string" || r.key === "" || typeof r.name !== "string") fail(n, "mahalle needs key and name");
      if (!Array.isArray(r.polygons) || r.polygons.length === 0) fail(n, "mahalle needs polygons");
      const polygons = (r.polygons as unknown[]).map((p) => {
        if (!Array.isArray(p) || p.length === 0) fail(n, "empty polygon");
        return p.map((ring) => checkRing(ring, n));
      });
      mahalleler.push({ key: r.key, name: r.name, osm_id: String(r.osm_id ?? ""), polygons });
    } else if (r.type === "building") {
      const id = r.id;
      if (typeof id !== "string" || !ID_RE.test(id)) fail(n, `bad building id ${String(id)}`);
      if (seen.has(id)) fail(n, `duplicate building id ${id}`);
      seen.add(id);
      if (!Array.isArray(r.polygon) || r.polygon.length === 0) fail(n, "building needs a polygon");
      const polygon = (r.polygon as unknown[]).map((ring) => checkRing(ring, n));
      if (!USES.has(r.use as string)) fail(n, `bad use ${String(r.use)}`);
      if (!isNum(r.area_m2) || r.area_m2 < 0 || !isNum(r.h) || !isNum(r.fr) || (r.ld !== null && !isNum(r.ld)) || typeof r.el !== "boolean") fail(n, "bad facts");
      const c = r.centroid, ch = r.chunk;
      if (!Array.isArray(c) || !isNum(c[0]) || !isNum(c[1])) fail(n, "bad centroid");
      if (!Array.isArray(ch) || !Number.isInteger(ch[0]) || !Number.isInteger(ch[1])) fail(n, "bad chunk");
      buildings.push({
        id, polygon, centroid: [c[0], c[1]], area_m2: r.area_m2, cat: String(r.cat), use: r.use as string,
        fr: r.fr, ld: r.ld as number | null, h: r.h, el: r.el, mahalle: typeof r.mahalle === "string" ? r.mahalle : null,
        chunk: [ch[0], ch[1]], name: typeof r.name === "string" ? r.name : undefined, addr: typeof r.addr === "string" ? r.addr : undefined,
      });
    } else {
      fail(n, `unknown line type ${String(r.type)}`);
    }
  }
  if (buildings.length !== header.buildings) throw new Error(`header says ${header.buildings} buildings, found ${buildings.length}`);
  if (mahalleler.length !== header.mahalleler) throw new Error(`header says ${header.mahalleler} mahalleler, found ${mahalleler.length}`);
  return { header, mahalleler, buildings };
}

/** SHA-256 of the export text, hex; identifies a snapshot for idempotent imports. */
export async function contentHash(text: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return [...d].map((b) => b.toString(16).padStart(2, "0")).join("");
}
