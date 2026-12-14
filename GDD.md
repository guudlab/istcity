# ISTCITY — Game Design Document

Status: **v1.0** (Phase 1 done; property scope decided 14 Dec 2026) · This captures the approved vision and the decisions so far. Economy numbers and monetisation are intentionally open.

## 1. Pitch
ISTCITY is a mobile-first, online city simulation built on the real geography of Istanbul. Players explore a stylised-realistic 3D Istanbul, buy virtual properties at real locations, run businesses in them, earn active and offline income, and meet, visit and trade with other players in one persistent shared world.

## 2. Pillars
1. **Real place, recognisable.** You can find your street, your neighbourhood, the landmarks you know.
2. **Ownership that means something.** One owner per property; scarcity is real because the map is real.
3. **Play in minutes, progress for months.** Short active sessions plus offline income.
4. **A living shared city.** Other players' businesses are visible, visitable and tradeable.

## 3. Approved decisions
| Area | Decision |
|---|---|
| Engine / language | Godot 4.x stable, GDScript |
| Platforms | Android and iOS (mobile-first) |
| Visual style | Stylised realistic 3D |
| Camera | Free camera, isometric default orientation |
| World | Istanbul; first playable district: **Historical Peninsula** (Fatih) |
| Map data | OpenStreetMap; PostgreSQL + PostGIS |
| Backend / auth | TypeScript backend; Supabase Auth |
| Ownership | One owner per property |
| Economy | Hybrid offline + active |
| Multiplayer | Social: visits, trading, chat |

## 4. Property categories (initial)
Derived from OSM tags by the data pipeline, used for visuals now and gameplay later.

| Category | Typical OSM tags | Gameplay role (future) |
|---|---|---|
| residential | building=house/apartments/residential | Rent income; low upkeep |
| commercial | building=commercial; shop=*/amenity on ground floor | Shops, cafés; active income |
| office | building=office; office=* | Office businesses |
| retail | building=retail; shop=mall | Large retail |
| hotel | tourism=hotel | Tourism income (strong in the Historical Peninsula) |
| religious | building=mosque/church/synagogue; amenity=place_of_worship | **Not purchasable** (landmark) |
| historic / public | historic=*, building=public/government/school/hospital, museums | **Not purchasable**; may give area bonuses |
| industrial | building=industrial/warehouse | Production (later) |
| other | building=yes and unknowns | Generic purchasable lot |

Which categories are purchasable, and how landmarks are handled, is an open design question (§8). The PoC only displays the category.

## 5. Core loop (target, post-PoC)
Explore → select a building → see its info → buy (server-validated) → open or assign a business → collect active income (tasks/customers) and offline income → upgrade → expand to more properties → visit, trade and partner with others.

## 6. Phase 1 player experience (proof of concept)
- Launch straight into a ~1.5 km² slice of the Historical Peninsula around Sultanahmet.
- Pan, zoom, rotate and tilt with touch or mouse/keyboard; default isometric view.
- Tap or click any building: it highlights and a panel shows what we actually know about it: category, OSM name/address if tagged, footprint area, height/levels, OSM id, and a "Focus" button.
- Ownership, price and business fields show **"Not available yet — no server connected"**. No fake owners or prices.
- "© OpenStreetMap contributors" attribution is always visible.

## 7. Visual direction (initial)
- **Portrait phone game** (Kaan, 14 Dec 2026). Reference: final game mockup (map with bottom sheet, business screen, visit/trade/chat), file `previews/final_game_mockup.png` in the project files. Currency names in the mockup (Akçe, Lale) are placeholders until §8 is decided.
- **2D-isometric map look**: orthographic, 45° rotated, ~30° tilt.
- Warm, readable, slightly saturated palette; category tints subtle, not cartoonish.
- Clean extruded massing in the PoC; facade textures, roof types and landmark models come later.
- UI: bottom-sheet panels on mobile, large touch targets, legible over a busy map.

## 8. Open questions (for Kaan)
1. Which categories are purchasable? Are landmarks completely off-limits or "sponsorable"?
2. Property pricing model: footprint area × floors × district value? Dynamic market?
3. Currency design: single soft currency, or soft + premium? Any real-money purchases? (Needs legal review, see architecture R12.)
4. Can a building with many real flats/shops be split into multiple properties, or is one building one property?
5. Offline income cap (e.g. 8 h) and how active play boosts it.
6. Language: Turkish + English from day one?
