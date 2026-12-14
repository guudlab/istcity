/**
 * Stable property identity across OSM snapshots (architecture §14.5). Pure.
 *
 * Every building of a new snapshot is linked to a property:
 *   1. `same_id`  – the property's previous building has the same id and IoU ≥ 0.5;
 *   2. `geometry` – otherwise the best still-free property with IoU ≥ 0.6 (redrawn building, new id);
 *   3. `new`      – otherwise a new property.
 * Properties left without a building are retired, never deleted: `split` when
 * their old footprint now overlaps two or more buildings, `merged` when a single
 * new building also covers another old property, else `demolished` (gone, or
 * replaced by a clearly different building on the same spot).
 */

/** IoU needed to keep a property whose building kept its OSM id. */
export const SAME_ID_MIN_IOU = 0.5;
/** IoU needed to carry a property over to a building with a different id. */
export const GEOMETRY_MIN_IOU = 0.6;
/** Overlap (IoU) that counts as "covers" when naming a retirement reason. */
export const OVERLAP_MIN_IOU = 0.05;

/** A live property and the building it was linked to in the previous snapshot. */
export interface PrevLink { property_id: string; building_id: string }
/** Footprint overlap between a live property (its previous building) and a new building. */
export interface Overlap { property_id: string; building_id: string; iou: number }
/** How a new building got its property. */
export type MatchKind = "same_id" | "geometry" | "new";
/** Decision for one new building; `property_id` null means "create a new property". */
export interface LinkDecision { building_id: string; property_id: string | null; match: MatchKind; iou: number | null }
/** Why a property lost its building. */
export type RetireReason = "demolished" | "split" | "merged";
/** Matching result: one decision per new building (sorted by id) and the retirements. */
export interface MatchResult { links: LinkDecision[]; retired: Array<{ property_id: string; reason: RetireReason }> }

const byId = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);

/** Matches new buildings to live properties. Deterministic for the same input. */
export function matchProperties(prev: readonly PrevLink[], newBuildingIds: readonly string[], overlaps: readonly Overlap[]): MatchResult {
  const newIds = [...new Set(newBuildingIds)].sort(byId);
  const newSet = new Set(newIds);
  const prevByProperty = new Map(prev.map((l) => [l.property_id, l.building_id]));
  const iou = new Map<string, number>();
  for (const o of overlaps) {
    if (!prevByProperty.has(o.property_id) || !newSet.has(o.building_id)) continue;
    iou.set(`${o.property_id}|${o.building_id}`, o.iou);
  }
  const takenProperty = new Set<string>();
  const decided = new Map<string, LinkDecision>();

  // 1. Same id, still about the same footprint.
  for (const l of [...prev].sort((a, b) => byId(a.property_id, b.property_id))) {
    if (!newSet.has(l.building_id) || decided.has(l.building_id)) continue;
    const v = iou.get(`${l.property_id}|${l.building_id}`) ?? 0;
    if (v >= SAME_ID_MIN_IOU) {
      decided.set(l.building_id, { building_id: l.building_id, property_id: l.property_id, match: "same_id", iou: v });
      takenProperty.add(l.property_id);
    }
  }

  // 2. Geometry: best pairs first (ties by ids), both sides still free.
  const candidates = overlaps
    .filter((o) => o.iou >= GEOMETRY_MIN_IOU && prevByProperty.has(o.property_id) && newSet.has(o.building_id))
    .sort((a, b) => b.iou - a.iou || byId(a.property_id, b.property_id) || byId(a.building_id, b.building_id));
  for (const o of candidates) {
    if (takenProperty.has(o.property_id) || decided.has(o.building_id)) continue;
    decided.set(o.building_id, { building_id: o.building_id, property_id: o.property_id, match: "geometry", iou: o.iou });
    takenProperty.add(o.property_id);
  }

  // 3. Everything else is new.
  const links = newIds.map((id) => decided.get(id) ?? { building_id: id, property_id: null, match: "new" as const, iou: null });

  // Retirements, with a reason from the overlaps.
  const owner = new Map(links.filter((l) => l.property_id !== null).map((l) => [l.building_id, l.property_id!]));
  const retired: MatchResult["retired"] = [];
  for (const pid of [...prevByProperty.keys()].sort(byId)) {
    if (takenProperty.has(pid)) continue;
    const touching = overlaps.filter((o) => o.property_id === pid && newSet.has(o.building_id) && o.iou >= OVERLAP_MIN_IOU);
    let reason: RetireReason = "demolished";
    if (touching.length >= 2) reason = "split";
    else if (touching.length === 1) {
      const b = touching[0].building_id;
      // The building also covers another old property (kept by it, or now a new merged property).
      const others = overlaps.filter((o) => o.building_id === b && o.property_id !== pid && o.iou >= OVERLAP_MIN_IOU);
      // Otherwise the old building was replaced by a different one on the same spot.
      reason = others.length > 0 || owner.has(b) ? "merged" : "demolished";
    }
    retired.push({ property_id: pid, reason });
  }
  return { links, retired };
}
