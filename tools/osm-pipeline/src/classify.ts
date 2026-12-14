/**
 * Tag normalisation: OSM tags -> iCityLive building category and height.
 * Categories are defined in GDD.md §4. Descriptive only, no game values.
 */
import type { Tags } from "./osm.ts";

export type Category =
  | "residential" | "commercial" | "office" | "retail" | "hotel"
  | "religious" | "historic" | "public" | "industrial" | "other";

export const CATEGORIES: readonly Category[] = [
  "residential", "commercial", "office", "retail", "hotel",
  "religious", "historic", "public", "industrial", "other",
];

const B_RELIGIOUS = new Set(["mosque", "church", "chapel", "cathedral", "synagogue", "temple", "religious", "shrine", "monastery"]);
const B_PUBLIC = new Set(["public", "government", "civic", "school", "university", "college", "hospital", "train_station", "transportation", "fire_station", "kindergarten", "museum"]);
const A_PUBLIC = new Set(["school", "hospital", "townhall", "police", "university", "college", "library", "courthouse", "clinic", "fire_station"]);
const B_HOTEL = new Set(["hotel"]);
const T_HOTEL = new Set(["hotel", "hostel", "guest_house", "motel", "apartment"]);
const B_RETAIL = new Set(["retail", "supermarket", "kiosk"]);
const B_COMMERCIAL = new Set(["commercial"]);
const A_COMMERCIAL = new Set(["restaurant", "cafe", "bank", "pharmacy", "fast_food", "bar", "pub", "marketplace"]);
const B_INDUSTRIAL = new Set(["industrial", "warehouse", "manufacture", "garage", "garages", "service", "storage_tank"]);
const B_RESIDENTIAL = new Set(["residential", "apartments", "house", "detached", "terrace", "dormitory", "semidetached_house", "bungalow"]);

/** Maps tags to a category. Order matters: most specific/protected first. */
export function classify(t: Tags): Category {
  const b = t.building ?? "yes";
  if (B_RELIGIOUS.has(b) || t.amenity === "place_of_worship") return "religious";
  if (t.historic || t.tourism === "museum" || b === "palace" || b === "castle") return "historic";
  if (B_PUBLIC.has(b) || (t.amenity && A_PUBLIC.has(t.amenity))) return "public";
  if (B_HOTEL.has(b) || (t.tourism && T_HOTEL.has(t.tourism))) return "hotel";
  if (b === "office" || t.office) return "office";
  if (B_RETAIL.has(b) || t.shop === "mall" || t.shop === "supermarket") return "retail";
  if (B_COMMERCIAL.has(b) || t.shop || (t.amenity && A_COMMERCIAL.has(t.amenity))) return "commercial";
  if (B_INDUSTRIAL.has(b)) return "industrial";
  if (B_RESIDENTIAL.has(b)) return "residential";
  return "other";
}

/** Architectural form that drives a special shape in the client (§13.5); "" = ordinary building. */
export type Form = "" | "mosque" | "church" | "synagogue" | "ruins" | "canopy";

/**
 * What the building is, as far as its silhouette goes (Kaan, 14 Dec 2026: mosques need
 * domes and minarets, churches must read as churches). Religion beats the building tag,
 * because converted buildings (e.g. Küçük Ayasofya) are tagged building=church, religion=muslim.
 */
export function formOf(t: Tags): Form {
  const b = t.building ?? "yes";
  const name = (t.name ?? "").toLocaleLowerCase("tr");
  const worship = t.amenity === "place_of_worship" || B_RELIGIOUS.has(b);
  if (t.religion === "muslim" || b === "mosque" || (worship && /\b(cami|camii|camisi|mescidi?)\b/u.test(name))) return "mosque";
  if (t.religion === "christian" || ["church", "chapel", "cathedral", "basilica"].includes(b) || (worship && name.includes("kilise"))) return "church";
  if (t.religion === "jewish" || b === "synagogue") return "synagogue";
  if (b === "ruins" || t.ruins === "yes") return "ruins";
  if (b === "roof" || b === "canopy") return "canopy";
  return "";
}

/** Storey height used to convert building:levels to metres. */
export const LEVEL_HEIGHT_M = 3.2;
/** Extra height for roof structure/parapet when derived from levels. */
export const ROOF_ALLOWANCE_M = 0.8;
export const MIN_HEIGHT_M = 3;
export const MAX_HEIGHT_M = 120;

/** Default height per category when OSM has no height or levels. */
export const DEFAULT_HEIGHT_M: Record<Category, number> = {
  residential: 4 * LEVEL_HEIGHT_M, commercial: 4 * LEVEL_HEIGHT_M, office: 5 * LEVEL_HEIGHT_M,
  retail: 2 * LEVEL_HEIGHT_M, hotel: 5 * LEVEL_HEIGHT_M, religious: 12, historic: 9,
  public: 3 * LEVEL_HEIGHT_M, industrial: 8, other: 3 * LEVEL_HEIGHT_M,
};

/** Parses an OSM length like "12", "12.5 m", "12,5". Returns null if not usable. */
export function parseMetres(v: string | undefined): number | null {
  if (!v) return null;
  const m = /^\s*(\d+(?:[.,]\d+)?)\s*(m|meters?|metres?)?\s*$/i.exec(v);
  if (!m) return null;
  const n = parseFloat(m[1].replace(",", "."));
  return Number.isFinite(n) && n > 0 ? n : null;
}

/** Parses building:levels (allows "3", "3.5"). */
export function parseLevels(v: string | undefined): number | null {
  if (!v) return null;
  const n = parseFloat(v.replace(",", "."));
  return Number.isFinite(n) && n > 0 && n < 100 ? n : null;
}

/** FNV-1a 32-bit hash; deterministic across runs and platforms. */
export function fnv1a(s: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
  return h >>> 0;
}

/** "district": floor count drawn from the neighbourhood's İBB floor statistics (§13.9). */
export type HeightSource = "height" | "levels" | "default" | "district";

/**
 * Resolves a building's height in metres.
 * height tag > building:levels × 3.2 + roof > category default × deterministic jitter (±15 %).
 */
export function resolveHeight(id: string, t: Tags, cat: Category): { h: number; lv: number | null; src: HeightSource } {
  const lv = parseLevels(t["building:levels"]);
  const clamp = (x: number) => Math.min(MAX_HEIGHT_M, Math.max(MIN_HEIGHT_M, x));
  const tagged = parseMetres(t.height);
  if (tagged !== null) return { h: round1(clamp(tagged)), lv, src: "height" };
  if (lv !== null) return { h: round1(clamp(lv * LEVEL_HEIGHT_M + ROOF_ALLOWANCE_M)), lv, src: "levels" };
  if (t.building === "roof") return { h: 4, lv: null, src: "default" };
  const jitter = 0.85 + (fnv1a(id) % 1000) / 1000 * 0.3;
  return { h: round1(clamp(DEFAULT_HEIGHT_M[cat] * jitter)), lv: null, src: "default" };
}

const round1 = (x: number) => Math.round(x * 10) / 10;

/** Short human-readable address from addr:* tags, or undefined. */
export function formatAddress(t: Tags): string | undefined {
  const street = t["addr:street"], num = t["addr:housenumber"];
  const parts = [street && num ? `${street} No:${num}` : street ?? (num ? `No:${num}` : undefined), t["addr:district"] ?? t["addr:suburb"]];
  const s = parts.filter(Boolean).join(", ");
  return s || undefined;
}
