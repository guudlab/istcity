# iCityLive — Game Design Document

Status: **v1.0** (Phase 1 done; property scope decided 14 Dec 2026) · This captures the approved vision and the decisions so far. Economy numbers and monetisation are intentionally open.

## 1. Pitch
iCityLive is a mobile-first, online city simulation built on the real geography of Istanbul. Players explore a stylised-realistic 3D Istanbul, buy virtual properties at real locations, run businesses in them, earn active and offline income, and meet, visit and trade with other players in one persistent shared world.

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
| Property scope (14 Dec 2026) | The whole city is visible, but only a **selected share of buildings is purchasable**, opened **district by district** (Historical Peninsula first; Beyoğlu, Kadıköy and others as the player base grows). Scarcity keeps prices and player density healthy. |
| Property unit (14 Dec 2026) | **One building = one property**, never single flats. Apartments, shops and offices inside a building become in-building upgrades ("kat/birim"). OSM has no flat-level data. |
| Purchasable types (14 Dec 2026) | Residential, shops/retail and offices are purchasable. Mosques, museums, schools, hospitals and similar stay **landmarks**: not for sale, they give a bonus to nearby properties. In Sultanahmet, well under half of the ~3,100 buildings are expected to be for sale. |
| Pricing inputs (14 Dec 2026) | Price depends on location: main-street frontage, distance to landmarks and footprint area (exact formula still open, §8). |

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

Purchasable types and landmark handling are decided (§3, 14 Dec 2026): residential, retail and office buildings can be bought; religious, historic and public buildings are landmarks that boost their surroundings. The PoC only displays the category.

## 5. Core loop (target, post-PoC)
Explore → select a building → see its info → buy (server-validated) → open or assign a business → collect active income (tasks/customers) and offline income → upgrade → expand to more properties → visit, trade and partner with others. Phases 4–5 cover everything up to "expand" (architecture §15, §17); visiting, offers, a player market, chat and a leaderboard are Phase 6 (§18); a daily login streak, daily tasks, achievements and notifications are Phase 7 (§20, Kaan's choice 16 Dec 2026); partnerships are Phase 8 (§21, Kaan's choice 16 Dec 2026): a building is split into 10 shares, the owner manages it and keeps at least half, partners buy shares and get their part of the passive income.

## 6. Phase 1 player experience (proof of concept)
- Launch straight into a ~1.5 km² slice of the Historical Peninsula around Sultanahmet.
- Pan, zoom, rotate and tilt with touch or mouse/keyboard; default isometric view.
- Tap or click any building: it highlights and a panel shows what we actually know about it: category, OSM address if tagged (names only on landmarks and other unsellable buildings, architecture §22), footprint area, height/levels, OSM id, and a "Focus" button.
- Ownership, price and business fields show **"Not available yet — no server connected"**. No fake owners or prices.
- "© OpenStreetMap contributors" attribution is always visible.

## 7. Visual direction (initial)
- **Portrait phone game** (Kaan, 14 Dec 2026). Reference: final game mockup (map with bottom sheet, business screen, visit/trade/chat), file `previews/final_game_mockup.png` in the project files. Currency names in the mockup (Akçe, Lale) are placeholders until §8 is decided.
- **2D-isometric map look**: orthographic, 45° rotated, ~30° tilt.
- Warm, readable, slightly saturated palette; category tints subtle, not cartoonish.
- Clean extruded massing in the PoC; facade textures, roof types and landmark models come later.
- UI: bottom-sheet panels on mobile, large touch targets, legible over a busy map.

## 8. Open questions (for Kaan)
1. ~~Which categories are purchasable?~~ Decided (§3). Still open: could landmarks be "sponsorable"?
2. Exact pricing formula (inputs decided in §3: frontage, landmark proximity, footprint area) and whether the market is dynamic. **Proposed for Phase 4 (architecture §15.2):** 100 Akçe per m² of footprint (40–1 500 m²) × up to 1.5 for main-street frontage × up to 1.5 for landmark proximity × zone factor; static prices, no dynamic market yet.
3. Currency design: single soft currency, or soft + premium? Any real-money purchases? (Needs legal review, see architecture R12.) **Proposed for Phase 4 (§15.1):** one soft currency, Akçe, 50 000 starting grant; no premium currency and no real money yet ("Lale" reserved).
4. ~~Split buildings into flats?~~ Decided (§3): one building is one property; units are upgrades.
5. Offline income cap (e.g. 8 h) and how active play boosts it. **Proposed for Phase 4 (§15.3):** 0.5 % of the price per hour (by category), 8 h cap, collected with "Topla"; active boosts come with businesses (Phase 5).
6. Language: Turkish + English from day one?
7. Businesses (Phase 5). **Proposed (architecture §17):** 6 types (Kafe, Lokanta, Hediyelik eşya, Pansiyon, Butik otel, Ofis/Tur acentesi) by building category; opening costs 10 % of the price paid and multiplies income ×1.2–1.5; levels 1–5 up to ×2.3; 3 one-time upgrades per type (floors such as "Teras katı" are upgrades); short server-timed events ("Turist kafilesi geldi") pay 1 h of income, up to 8 a day; no upkeep.
8. Player level/XP (avatar badge in the mockup): proposed for Phase 6, where levels are visible to others.
