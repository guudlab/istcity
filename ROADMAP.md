# iCityLive — Roadmap

Status: **v1.0, approved 14 Dec 2026; Phase 2 plan approved 14 Dec 2026; Phase 4 plan approved 14 Dec 2026 (PR 46); Phase 5 plan approved 14 Dec 2026 (PR 56); Phase 7 plan approved 16 Dec 2026 (PR 69); Phase 8 plan proposed 16 Dec 2026.** Phase 1 steps 1.0–1.7 and 1.9 done; 1.8 waits for on-device numbers. Each phase ends with a demo and a go/no-go review. No phase starts its major features before their architecture section is written.

## Phase overview
| Phase | Goal | Exit criteria (summary) |
|---|---|---|
| **0. Setup** | Repo, Godot install, CI skeleton | Empty project opens; CI runs an empty test suite green |
| **1. Proof of concept** | Real Sultanahmet buildings in 3D, camera, selection, info panel, on Android | See Phase 1 Definition of Done below |
| 2. Map engine at scale | Whole Historical Peninsula: roads, binary chunks, LOD, landmark overrides, facade atlas, quality tiers | 60 FPS mid-range Android over the full district; streaming without hitches |
| 3. Backend foundation | TS API, PostGIS import, Supabase Auth, read-only property API, `property_id` mapping | Client shows real server data for properties; auth flow works; no client writes |
| 4. Ownership & economy core | Server-authoritative purchase, wallet + double-entry ledger, offline income | Purchases are atomic, idempotent and audited; tests for race conditions |
| 5. Businesses & upgrades | Business types, active income loop, upgrades | Playable core loop end to end |
| 6. Social multiplayer | Names and levels, visits, chat, offers and market (partnerships → Phase 8) | Two players can visit and trade safely |
| 7. Daily engagement | Login streak, daily tasks, achievements and badges, in-game inbox, phone reminders (Kaan's choice, 16 Dec 2026) | A daily player has something to claim every day; every reward is server-booked |
| 8. Partnerships | Shares of a building (10 × 10 %), manager + up to 4 partners, split passive income, share listings and invitations, buyout (Kaan's choice, 16 Dec 2026) | Two players co-own a building, both get their share of every collect, and every share trade is atomic and audited |
| 9. Production & live ops | Analytics, moderation tools, remote push, store builds (Android + iOS), more districts | Store-ready build |

---

## Phase 1 — Detailed implementation plan

**Area:** bbox lat 41.0030–41.0130, lon 28.9660–28.9840 (≈ 1.5 km × 1.1 km: Sultanahmet, Hagia Sophia, Blue Mosque, Divanyolu, up to the Grand Bazaar's edge). About 24–30 chunks of 250 m.

Each step is a small, reviewable increment with its own tests. I stop and report after steps 1.1, 1.4, 1.6 and 1.8.

### 1.0 Repository and project skeleton: ✅ done
- Monorepo: `client/` (Godot), `tools/osm-pipeline/`, `docs/`, root docs, `.gitignore`, `.gitattributes` (LFS not needed yet).
- `project.godot` pinned to Godot 4.8.x, Mobile renderer, stretch mode for phones, input map actions.
- GUT addon, headless test command, GitHub Actions workflow running pipeline tests + GUT.
- **Done when:** project opens in the editor; `godot --headless` runs a trivial GUT test; CI green.
- **As built:** Godot 4.8.0 stable, GUT 9.7.1 (officially for 4.7.x, verified working on 4.8.0: 6/6 tests pass and a failing test exits non-zero), Mobile renderer, Jolt physics, sensor-landscape orientation, camera input actions (WASD/arrows pan, Q/E rotate, R/F tilt, +/- zoom, Home recentre). Android export preset moves to step 1.8.

### 1.1 OSM data pipeline: ✅ done
- `fetch` (Overpass, saves raw snapshot), `build` (normalise, project, simplify, heights, chunk, manifest, stats).
- Shared projection fixture `geo_fixtures.json`.
- **Tests:** projection, winding, Douglas–Peucker, height resolution, chunk assignment, output schema.
- **As built:** `tools/osm-pipeline` (fetch.ts, build.ts, src/*), 35 `node:test` tests incl. an end-to-end build of a hand-made fixture with a multipolygon mosque, a collinear vertex, a tiny shed and an out-of-bbox building. Roads are included (cut at chunk lines). CI runs the tests and fails if committed map data is stale. Snapshots are fetched by the `OSM snapshot` GitHub Actions workflow (the cloud dev environment cannot reach Overpass).
- **Checkpoint result (OSM base 2026-12-14):** 3,133 buildings, 948 roads, 42 chunks, 622 KiB chunk data, 304 KiB raw snapshot; densest chunk 286 buildings / 1,437 footprint vertices (well within budget); 0 self-intersecting; 59 dropped outside bbox, 7 too small. **Heights: 96 % default** (31 tagged height, 83 levels). **Categories: 91 % `other`** (plain `building=yes`). Both confirm risk R2: the skyline and categories need curation later.
- **Done when:** `node tools/osm-pipeline/build.ts` deterministically produces the region's chunk files from the committed raw snapshot; stats within budget. **Checkpoint: report building count, vertex totals, data size.**

### 1.2 Geo core in Godot: ✅ done
- `GeoProjection`, `ChunkCoord`, `PolygonUtils` (area, centroid, winding, point-in-polygon).
- **Tests:** same `geo_fixtures.json` as the pipeline; edge cases for negative coords and chunk borders.

### 1.3 Building mesh builder: ✅ done
- Extrude walls per edge (flat-shaded normals), roof caps via `Geometry2D.triangulate_polygon`, holes handled (walls on inner rings; roof via hole-bridging, else outer-only with a logged warning).
- Vertex colours by category; one shared material.
- Collision face array produced alongside.
- **Tests:** a square → 4 walls (8 tris) + roof (2 tris); L-shape; a footprint with a hole; normals point outward; degenerate input fails safely.

### 1.4 Chunk loading and streaming: ✅ done (checkpoint: render in docs, desktop perf on device pending)
- `FileChunkSource` (parse on worker thread), `MapChunk`, `ChunkStreamer` (load radius / unload radius with hysteresis), `MapManager` (≤ 1 attach per frame), `BuildingSpatialIndex`.
- Ground plane; debug overlay showing FPS, draw calls, resident chunks.
- **Tests:** streamer set computation; load→unload cycles leave object count stable; `building_at()` finds known ids.
- **Done when:** the whole PoC area renders on desktop with streaming active. **Checkpoint: screenshots + desktop perf numbers.**

### 1.5 Camera controller: ✅ done (portrait)
- Default view changed to orthographic isometric (45° yaw, 30° tilt). The static default rig already ships with the white-screen fix; 1.5 adds movement, zoom, rotation and gestures.
- `CameraState` (pure), `CameraController` (damping, bounds, `focus_on`), `DesktopCameraInput`, `TouchCameraInput` (pan, pinch, twist, tilt), tap/drag classifier.
- Touch is testable on desktop with "emulate touch from mouse" plus real device in 1.8.
- **Tests:** clamping, damping convergence independent of frame rate, zoom-to-point keeps the anchor fixed, classifier thresholds.

### 1.6 Building selection: ✅ done
- `SelectionService` (ray → physics hit → spatial index lookup), `SelectionHighlight`, EventBus signals, UI-click blocking.
- **Tests:** integration test ray-selects a fixture building; clicks on empty ground clear selection.
- **Checkpoint: short screen recording of select + focus on desktop.**
- **As built:** `TapClassifier` (pure; tap = under 14 px travel, under 450 ms, single finger) shared by touch and mouse, so drags and pinches never select. `SelectionService` raycasts the `map_buildings` layer, steps 10 cm inside the hit face and asks `MapManager.building_at()`; empty ground clears. `SelectionHighlight` draws a translucent gold shell (footprint grown 0.6 m, 0.6 m taller). Camera focus on the selected building moves to the step 1.7 panel's Focus button. 61/61 tests pass. Checkpoint evidence is an off-screen render instead of a recording (no desktop session here).

### 1.7 Property info panel: ✅ done
- `PropertyInfo`, `PropertySource` interface, `MapDerivedPropertySource` (read-only OSM-derived facts), `PropertyService`, `PropertyPanel` (bottom sheet, Focus and Close buttons). Ownership fields explicitly marked unavailable.
- Attribution label.
- **Tests:** `PropertyInfo` built correctly from a `BuildingRecord`; panel shows/hides on signals.
- **As built:** Turkish bottom sheet in the final-mockup style: title (name, else address, else category + map id), subtitle, three tiles (Yükseklik, Kat, Taban alanı), an ownership line saying the game server is not connected, a disabled "Satın al" button, "Odakla" (camera focus) and "✕" (clears selection). The OSM credit moves above the sheet and is repeated in the sheet footer. `MapInputBlockers` stops touches that start on the sheet from panning the map or selecting through it; mouse emulation from touch is back on so buttons work on phones, and the desktop camera ignores those emulated events. 71/71 tests pass.

### 1.8 Android build and on-device profiling: ✅ done on iPhone (Android not built)
- **Pulled forward (Kaan's request):** unsigned iOS `.ipa` built by GitHub Actions on every PR and on `main` (rolling `ios-latest` pre-release), installed via sideloading. See `docs/IOS_BUILDS.md`.
- Android export preset, debug keystore, install on Kaan's phone(s).
- Measure FPS, draw calls, memory, chunk-load hitches; tune touch thresholds; decide Mobile vs Compatibility renderer.
- **In progress:** a "Perf testi" button (top right) flies a fixed 30 s camera tour and shows FPS, 1% low, slowest frame, draw calls, on-screen triangles, resident chunks, chunk build/attach times and peak memory against §11, with "Kopyala" to paste the result into chat. Buildings and roads now share one mesh surface per chunk (draw calls 162 → 86 at full zoom-out). Measured on Kaan's iPhone (iPhone18,2, A19 Pro, Mobile renderer, build 2b85322) on 14 Dec 2026: every budget met, 120 FPS average, 109 FPS 1% low. Results in `docs/RENDERING_NOTES.md`. Renderer decision: stay on **Mobile**.
- **Checkpoint: perf table vs budgets in TECHNICAL_ARCHITECTURE §11.** iOS builds come from the macOS GitHub runner; signed TestFlight builds need a paid Apple Developer account.

### 1.9 Wrap-up: ✅ done (demo video pending, needs a phone recording)
- Update all docs to as-built; record known issues; demo video; Phase 2 architecture notes.
- **As built:** README, architecture (§1, §2, §6.1, §6.2, §6.5, §8, new §12 Phase 2 notes) and this file updated; known issues in `docs/KNOWN_ISSUES.md`.

### Phase 1 Definition of Done
| # | Item | Status |
|---|---|---|
| 1 | Clean Godot project with the documented structure; all tests green in CI | ✅ 79 GUT + 35 pipeline tests, CI green |
| 2 | Real OSM building footprints for the PoC area extruded into 3D, streamed by chunk | ✅ 3,133 buildings, 42 chunks |
| 3 | Isometric default camera with free pan/zoom/rotate/tilt, smooth, bounded, on touch and mouse/keyboard | ✅ portrait, orthographic; touch feel to confirm on device |
| 4 | Tap/click selects a building, highlights it, opens the info panel; Focus works | ✅ |
| 5 | Runs on at least one real device within the §11 budgets (or a documented gap with a plan) | ✅ iPhone18,2: all budgets met (120 FPS avg). Gap: only a high-end phone tested; no Android or low-end device yet. |
| 6 | No fake backend: ownership/economy fields clearly marked unavailable; backend API documented only | ✅ |
| 7 | Docs updated to as-built | ✅ |

### Rough effort
About 8–12 focused working sessions for steps 1.0–1.7, plus device testing time for 1.8, depending on how much polish the camera feel needs.

## What Kaan needs to provide for Phase 1
- Approval of this plan (and answers to anything you want changed).
- ~~A Git repository~~ done: `guudlab/kentora`.
- ~~Godot on the PC~~ not needed so far: builds and tests run on GitHub Actions.
- Perf testi result from the iPhone (step 1.8). An Android phone only if Android builds become a goal.

---

## Phase 2 — Detailed implementation plan (approved by Kaan 14 Dec 2026; look steps added the same day)

**Goal:** the whole Historical Peninsula (Fatih inside the land walls) streams and renders at 60 FPS on a mid-range phone, with a **colourful stylised low-poly look** (Kaan's reference, 14 Dec 2026: pastel facades, pitched and flat roofs with details, windows, awnings, trees, sidewalks, crosswalks, street props), landmarks, and the descriptive data Phase 3 needs. Architecture: `TECHNICAL_ARCHITECTURE.md` §13. No backend, prices or ownership in this phase.

One step per PR, each with code + tests + doc update. I stop and report after steps 2.1, 2.4, 2.6 and 2.11. Kaan tests each merged step from the `ios-latest` .ipa. The look steps (2.3, 2.4) come before the district scale-up, on the Sultanahmet region, because they change what the LOD and the data must carry.

### 2.0 Phase 2 plan
- This section and architecture §13; region definition for the peninsula.
- **Done when:** Kaan approves (or changes) the plan. ✅ approved 14 Dec 2026.

### 2.1 Binary chunk format v2 (§13.2)
- Pipeline `binary.ts` writer, client `BinaryChunkReader`, shared fixture tested on both sides; the PoC region switches to `.bin`.
- **Tests:** round-trip, quantisation error ≤ 5 mm, string table, holes, roads; old JSON reader removed.
- **Done when:** PoC renders identically from v2; size and load time measured against JSON. **Checkpoint: report size and load time.**
- **As built:** `src/binary.ts` (encode/decode) + `BinaryChunkReader`; shared fixture `test/fixtures/chunk_v2.{bin,json}`; 8 pipeline + 4 GUT tests. Chunk data 622 → 243 KiB; decode of all 42 chunks 38 → 28 ms in the container. Export filter includes `data/map/**/*.bin`.

### 2.2 Picking without physics (§13.3)
- `RayPrismPicker` in the spatial index; remove `ConcavePolygonShape3D` per chunk.
- **Tests:** ray vs prism cases (edges, holes, tall building in front of a short one); integration tap → same `building_id` as before.
- **Done when:** chunk attach ≤ 2 ms in the container measurement.
- **As built:** `RayPrismPicker`, `GridWalk`, `BuildingSpatialIndex.raycast`, `MapManager.raycast_building`; `MapChunk` has no collision; `SelectionService` uses no physics. 9 new GUT tests; selection integration tests pass unchanged. Max chunk attach 4.3–6.6 ms → 1.4–2.1 ms (container); one pick ≈ 0.065 ms.

### 2.3 Stylised buildings (§13.6.1)
- Pastel facade palette per building (id hash, by category), roof shapes from the footprint (gable/hip on near-rectangular small buildings, flat with parapet otherwise), cornice and ground-floor band, window/door pattern in the facade shader, shop awnings on retail ground floors, rooftop details (chimneys, AC boxes, water tanks, solar panels) as instanced meshes.
- **Tests:** roof-shape choice and generation (oriented box, ridge direction, vertex counts), wall UVs in metres, palette determinism, rooftop prop placement inside the footprint.
- **Done when:** the Sultanahmet region reads as colourful low-poly houses, not boxes, within the §11 budgets.
- **As built:** restrained palette from the final-game mockup (cream/sand facades, terracotta tiled roofs on most buildings, light flat roofs with parapets), small plain windows/cornice/shopfronts in `buildings.gdshader`, muted awnings on retail, chimneys on some tiled roofs; flat-roof props exist but are off for the minimal look. 74 k triangles for the region (was 48 k); worker build of the densest chunk 22–24 ms in the container (over the 8 ms budget, off the main thread; see architecture §13.6.1). 14 new GUT tests.

### 2.4 Streets, greenery and props (§13.6.2)
- Sidewalks with kerbs along roads, lane markings and crosswalks at intersections (road shader + pipeline intersection points), parks and squares, trees (OSM `natural=tree` + scatter in green areas), street lamps, benches, bus stops; props drawn with `MultiMesh`. Props from free CC0 kits (Kenney, Quaternius; Kaan's choice, §13.6.3).
- **Tests:** sidewalk/kerb mesh, intersection detection, crosswalk placement, prop scatter determinism and density limits.
- **Done when:** street level matches the reference style closely enough for Kaan. **Checkpoint: iPhone screenshots vs the reference.**
- **As built:** chunk schema 3 (building `form`, areas, points); pipeline fetches parks, gardens, cemeteries, squares, water, OSM trees, lamps, benches and crossings and computes the crossing angle/width; `StreetBuilder` (sidewalks, asphalt with edge and centre lines, footways, areas, zebra crossings); `PropPlacer` + `PropLibrary` with Kenney CC0 trees and lamps merged into the chunk mesh; building forms (mosque domes and minarets, church bell towers; architecture §13.5). **Needs a new snapshot:** the committed Sultanahmet snapshot predates the new query, so parks, trees and crossings appear only after Kaan runs the `OSM snapshot` workflow for `historical_peninsula_poc` and the rebuilt data is committed. 85 k triangles for the region without props; densest chunk build 21 ms in the container.

### 2.5 Far LOD tiles and zoom-driven streaming (§13.4)
- Pipeline builds `lod/<I>_<J>.bin` (1 km tiles, coloured prisms with simple roofs, no props); `ChunkStreamer` near radius follows zoom; far tiles fill the view; props only on near chunks; max zoom width ~6000 m.
- **Tests:** LOD simplification (hull ≤ 8 vertices, minimum area), streamer policy (near ≤ 25, tiles ≤ 40) at every zoom, near chunk hides its tile part.
- **Done when:** resident near chunks ≤ 25 at full zoom-out on the PoC region; budget §11 back to 25.
- **As built:** pipeline `lod.ts` (convex hull ≤ 8 corners, 25 m² minimum, 12 k triangles per tile, sub-chunk index per record), client `LodTileReader` + `LodMeshBuilder` + `lod_tiles.gdshader` hide mask, zoom-driven near radius 450–500 m (no near chunks above 2000 m), max zoom width 6000 m with a camera distance that follows zoom, far-view tap zooms in. Sultanahmet: 22 near chunks at the default zoom, 0 at full zoom-out (6 tiles, 29 k triangles). 9 new client tests, 6 pipeline tests.

### 2.6 Whole Historical Peninsula data (§13.1, §13.6 ground layers)
- Region file with mask; Overpass query adds coastline, water, green areas and trees; coastline → land polygon per chunk; sea plane.
- Kaan runs the `OSM snapshot` workflow for `historical_peninsula`.
- **Tests:** mask clipping, coastline stitching and closing, area chunking, budgets per chunk.
- **Done when:** the whole peninsula streams in the app. **Checkpoint: report building count, chunk count, data size, densest chunk.**
- **Part 1 done:** region file with the wall/shore mask, mask clipping in the pipeline (+1 test), Overpass timeout 600 s. **Waiting on Kaan:** run `OSM snapshot` for `historical_peninsula` (and again for `historical_peninsula_poc` to get parks, trees and crossings). Part 2: build, measure, switch the client default region, coastline/sea plane.
- **Part 3 (sea):** coastline → sea pieces as water areas in the pipeline (`coast.ts`, 6 tests + 1 pipeline test); snapshot workflow stops committing on a failed build. **Waiting on Kaan:** run `OSM snapshot` for `historical_peninsula` again so the coastline is in the data.
- **Part 3 measured** (Kaan's snapshot 14 Dec, after Overpass retries in PRs 32/33): 222 sea pieces, 471 chunks, 2.7 MB.
- **Part 4 (context districts, §13.11, Kaan's request):** the districts around the peninsula are shown greyed, darker and not selectable instead of empty ground: light context snapshot (`fetch.ts --context`, fetched by the workflow), `src/context.ts` (8 tests), context tiles in `MapManager` with a dimmed shared material, ground dimmed outside the region mask, off on the low tier (5 client tests). Context snapshot taken by Kaan (14 Dec): 34 context tiles of 2 km, 136 k triangles; sea keeps its colour across the edge. Full zoom-out is 112 draw calls / 429 k triangles in the container (over §13.10, to be checked on the iPhone in 2.11). The camera now stops at the edge of the drawn map (Kaan's request): max zoom-out ~2.2 km wide on a portrait phone, 73 draw calls.
- **Part 2 done:** snapshot taken by Kaan; 30 911 buildings, 319 chunks, 2.3 MB, 28 far tiles (292 k triangles at full zoom-out); client default region switched; fixes for the land walls (oversize building broke the build) and for lost crossing/lamp tags. Open: near triangles at the default zoom rose to ~200 k with park trees (watch on the iPhone).

### 2.7 Landmark overrides (§13.5)
- `landmarks.json` with procedural descriptions; `LandmarkMeshBuilder`; landmark flag in the data; panel shows "Simge yapı · satılık değil".
- **Tests:** dome/minaret mesh generation (vertex counts, bounds), override lookup by id, missing-id warning.
- **Done when:** Ayasofya, Sultanahmet Camii and Süleymaniye are recognisable from the default camera.
- **As built:** `tools/osm-pipeline/landmarks.json` (10 entries: Ayasofya, Sultanahmet, Süleymaniye, Yeni Cami, Beyazıt, Fatih, Şehzadebaşı, Rüstem Paşa, Küçük Ayasofya, Beyazıt Kulesi; all 10 found in the peninsula snapshot, 2 in the PoC) → chunk schema 4 carries a compact landmark spec string per building (`hall=…;dome=r,top;half=n;min=count,height`). No separate `LandmarkMeshBuilder`: `FormBuilder` reads the spec through `LandmarkSpec` (real dome radius and height, 2 or 4 half domes, given minaret count and height; minarets stand free at the corners when the footprint is irregular, as on Ayasofya). Panel shows "Simge yapı · satılık değil". Street lamps (Kenney City Kit Roads) removed in the same PR at Kaan's request.

### 2.8 Quality tiers (§13.7)
- `QualitySettings`, tier auto-pick, small settings sheet; Perf testi reports the tier. Props and rooftop details are the first things the low tier drops.
- **Tests:** tier → settings mapping, auto-pick thresholds.
- **As built:** `QualitySettings` + `QualityManager` + "Grafik" sheet (Otomatik/Düşük/Orta/Yüksek), auto-pick from measured CPU/GPU frame cost on first launch, saved in `user://settings.cfg`; low drops trees, rooftop details, awnings, windows, shadow casters and MSAA and caps the near radius at 400 m (container: 112 k → 41 k triangles, 60 → 27 draw calls). Perf testi shows the tier. 9 new tests. Needs a check on a real phone (the auto thresholds are first guesses).

### 2.9 Descriptive property data (§13.8)
- Pipeline: `use`, `frontage`, `landmark_dist`, `eligible`; panel shows use and "satışa uygun / değil" as descriptive info only.
- **Tests:** frontage and distance math, eligibility rules from GDD §3.
- **As built:** chunk schema 5 with `use`, `fr`, `ld`, `el`; panel shows use, frontage, distance to the nearest landmark and a descriptive sale line (buy stays disabled). 97.5 % of the peninsula is eligible by type alone (mostly `building=yes`): the < 50 % purchasable share needs server-side curation in Phase 3. 8 pipeline + 3 client tests.

### 2.10 Better heights and categories (§13.9)
- Research spike: Overture, İBB open data, manual curation; licence check against ODbL. Output: a short recommendation in `docs/`.
- **Done when:** Kaan picks a source (or none); an import, if any, is its own PR.
- **As built:** `docs/HEIGHT_SOURCES.md`: recommends OSM POI nodes for categories first, then İBB neighbourhood floor distributions for default heights, manual curation for visible buildings, and an Overture spike later. **Kaan picked OSM POIs + İBB floor distribution (14 Dec).** Built: the Overpass query adds shop/office/hotel/café nodes and admin_level 8–10 boundaries; a plain `building=yes` holding such a node takes its category; buildings without height/levels in categories residential/commercial/office/retail/hotel/other (≥ 40 m²) draw their floor count from their mahalle's İBB 1–4 / 5–9 / 10–19 floor counts (Fatih, 57 neighbourhoods, `tools/osm-pipeline/data/`); "İBB Açık Veri" is added to the on-screen credit when used. Measured on Kaan's snapshot (14 Dec): 4 460 buildings recategorised from POIs, **26 803 heights from İBB** (57 of 57 Fatih neighbourhoods), 53 from OSM height, 188 from levels, 3 867 defaults.

### 2.11 Device performance pass and wrap-up
- Perf testi over the whole peninsula on Kaan's iPhone (all three tiers); tune; docs to as-built; known issues.
- **Checkpoint: Phase 2 go/no-go review.**
- **Done in the container (14 Dec):** docs to as-built (§13.1, §13.11, ROADMAP), `docs/KNOWN_ISSUES.md` extended for Phase 2. **Waiting on Kaan:** Perf testi on the iPhone from the `ios-latest` build (Grafik: Yüksek, then Düşük; also one full zoom-out). Tuning follows only if a number misses §13.10; it can run alongside Phase 3.

### Phase 2 Definition of Done
| # | Item |
|---|---|
| 1 | Whole Historical Peninsula streams without hitches on a real phone |
| 2 | 60 FPS on medium tier, ≥ 30 FPS on low tier, within the §13.10 budgets |
| 3 | Binary chunks + far LOD in use; no collision shapes |
| 4 | Stylised low-poly look: coloured facades, roof shapes, windows, sidewalks, crosswalks, trees and props, plus water and green areas |
| 5 | Main landmarks are recognisable and marked not for sale |
| 6 | Descriptive property fields exported for the Phase 3 import; no prices or ownership on the client |
| 7 | All tests green in CI; docs updated to as-built |

**Status (14 Dec):** 1, 2, 5, 6, 7 met (live import, RLS lock-down test in CI, secrets only in GitHub, CI green). 3 and 4 work in tests and against the live API; they close with Kaan's iPhone test of `ios-latest`.

### What Kaan needs to provide for Phase 2
- Approval of this plan (or changes).
- Start the `OSM snapshot` workflow for `historical_peninsula` when step 2.6 asks.
- iPhone screenshots and Perf testi results at the checkpoints.

---

## Phase 3 — Detailed implementation plan (approved by Kaan 14 Dec 2026, PR 36; hosting: Supabase only)

**Goal:** the client shows **real server data** for properties, players can sign in, and the server (not the client, not the map files) decides which buildings are purchasable. Architecture: `TECHNICAL_ARCHITECTURE.md` §14. **Read-only:** no purchases, prices, wallets or client writes (Phase 4).

One step per PR, each with code + tests + doc update. I stop and report after steps 3.5 (curation numbers), 3.7 (deployed) and 3.10. Steps 3.1–3.6 need nothing from Kaan except this approval; 3.7 needs the Supabase project (§14.10).

### 3.0 Phase 3 plan
- This section and architecture §14.
- **Done when:** Kaan approves (or changes) the plan, the hosting choice and the `postgres` dependency. ✅ approved 14 Dec 2026 (PR 36 merged; Kaan chose "Supabase only").

### 3.1 Server skeleton: ✅ done
- `server/` layout (§14.2), web-standard router, `/v1/health`, Node entry, Deno entry, JWT verification with JWKS + WebCrypto.
- CI job `server-tests` (Node 24, node:test).
- **Tests:** router, JSON errors, JWT verify cases with a generated key pair.
- **As built:** `server/src/http/router.ts` (literal + `:param` segments, strips the `/api` and `/functions/v1/api` prefixes Supabase leaves, 404/405, HEAD, `HttpError` → JSON error, unexpected errors → 500 without details), `src/auth/jwt.ts` (ES256/RS256 only, `none`/HMAC refused; exp/nbf with 30 s leeway, issuer, audience, subject; `JwksKeyResolver` caches 10 min and refetches on an unknown `kid` at most once a minute), `src/app.ts` (`createApp`, `requirePlayer`; `GET /v1/health` → `{ok, version, snapshot: null}`), `src/config.ts`, Node entry `dev.ts`, Deno entry `supabase/functions/api/index.ts` + its `deno.json`, `supabase/config.toml` (gateway JWT check off; we verify). No npm dependencies yet (`postgres` arrives with the database in 3.2). CI job `server-tests`: node:test on Node 24, then `deno check` of the Edge entry and the same tests on Deno. 15 tests, green on Node 22/24 and Deno 2.

### 3.2 Database schema: ✅ done
- Migrations for `map.*` and `game.*` (§14.3), PostGIS, indexes, RLS enabled with no policies, Data API exposure off for both schemas, API role grants.
- CI: `postgis/postgis` service container, migrations applied from scratch.
- **Tests:** migrations apply cleanly; `anon`/`authenticated` cannot read or write any table.
- **As built:** `server/supabase/migrations/20261214120000_phase3_schema.sql`: PostGIS in `extensions`, `map.snapshots` (one current per region, content hash), `map.mahalleler`, `map.buildings` (GiST on geometry, index per chunk and mahalle), `game.properties`, `game.property_buildings`, `game.zones` (share check < 0.5), `game.curation_runs`, `game.property_curation`, `game.curation_overrides`, `game.players` (FK to `auth.users`). RLS on every table; all privileges revoked from `public`/`anon`/`authenticated` (schemas, tables, sequences, defaults). Role `icitylive_api` (no login): select on both schemas through `api_read` policies, insert + update of `last_seen_at` on `game.players` only; the API runs each request in a transaction with `set local role icitylive_api` (`src/db/client.ts`, `asApi`). Driver `postgres` 4.3.0 (zero dependencies, pinned; Deno via `npm:` in the function's `deno.json`). Tests run against a real PostGIS (`test/db/pg.ts` makes a fresh database per file; `test/db/supabase_base.sql` is a test-only stand-in for Supabase's built-in roles and `auth.users`); CI has a `postgis/postgis:17-3.5` service. 5 integration tests (20 in total).

### 3.3 Building export and import: ✅ done
- Pipeline `--export-buildings` (WGS84 ndjson, same ids and facts as chunks); `server/import.ts` loads snapshot, buildings and mahalleler; idempotent.
- **Tests:** export format and id parity with chunks (pipeline); import of a fixture into PostGIS, re-import is a no-op (server).
- **As built:** pipeline `src/export.ts` (pure) + `node build.ts --region <id> --export-buildings` → `out/<id>.buildings.ndjson.gz` (gitignored): header, 118 mahalle outlines (OSM admin_level 8, key = `normName`), one line per building with WGS84 polygon (7 decimals), centroid, area, category, use, frontage, landmark distance, height, eligibility, mahalle and chunk. Peninsula: 30 911 buildings, only 3 outside every mahalle, 1.7 MB. Server `src/import/parse.ts` (strict validation with line numbers, SHA-256 content hash) and `src/import/load.ts` (one transaction, batches of 1000 through `jsonb_to_recordset` + `ST_GeomFromGeoJSON`, new snapshot becomes current, same content → no-op), CLI `server/import.ts`. Whole peninsula into a local PostGIS: 0.9 s, 12 MB, 0 invalid geometries; re-import 58 ms. 3 pipeline + 4 server tests (the server integration test builds its fixture with the real pipeline code, so ids match the chunks).

### 3.4 Stable property ids: ✅ done
- `property_id` creation and the re-import matching rules (§14.5); retired properties kept; import report.
- **Tests:** synthetic unchanged / redrawn-with-new-id / split / merge / demolished / new cases, pure and against PostGIS.
- **As built:** `server/src/identity/match.ts` (pure rules of §14.5; a same-spot replacement with low IoU retires as `demolished`) and `apply.ts` (runs in the import transaction: previous links + PostGIS overlaps → links, new properties with server-made UUIDs, retirements; identical footprints skip the geometry maths; idempotent). **Every building gets a property** (not only eligible ones), so the API can answer for any tapped building; curation decides the listing. Import statistics are refreshed (`analyze`) before matching. Whole peninsula locally: first import 2.2 s (30 911 new properties), re-import of a new snapshot 3.4 s (30 911 kept by id). 11 pure + 1 PostGIS test.

### 3.5 Curation: ✅ done (checkpoint: numbers and map sent to Kaan)
- Zones (first zone "Sultanahmet", the rest closed), exclusion rules, per-mahalle scoring and `target_share` (35 % proposed), `overrides.csv`, per-mahalle report.
- **Tests:** scoring, selection is deterministic and hits the share, landmarks never for sale, overrides win.
- **Checkpoint:** I report the numbers (how many for sale, where) with a map screenshot of the picked buildings, before the API exposes them.
- **As built:** `server/src/curation/rules.ts` (pure: overrides → landmark → zone → type/size → per-mahalle ranking; `score` = frontage up to 0.5, landmark 30–300 m up to 0.25, footprint 80–1 500 m² 0.2, FNV-1a jitter up to 0.25), `apply.ts` (syncs `game.zones` and `game.curation_overrides` from `server/curation/zones.json` and `overrides.csv`, writes a `curation_runs` row with per-mahalle report and replaces the region's `property_curation`; skips when the same rules already ran on the same snapshot), run by `import.ts` after identity. First zone `sultanahmet` = 10 mahalleler (SULTANAHMET, ALEMDAR, BİNBİRDİREK, CANKURTARAN, KÜÇÜKAYASOFYA, MOLLAFENARİ, EMİNSİNAN, MİMARHAYRETTİN, ŞEHSUVARBEY, TAYAHATUN), open, 35 %. Peninsula result: **1 172 for sale** of 3 363 buildings in the zone (34.7–35.0 % per mahalle), 763 landmarks, 2 037 not for sale, 26 939 in closed zones. Map: project file `kentora/previews/step35_curation_sultanahmet.png`. Landmark grounds (Kaan's choice, 14 Dec): the Overpass query now also fetches palace/castle/monastery/archaeological-site/fort, museum/zoo, place-of-worship/school/university/college/hospital/kindergarten and religious/education/military-landuse **areas** (`tools/osm-pipeline/src/sites.ts`, areas over 1.5 km² ignored); a building whose centroid is inside one becomes `use = landmark` (stat `in_site`), so it is never for sale. The committed snapshot predates the query change (5 buildings affected); the next `OSM snapshot` run brings the full outlines. 10 pure + 1 PostGIS test.

### 3.6 Read-only API: ✅ done
- `/v1/me`, `/v1/zones`, `/v1/regions/{region}/chunks/{i}_{j}`, `/v1/properties/{id}` (§14.7), ETags.
- **Tests:** each endpoint through the Node entry against the CI PostGIS: auth required, 404s, shapes, `owner`/`price` null.
- **As built:** `server/src/db/queries.ts` (every query as `icitylive_api`) + routes in `src/app.ts`. `/v1/health` (public) now also reports `db` and the current snapshot per region. `/v1/me` upserts `game.players` (`last_seen_at` only on repeat). Chunk overlay ETag = `"<snapshot>-<curation run>-<i>_<j>"`, `If-None-Match` → 304, `private, max-age=60`. Malformed ids → 404 before any query; database errors → 503 `db_unavailable` (logged, no details to the client). The Edge Function uses the platform's `SUPABASE_DB_URL` with a pool of 1. 7 new tests (1 without and 6 with PostGIS).

### 3.7 Deploy to Supabase: ✅ done (live 14 Dec 2026)
- Workflows: `Backend deploy` (on push to main touching `server/`: migrations with the Supabase CLI, deploy the `api` function, smoke test `/v1/health`) and `Backend import` (manual: export + import + curation for a region).
- **Needs Kaan:** the Supabase project and the secrets/variables in §14.10.
- **Checkpoint:** Kaan runs `Backend import` once; I check the live numbers and the health endpoint.
- **Pulled forward (14 Dec, with 3.3/3.4)** to test Kaan's secrets early: `.github/workflows/backend-deploy.yml` (push to main touching `server/` or manual: `supabase db push --db-url` over the IPv4 session pooler, `supabase functions deploy api --use-api`, smoke test of `/v1/health`) and `backend-import.yml` (manual, region input: build export → `node import.ts`). `connect()` turns TLS on for Supabase hosts. Curation (3.5) and the endpoints (3.6) deploy through the same workflow when they land.
- **As built (14 Dec):** project `icitylive` in Frankfurt (eu-central-1, free plan; a first project in Tokyo was deleted). The CLI now asks for confirmation, so both `db push --remote` and `functions deploy --remote` run with `--yes` (PRs 40, 41). The smoke test calls `https://<SUPABASE_PROJECT_REF>.supabase.co` and warns when the `SUPABASE_URL` variable (written into the app) points elsewhere (PR 43); `SUPABASE_URL` must be the full `https://…supabase.co` address. The token must be allowed to deploy Edge Functions on this project. Live numbers after `Backend import`: snapshot 1 with 30 911 buildings and 118 mahalleler (21 s); curation run 1: **1 172 for sale**, 1 054 landmarks (grounds included), 1 984 not for sale, 26 701 in closed zones; every Sultanahmet mahalle 34.7–35.0 %. `/v1/health` → `ok`, `db: true`.

### 3.8 Client sign-in: ✅ done (PR 42)
- `AuthService` (anonymous sign-in, token refresh, saved session), `ApiClient`, "Hesap" sheet with email + code linking; CI writes `SUPABASE_URL` + publishable key into the build.
- **Tests:** token expiry/refresh timing, response parsing, behaviour when not configured.
- **As built (14 Dec):** `src/net/` (`BackendConfig`, `HttpTransport` node with one `HTTPRequest` per call, `AuthSession`, `AuthService`, `ApiClient`), `src/ui/account_sheet.gd` ("Hesap" button under "Grafik", created by `main.gd` only when configured). Email linking uses `PUT /auth/v1/user` + `POST /verify` (type `email_change`). A revoked anonymous session starts a new guest; offline keeps the saved one. `ios-build.yml` writes `client/backend.json` (gitignored) from the repository variables. Tests: `test_backend_client.gd`, `test_account_sheet.gd` with `MockHttpTransport`.

### 3.9 Server data in the property panel: ✅ done (PR 42)
- `BackendPropertySource`: chunk overlays on chunk load, `PropertyInfo` on tap, panel shows the server listing and zone; offline/not configured → today's map-derived panel. Buy stays disabled.
- **Tests:** overlay mapping, fallback, panel lines for each listing.
- **As built (14 Dec):** `BackendPropertyLookup` (not a second `PropertySource`): `PropertyService` emits the map-derived info at once with "yükleniyor", then again with the server's listing, zone and mahalle. Overlays are cached per chunk by ETag and fetched on the first tap in that chunk, not on chunk load, so streaming makes no requests. Offline/unknown → the Phase 2 lines. Tests: `test_backend_property_lookup.gd`.

### 3.10 Optional: for-sale marker on the map, and wrap-up
- If Kaan wants it: a subtle tint or pin on `for_sale` buildings, driven by the overlay (not baked into chunks), only after Phase 2's rendering PRs have merged.
- Docs to as-built, `docs/KNOWN_ISSUES.md` Phase 3, iPhone test from `ios-latest`.
- **Done (14 Dec):** docs as built, KNOWN_ISSUES Phase 3, OTP email through custom SMTP with a branded template (PR 44). For-sale marker (Kaan chose a marker, then gave the design, 14 Dec): `src/property/for_sale_markers.gd` draws a yellow outline (ground ring, wall-top ring, corners; unshaded ribbons) around each for-sale building, one mesh per resident chunk with for-sale buildings (one extra draw call there, no shadows), and yellow "Satılık" tags over up to 4 for-sale buildings near the screen centre when the view is under 650 m wide, from the chunk overlay (`BackendPropertyLookup.for_sale_ids`, ETag-cached); overlays are now fetched when a chunk loads. Offline → no tint. Preview: project file `kentora/previews/step310_for_sale_outline.png` (sample selection, not live data). **Waiting on Kaan:** the iPhone test (outline and tags, panel listing, Hesap email code).
- **Checkpoint: Phase 3 go/no-go review.**

### Phase 3 Definition of Done
| # | Item |
|---|---|
| 1 | The peninsula's buildings are in PostGIS with stable `property_id`s that survive a re-import |
| 2 | Purchasable share decided on the server: first zone open, < 50 % for sale, landmarks never |
| 3 | Anonymous sign-in works on the iPhone; an account can be kept by linking an email |
| 4 | The property panel shows server data (listing, zone, property id); offline still works |
| 5 | No client write path for ownership or money; RLS lock-down tested |
| 6 | No secrets in the repo; deploy and import run from GitHub Actions |
| 7 | All tests green in CI; docs updated to as-built |

### What Kaan needs to provide for Phase 3
- Approval of this plan, the hosting choice (§14.1) and the `postgres` dependency.
- From step 3.7: the Supabase project, secrets and variables (architecture §14.10).
- Decisions that can wait until Phase 4 but shape it: price formula and currency (GDD §8).

---

## Phase 4 — Detailed implementation plan (approved by Kaan 14 Dec 2026, PR 46)

**Goal:** buy a building with Akçe, own it alone, earn income while the app is closed (8 h cap) and collect it with "Topla". Server-authoritative, atomic, idempotent, double-entry ledger. Architecture: `TECHNICAL_ARCHITECTURE.md` §15. No businesses, trading, selling back, premium currency or real money (Phases 5–7).

One step per PR, each with code + tests + doc update. I stop and report after steps 4.1 (price distribution), 4.4 (live purchase on the real project) and 4.8. Steps 4.1–4.4 need nothing from Kaan except this approval; deploys run through the existing `Backend deploy` workflow.

### 4.0 Phase 4 plan
- This section, architecture §15, GDD §8 proposals.
- **Done when:** Kaan approves (or changes) the plan and the economy numbers: one currency Akçe, 50 000 starting grant, 100 Akçe/m² with frontage and landmark factors, 0.5 %/h income, 8 h cap, 20 properties per player. ✅ approved 14 Dec 2026 (PR 46 merged, numbers unchanged).

### 4.1 Economy config and formulas
- `server/economy/config.json` (versioned), `server/src/economy/price.ts`, `income.ts` (pure, integer maths); `zones.json` gains `price_factor`.
- **Tests:** formula examples from §15.2/§15.3, clamps, rounding, config validation.
- **Checkpoint:** price and income distribution for the 1 172 for-sale Sultanahmet buildings (min/median/max, per mahalle), so Kaan can adjust numbers before anything is stored.
- **As built:** `server/economy/config.json` (economy_version 1), `src/economy/config.ts` (`validateEconomy`), `price.ts` (`listPrice`, `incomePerHour`, `pendingIncome`, `fullAt`; prices rounded to 3 significant digits), `report.ts` + CLI `server/economy_report.ts` (runs the same curation on a pipeline export, no database). `zones.json` has `price_factor` (Sultanahmet 1.0). 9 tests. **Distribution (peninsula snapshot 14 Dec, 1 172 for sale):** price min 5 950, p25 14 500, median 21 600, p75 37 400, p90 62 700, max 333 000 Akçe (total 39.0 M); income median 102 Akçe/h (24–1 938); payback 166–254 h (7–10.5 days); **1 001 of 1 172 cost ≤ 50 000**, so the grant buys one median building and leaves room for a second. Medians per mahalle 18 200 (Küçükayasofya) – 35 300 (Alemdar).

### 4.2 Wallet, ledger and ownership schema
- Migration with the tables and write functions of §15.4/§15.5 (`grant_starting`, `purchase`, `collect`), the zero-sum constraint trigger, grants (API role: execute only), rate counters.
- **Tests (PostGIS):** every case in §15.8, including concurrent buyers, concurrent identical keys and concurrent collects; ledger and wallet invariants; RLS and grant lock-down.
- **As built:** migration `20261214150000_phase4_economy.sql`: `game.economy_versions` (copy of the config the functions read), `property_prices`, `wallets`, `ledger_tx`, `ledger_postings` (deferred zero-sum constraint trigger; ledger and `ownership_events` append-only by trigger), `ownership` (PK `property_id`), `ownership_events`, `rate_counters`; functions `game.grant_starting`, `game.purchase`, `game.collect` (`security definer`, `search_path = ''`, return `{ok, error?, …}`), the only ones `icitylive_api` may execute; it can read the new tables but not write them. Each write locks the player's wallet row first, so one player's requests run in order and a repeated key replays the stored result. Collect pays whole Akçe and moves `last_collected_at` only on properties that earned ≥ 1. 9 PostGIS tests (`test/db/economy.test.ts`): grant once (also concurrently), purchase happy path + replay + key conflict, every error code, two concurrent buyers → one owner and one charge, same key twice at once → one charge, concurrent collects at the cap → paid once, limit and rate limit, zero-sum and wallet = postings, unbalanced/updated ledger refused, API role and anon/authenticated cannot write.

### 4.3 Prices in curation
- Curation run writes `game.property_prices`; owned properties keep `owned`; re-import flags retired owned properties for review.
- **Tests:** prices written per run, owned listing survives a re-run and a re-import, review list.
- **As built:** `curateRegion(…, economy)` (import passes `economy/config.json`): stores the config in `game.economy_versions` (a changed file with the same `economy_version` is refused), writes `game.property_prices` for every `for_sale` property of the run (zone `price_factor`, category from `map.buildings`), and the config is part of the rules hash, so a config change re-runs curation on the next `Backend import`. `curate(…, owned)`: owned properties stay `for_sale` with reason `owned` whatever the rules say and use up their mahalle's share first. Owned properties retired by a re-import get one `retired_review` event (import prints a warning). `RULES_VERSION` 2. 1 unit + 1 PostGIS test.

### 4.4 Economy API
- `/v1/me` (+ grant), `/v1/me/wallet`, `/v1/me/properties`, `POST …/purchase`, `POST /v1/me/collect`; `PropertyInfo.price/income/owner`; overlay `owned` + ETag; error mapping.
- **Tests:** each endpoint through the Node entry against PostGIS, including retries with the same key.
- **Checkpoint:** deployed; a scripted purchase + collect on a test account against the live project, ledger check clean.
- **As built:** `src/db/economy.ts` (`ensurePlayer` = player row + `game.grant_starting`, `wallet`, `ownedProperties`, `purchase`, `collect`; function error codes → `HttpError` with details) and routes in `src/app.ts`; new error codes in `responses.ts` (400 `bad_request`, 402 `insufficient_funds`, 409 `price_changed`/`already_owned`/`not_for_sale`/`limit_reached`/`idempotency_conflict`, 429 `rate_limited`, 503 `economy_unavailable`), error bodies carry details (`price`, `balance`, `limit`). Idempotency keys: 8–100 chars of `[A-Za-z0-9_-]`. `/v1/me` (also the top bar's heartbeat) now opens the wallet and returns `wallet.balance`; `/v1/me/wallet` also returns `server_time` so the client can tick pending income without trusting its own clock. Overlay ETag = `"<snapshot>-<run>-<owned count>.<latest purchase>-<i>_<j>"`. 7 API tests against PostGIS (`test/db/economy_api.test.ts`).

### 4.5 Wallet in the client
- `WalletService`, HUD top bar with Akçe balance and "Topla" (pending, "Dolu"), refresh on launch/resume/after writes.
- **Tests:** parsing, local tick, refresh triggers, offline state.
- **As built:** `src/economy/wallet_state.gd` (pure: parse, `pending_at` ticks from the server's numbers and the local monotonic clock, never above the total cap; `is_full`), `wallet_service.gd` (refresh on start, every 60 s and on resume; `collect()` keeps its idempotency key when the request never reached the server; `apply_balance` for purchases), `ApiClient.post_json` + `new_idempotency_key`. The top bar from PR 50 shows the server balance in its Akçe pill ("—" offline; Lale stays "—") and a green **"Topla +n"** button under it when the player owns buildings ("Dolu +n" when every store is full). 6 GUT tests; client suite 194/194.

### 4.6 Buying in the panel
- Price and income lines, enabled "Satın al", confirm sheet, error messages, owner lines; idempotency key kept across retries.
- **Tests:** panel state per listing/owner, each error, retry reuses the key.
- **As built:** `PropertyInfo` reads `price`, `income_per_hour`, `owner` (`can_buy`, `price_line`: "Fiyat 21.600 Akçe · saatte 102 Akçe" / "Saatte 102 Akçe kazandırıyor", sale line "Sahibi: Sen" / "Sahibi: bir oyuncu"); `PurchaseService` (POST with `expected_price` + key, key kept per property while the answer never arrived, Turkish message per error code); panel: price line, "Satın al" → "Onayla"/"Vazgeç" → "Satın alınıyor…" → "Senin", server message under it, wallet balance updated from the answer, the chunk overlay cache dropped so the next tap sees the owner. 5 GUT tests; client suite 199/199.

### 4.7 "Mülklerim" and owned markers
- Owned-properties sheet with income and "Odakla"; map markers for mine vs others' next to the for-sale tint.
- **Tests:** list mapping, marker sets update after a purchase.
- **As built:** `BackendPropertyLookup.marker_sets` / `sets_of` split each chunk overlay into for-sale, mine and others; `ForSaleMarkers.build_marker_mesh` draws one surface per colour present (yellow for sale, green mine, slate others; still one mesh per chunk), `refresh_chunk` after the panel's `bought` signal. `OwnedPropertiesSheet` ("Mülklerim", first entry of the top bar's settings card): server list with hourly and piled-up income, "Odakla" flies to the building (or its chunk when not loaded) through `EventBus.camera_focus_requested`. 4 GUT tests; client suite 203/203.

### 4.8 Wrap-up
- Docs to as-built, `docs/KNOWN_ISSUES.md` Phase 4, ledger check script for admins, iPhone test from `ios-latest` (buy, close the app, come back, Topla).
- **Checkpoint: Phase 4 go/no-go review.**
- **Done in the container (14 Dec):** `server/src/economy/check.ts` + CLI `server/ledger_check.ts` (zero-sum, wallet = postings, ownership has its purchase, limit, retired owned; exit 1 on a problem; 1 PostGIS test), `docs/KNOWN_ISSUES.md` Phase 4, docs to as-built. `Backend import` ran on 14 Dec after PR 51, so the live project has prices. **Waiting on Kaan:** the iPhone test from `ios-latest` (buy, close the app, come back, Topla, Mülklerim).

### Phase 4 Definition of Done
| # | Item |
|---|---|
| 1 | A player buys a for-sale building on the iPhone; it is theirs alone and shows as theirs on the map |
| 2 | Purchases are atomic and idempotent: concurrent buyers and retried requests tested, never a double charge or two owners |
| 3 | Every Akçe movement is a zero-sum ledger transaction; wallets equal their ledger sums |
| 4 | Offline income accrues by server time up to the cap and "Topla" collects it once |
| 5 | No client write path except the documented endpoints; the API role cannot write money tables directly; RLS lock-down tested |
| 6 | Economy numbers live in config, not code |
| 7 | All tests green in CI; docs updated to as-built |

### What Kaan needs to provide for Phase 4
- Approval of this plan and the economy numbers in 4.0 (or the numbers you want instead).
- An iPhone test at the end (4.8). Nothing new on Supabase: the existing project, secrets and workflows are enough.

### UI/UX pass (14 Dec 2026, Kaan's request, between Phase 4 and 5)
- Responsive top bar (long mahalle names end in "…", buttons stay on screen), safe areas, shared design tokens and theme (`UiTheme`), press/pop/slide motion with haptics (`UiFx`), modal cards with a scrim, bottom tab bar with Hugeicons (Harita, Mülklerim, Profil, Ayarlar), iCityLive boot splash and a branded loading screen with real progress. Architecture §16.
- **Checkpoint:** Kaan's iPhone look-and-feel check from `ios-latest`.

---

## Phase 5 — Detailed implementation plan (approved by Kaan 14 Dec 2026, PR 56)

**Goal:** the playable core loop end to end: buy → open a business → collect → play a short event → upgrade and level up → buy more, with the business screen of the final mockup ("Sur Kahvesi"). Architecture: `TECHNICAL_ARCHITECTURE.md` §17. Server-authoritative as in Phase 4. No visits, offers, market, chat, player levels or real money (Phase 6–7).

One step per PR, each with code + tests + doc update. I stop and report after 5.1 (numbers), 5.4 (live on the real project) and 5.9. Nothing new is needed from Kaan on Supabase; deploys and the import run through the existing workflows.

### 5.0 Phase 5 plan
- This section, architecture §17, GDD §5/§8.
- **Done when:** Kaan approves (or changes) the plan and the proposed numbers: 6 business types, open cost 10 % of the price paid, levels 1–5 (×1.0 → ×2.3 income, +1 h cap each), 3 upgrades per type, events every 60–180 min paying 1 h of income (max 8 a day), map income bubbles with per-building collect. ✅ approved 14 Dec 2026 (PR 56 merged).

### 5.1 Business catalog and formulas
- `server/economy/businesses.json` (economy_version 2), `src/economy/business.ts` (validate, income, cap, costs, name rules), `economy_report.ts` extended: payback per type/level/upgrade and faucet vs sink per day for a typical player.
- **Tests:** formula examples, clamps, catalog validation, name rules.
- **Checkpoint:** numbers to Kaan before anything is stored.
- **As built:** `server/economy/businesses.json` (economy_version 2; `economy/config.json` moves to 2 when 5.2 stores both), `src/economy/business.ts` (`validateCatalog`, `allowedTypes`, `openCost`/`levelCost`/`upgradeCost`, `businessIncome`, `capHours`, `eventReward`, `eventTiming`, `cleanBusinessName`, `defaultBusinessName`), `report.ts` gains `businessReport` (payback of every action over the for-sale set) and `simulatePlayer` (a player who spends on the fastest payback each session), printed by `economy_report.ts`. 10 tests. **Findings on the 1 172 for-sale Sultanahmet buildings:** every one allows at least one type (kafe/lokanta 995, pansiyon 810, hediyelik 347, ofis 336, butik otel 26). With the plan's level costs (15/25/40/60 % of the price), levelling paid back faster than buying another building (81–300 h vs 166–254 h), so the simulated player maxed their first building to level 5 within the first minute. **Tuned, chosen by Kaan at the checkpoint (14 Dec):** level costs 40/70/100/150 % and event reward 2 h of income: a regular player (3 sessions, 4 events a day) owns 2 buildings on day 1, 4 on day 7, 13 on day 14 and 20 maxed buildings around day 30; events are about 3–5 % of earnings. After the 20-building limit money piles up with nothing to spend on (Phase 6 market/trading is the next sink; noted in §17.9).

### 5.2 Business schema and write functions
- Migration: ownership columns, `game.businesses`, `game.business_upgrades`, new ledger kinds and accounts, `open_business`, `buy_upgrade` (incl. level), settle-on-change, `collect(…, property)`.
- **Tests (PostGIS):** every case in §17.8 except events.
- **As built:** migration `20261214170000_phase5_businesses.sql`: `ownership.base_income_per_hour` (backfilled; a trigger fills it on purchase) and `cap_hours`; `game.businesses`, `game.business_upgrades`; ledger kinds `business`/`upgrade`/`event`, accounts `system:business`/`system:events`; formula functions that mirror `business.ts` to the Akçe (`share_cost`, `recompute_income`, `pending_of`; factors as whole hundredths, integer maths, half up; the TS side was changed to the same integer maths so a float can never round differently); write functions `game.open_business`, `game.buy_upgrade` (`'level'` or an upgrade id) and `game.collect(user, key, property default null)` with each property's own cap. A business write books one ledger transaction with the charge (`system:business`) and the property's income at the old rate (§17.2), written once, complete. `economy/config.json` is economy_version 2; the import stores it merged with the catalog (`mergeEconomy`), so the next `Backend import` re-curates (same prices) and makes businesses available. The API's wallet/property queries use each property's cap. 13 PostGIS tests (`test/db/business.test.ts`): SQL vs TS costs on random inputs, open/level/upgrade happy paths with TS-equal income and cap, every refusal, replay and key conflict, insufficient funds charges nothing, per-property cap and single-property collect, same key twice at once + concurrent collects, rate limit, API role and anon lock-down, ledger check healthy.

### 5.3 Events
- `game.business_events`, offer/schedule on read, `start_event`, `complete_event`, daily limit.
- **Tests (PostGIS):** windows, `too_fast`, expiry, double complete, limit, concurrency.
- **As built:** migration `20261214180000_phase5_events.sql`: `game.business_events` (one open event per business by a partial unique index), `game.refresh_events(user)` (closes stale offers and late starts as `missed`, offers a new event for every business whose `next_event_at` passed, returns the open events; the API calls it before showing businesses), `game.start_event(user, event)` (idempotent), `game.complete_event(user, event, key)` (timing `too_fast` / `event_expired`, `event_done`, `event_not_ready`, daily limit per **Istanbul calendar day** → `event_limit`; reward = income × 2 h × (1 + event upgrades), one `event` ledger transaction against `system:events`; next event 60–180 min later). A new business offers its first event at once. 7 PostGIS tests (`test/db/events.test.ts`) with time travel on `started_at`; the Phase 5 test world is shared in `test/db/business_fixture.ts`.

### 5.4 Business API
- `/v1/catalog/businesses`, property detail, business/upgrade/collect-one/event endpoints, error mapping; Backend import with economy_version 2.
- **Tests:** each endpoint through the Node entry against PostGIS, retries with the same key.
- **Checkpoint:** deployed; a scripted open + upgrade + event + collect on a test account against the live project, ledger check clean.
- **As built:** `src/db/business.ts` + routes in `src/app.ts`: `GET /v1/catalog/businesses` (ETag `"businesses-<economy_version>"`, blocked-word list left out), `GET /v1/me/properties/{id}` (offers due events first; category, area, place, store with `server_time`, business, open event, `costs` {open, level, upgrades} in Akçe from the same integer maths as the database, `allowed_types`, `default_name`, `events_today`/`events_daily_limit`), `POST …/business` (name cleaned by `cleanBusinessName`, 422 `bad_name`), `POST …/upgrade` (`"level"` or an upgrade id), `POST …/collect` (one building), `POST /v1/me/events/{id}/start`, `POST /v1/me/events/{id}/complete`. `GET /v1/me/properties` rows gain `business`, `event`, `cap_hours`, `last_collected_at` and offer due events. New error codes with fixed statuses in `responses.ts` (403 `not_owner`, 409 `business_exists`/`type_not_allowed`/`no_business`/`unknown_upgrade`/`already_bought`/`max_level`/`event_not_ready`/`event_expired`/`event_done`/`too_fast`, 422 `bad_name`, 429 `event_limit`). 6 API tests against PostGIS (`test/db/business_api.test.ts`); server suite 120/120. The live check is replaced by Kaan's iPhone test at 5.9: this container cannot reach the Supabase project (proxy), and the `Backend import` run after the merge stores economy v2 so businesses become available.

### 5.5 Client business services
- `BusinessCatalog`, `BusinessState`, `BusinessService` (keys per action), `EventRun` (pure timer/order logic).
- **Tests:** parsing, cost/affordability, retry keeps key, EventRun timing.
- **As built:** `client/src/business/`: `BusinessCatalog` (display data only: names, icons, effect lines "Gelir +%18 · boğaz manzarası", level lines; costs always come from the server's `costs`, so the client never prices anything), `BusinessDetail` (GET /v1/me/properties/{id}; local ticking of the store capped at `income × cap_hours`, "Sen yokken" time, time to full, `apply_write` after an open/upgrade), `EventRun` (pure mini-game: one order prepares at a time in 4.2 s, so a run can never finish before the server's `tasks × 4 s`; window and failure), `BusinessService` (catalog with ETag, detail, open, upgrade/level, collect one, start/complete event; idempotency key kept per action while no answer arrived; Turkish message per error code). 7 GUT tests (`tests/unit/test_business.gd`).

### 5.6 Business screen and "İşletme aç"
- `BusinessSheet` per mockup phone 2 (header, rate chip, store card with Topla, upgrades list, Seviye atla), open-business flow; entry from Mülklerim and the owned building's sheet.
- **Tests:** sheet states (no business, business, maxed, unaffordable, offline).
- **Checkpoint:** screenshots on a 393×852 portrait canvas to Kaan.
- **As built:** `BusinessPage` (`client/src/ui/pages/business_page.gd`, a `UiPage` from §16 instead of a separate sheet): the map shows through above a white sheet with name, rate chip, "Kafe • Seviye 2 • place", the navy store card with gold "Topla" (collects this building only), the pink event card, and upgrade rows (Seviye atla first; two taps: price, then "Onayla"; states buy/poor/bought/max). Without a business it shows "Bu binada ne açacaksın?" with the allowed type cards, a name field prefilled with the server's default name, and "İşletmeyi aç · X Akçe". Entry from a Mülklerim card and from the owned building's sheet ("İşletmem" replaces the disabled "Senin"). Texts and states come from the pure `BusinessView`. Kaan was away at the checkpoint, so the screenshots go into the final report.

### 5.7 Event card and mini-game
- Event card on the business screen, `EventPlay` overlay (order cards, timer ring, result), reward into the wallet.
- **Tests:** card states (none, offered, started, expired), result handling.
- **As built:** `EventPlay` overlay (`client/src/ui/event_play.gd`): timer and bar, one card per order (tap, it prepares for 4.2 s, one at a time), "Bitir" once all are ready, "Vazgeç"; `too_fast` keeps the overlay open with the server's message; running out of time closes it as expired. The reward and balance come back from the server and update the wallet. 6 GUT tests in `tests/unit/test_business_screen.gd` (view texts, event card states, upgrade rows, type cards, a full run with a fake clock, expiry).

### 5.8 Map income bubbles
- Bubbles over owned buildings with pending ≥ 10 % of cap; tap collects that building; refresh after collects and purchases; hidden at far zoom; within §13.10 budgets (measured).
- **Tests:** bubble set per chunk, tap routing vs building tap.
- **As built:** `IncomeBubbles` (`client/src/business/income_bubbles.gd`): a pool of 6 teal "+1.240" buttons over the player's own buildings with pending ≥ 10 % of the cap, nearest first in list order, only when the view is narrower than 900 m. The list is GET /v1/me/properties (reloaded every 90 s, after a collect-all and after a purchase); amounts tick locally, capped like the server. Anchors come from resident chunks only. A tap collects that building (`BusinessService.collect_one`) and updates the wallet; bubbles join `MapInputBlockers`, so the tap never selects the building under it. Budget: at most 6 Controls, no meshes or draw calls in the 3D pass, picking every 0.5 s over at most 20 rows (property limit), no per-frame allocations. 4 GUT tests (`tests/unit/test_income_bubbles.gd`). A collect from the business screen shows in the bubbles at the next reload.

### 5.9 Wrap-up
- Docs to as-built, `docs/KNOWN_ISSUES.md` Phase 5, ledger check extensions, iPhone test from `ios-latest` (open a business, upgrade, play an event, bubbles).
- **Checkpoint: Phase 5 go/no-go review.**
- **As built:** docs updated per step; `docs/KNOWN_ISSUES.md` Phase 5 rows; `ledger_check.ts` also reports `rate_drift` (stored income/cap vs the catalog formula), `business_owner`, `event_over_limit` and `event_unbooked` (`src/economy/check.ts`, PostGIS test). Kaan was away at this checkpoint (his instruction: finish all phases, apply my recommendations, report at the end); the iPhone test of `ios-latest` and the go/no-go are in the final report.

### Phase 5 Definition of Done
| # | Item |
|---|---|
| 1 | On the iPhone a player buys a building, opens a business, collects, plays an event and buys an upgrade and a level, all from the business screen |
| 2 | Every Akçe movement (open, upgrade, level, event, collect) is a zero-sum ledger transaction; retries never charge twice |
| 3 | Rate changes settle pending income first; stored rates equal the catalog formula (ledger check) |
| 4 | Event rewards are bounded by the server (timing, one per event, daily limit) |
| 5 | All business numbers live in config; the client reads the catalog from the API |
| 6 | Map bubbles stay within the §13.10 performance budgets |
| 7 | All tests green in CI; docs updated to as-built |

### What Kaan needs to provide for Phase 5
- Approval of this plan and the numbers in 5.0 (or the ones you want instead), and the tourist income decision if you want it in the formula.
- Screenshot feedback at 5.6 and an iPhone test at 5.9.
- **All screens (14 Dec, Kaan's request):** page framework and every screen of the all-screens mockup that has a system behind it (Mülklerim, Profil, İstanbul, Ayarlar, Şehre katıl, Satın almayı onayla), plus empty-state shells for Pazar, Sohbet and Sıralama. Architecture §16.
- **Sound (14 Dec, Kaan's request):** background music (3 CC0 tracks in turn), Boğaz shore ambience with seagulls, effects for taps, building select, buy, Topla, business open/upgrade, events, offers, likes, chat and errors; Ayarlar → Ses (switch + Müzik/Efektler/Şehir ve deniz sliders). ElevenLabs had no credits, so Kaan chose free CC0 packs (Kenney, OpenGameArt). Architecture §19.

## Phase 6 — Detailed implementation plan (decided 14 Dec 2026 while Kaan was away)

**Goal:** two players can see each other, visit and trade safely (architecture §18): public names and levels, visits with likes, offers with escrow, a player market, district chat, a leaderboard. Partnerships move to Phase 7. Kaan was away and asked me to apply my recommendations; every decision is in the final report.

### 6.0 Phase 6 plan
- This section and architecture §18.

### 6.1 Names, levels, net worth
- Migration `phase6_social` part 1: `players.xp/linked/name_changed_at`, unique names, `game.level_of`, XP booking in purchase/open/upgrade/event, `game.net_worth`; `POST /v1/me/profile`, `GET /v1/players/{id}`; `linked` from the JWT. **Tests:** name rules, level formula, XP per action.

### 6.2 Visits and likes
- `GET /v1/properties/{id}/public`, `POST …/like` with the owner tip (capped). **Tests:** once a day, tip cap, ledger.

### 6.3 Offers with escrow
- `game.offers`, make/accept/reject/withdraw/expire, ownership transfer with the business. **Tests:** escrow, concurrency, fee, refunds, limits.

### 6.4 Market
- `game.listings`, list/unlist/buy, `GET /v1/market`. **Tests:** buy settles like an accepted offer; listing closes on any transfer.

### 6.5 Chat and reports
- `game.chat_messages`, `game.reports`, rate limits, filter, trimming, auto-hide. **Tests:** limits, filter, hide after 3 reports.

### 6.6 Leaderboard
- `GET /v1/leaderboard`. **Tests:** order, own rank.

- **As built (6.1–6.6, one PR):** server side complete, see architecture §18.13. 140/140 server tests.

### 6.7 Client
- Profil name + level + Teklifler, building sheet for others' buildings (owner, Teklif ver, Ziyaret et), read-only business screen with Beğen, Pazar, Sohbet, Sıralama. **Tests:** GUT per service and page state.

- **As built:** `SocialService` (`client/src/social/`, keys kept for offers/accept/buy) and pure `SocialView`; Pazar (Oyuncular with sort and two-tap buy, Şehirden → map), Sohbet (Genel/Sultanahmet, 5 s polling, Bildir), Sıralama (worth/level, own rank), new Teklifler page (Gelen: Kabul et/Reddet, Giden: Geri çek), Profil (server name, level badge, XP bar, name editor, Teklifler link), building sheet for other players' buildings (owner line, Beğen, Teklif ver with amount box, buy from listing), business screen "Pazara koy"/"İlanı kaldır". GUT: `test_social` (5), `test_pages` updated. Screenshots in the final report.

### 6.8 Wrap-up
- Docs as built, KNOWN_ISSUES Phase 6, ledger check (escrow = open offers), two-player test on iPhones.

### Phase 6 Definition of Done
| # | Item |
|---|---|
| 1 | Two players see each other's names, levels and businesses on the map |
| 2 | A visit and a like work; the owner's tip is capped |
| 3 | An offer can be made, accepted, rejected, withdrawn and expires; escrow always settles |
| 4 | A market listing can be bought; the building and business move; the fee is booked |
| 5 | District chat works with rate limits, filter and reports |
| 6 | Leaderboard shows top 50 and the own rank |
| 7 | Ledger zero-sum, escrow = open offers; all tests green in CI |

## Phase 7 — Detailed implementation plan (proposed 16 Dec 2026)

**Goal:** give players a reason to open the game every day (architecture §20). Kaan chose the engagement package on 16 Dec 2026. Partnerships, remote push and the production work move to Phase 8. Merging this plan approves the numbers in §20.1 and the one new addon in §20.5.

### 7.0 Phase 7 plan
- This section and architecture §20.

### 7.1 Config and pure formulas
- `server/economy/engagement.json` (economy_version 4): streak rewards, task kinds and targets, reward hours and floors, achievement tiers. `src/economy/engagement.ts`: validation, `streakCalendarDay`, `taskReward`, `pickTasks(user, day, eligible)`, `achievementTier`. `economy_report.ts` prints the daily reward faucet. **Tests:** formulas, picking is stable and only eligible. **Checkpoint:** report the faucet next to income for a day-1, day-7 and day-30 player.
- **As built:** `economy/engagement.json` (economy_version 4; `config.json` and `businesses.json` bumped with no number changes), `src/economy/engagement.ts` (`validateEngagement`, `istanbulDay`, `claimStreak`, `liveStreak`, `calendarDay`, `streakReward`, `pickTasks` with FNV-1a, `taskReward`, `bonusReward`, `tiersReached`, `canClaimTier`, `dailyFaucet`), `mergeEconomy` stores the file under `engagement`, `economy_report.ts` prints the faucet. 9 unit tests. **Checkpoint (16 Dec, historical_peninsula export, everything claimed):** a new player gets ~3 800 Akçe a day (streak ~1 900 + tasks ~1 900; casual +132 %, regular +68 %, keen +44 % on top of that day's income), day 7 +27–44 %, day 30 and later ~36 500 a day = +21–26 %. Achievements pay 234 000 Akçe once over a whole career (9 × 26 000).

### 7.2 Streak and daily tasks
- Migration `phase7_engagement` part 1: `streaks`, `streak_claims`, `daily_tasks`, `daily_bonus`, `system:rewards`, claim functions; `GET /v1/me/daily`, the three claim routes. **Tests (PostGIS):** streak across Istanbul midnight and gaps, task progress only from today, claims once, bonus after three, ledger zero-sum.
- **As built:** migration `20261216120000_phase7_daily.sql` (tables `streaks`, `streak_claims`, `daily_tasks`, `daily_bonus`; ledger kinds `streak_reward`, `task_reward`, `achievement_reward`; account `system:rewards`; functions `task_facts`, `task_progress`, `ensure_daily_tasks`, `daily_state`, `claim_streak`, `claim_task`, `claim_bonus`), `src/db/engagement.ts`, routes `GET /v1/me/daily`, `POST /v1/me/daily/streak`, `/tasks/{slot}/claim`, `/bonus`. The API picks the day's tasks with `pickTasks` on the first read. Claims are keyed by the Istanbul day on the server, so they need no client key. Without economy v4 imported the routes answer 503 `economy_unavailable`. 6 PostGIS tests (`test/db/engagement.test.ts`).

### 7.3 Achievements
- `achievement_claims`, progress view, claim function, `GET /v1/me/achievements`, claim route, badges on `GET /v1/players/{id}`. **Tests:** each tier once and in order, progress per kind.
- **As built:** migration `20261216130000_phase7_achievements.sql` (`achievement_claims`, `achievement_progress`, `achievements_state`, `claim_achievement` keyed `ach:<id>:<tier>`, `badges`), `GET /v1/me/achievements`, `POST /v1/me/achievements/{id}/{tier}/claim` (tier 1 = bronze), `badges {count, top[3]}` on `GET /v1/players/{id}`. Trades count both sides (seller's accept, buyer's market buy, accepted offers as buyer, sold listings as seller). Tests in `test/db/engagement.test.ts`.

### 7.4 In-game notifications
- `game.notifications` written by offer, market and like functions; trimming; `GET /v1/me/notifications`, read route; `unread` and `claimable` in `GET /v1/me`. **Tests:** rows per action, trimming, counts.
- **As built:** migration `20261216140000_phase7_notifications.sql`: `game.notifications`, `game.notify` (trims to 100 and 30 days), triggers on `offers` (received to the seller; accepted/rejected/expired/superseded to the buyer; own withdrawals make no row), `listings` (sold, with the buyer) and `likes` (one row per building and day with the count), `mark_notifications_read`, `me_counts`. `GET /v1/me` adds `unread` and `claimable` (streak, finished tasks, bonus, achievement tiers). Server suite 157/157 with PostGIS.

### 7.5 Client screens
- `EngagementService`, `EngagementView`; Günlük sheet (daily auto-open, calendar icon with dot), Profil → Başarımlar, Bildirimler page with the bell and unread count. **Tests:** GUT per service and page state. **Checkpoint:** screenshots to Kaan.
- **As built:** `client/src/engagement/engagement_service.gd` (routes of §20.7, claims play `coin` and emit `claimed`), pure `engagement_view.gd` (Turkish copy, streak states, tier names/colours, time-ago, Istanbul day). Pages `DailyPage` ("Günlük": streak row, three tasks with progress bars, "Günün sandığı"), `AchievementsPage` ("Başarımlar", badge tile tinted bronze/silver/gold), `NotificationsPage` ("Bildirimler", offer rows open Teklifler, "Daha eski" paging, opening marks read). Top bar: calendar and bell buttons with a coral dot from the `/v1/me` heartbeat (`claimable`, `unread`); the daily page opens by itself once per Istanbul day when something is claimable. Profil gets Günlük and Başarımlar rows. Hugeicons added: calendar_03, notification_01, medal_01, fire, checkmark_circle_02. GUT 286/286 (6 new in `test_engagement.gd`).

### 7.6 Phone notifications
- Spike first: the iOS Notification Scheduler plugin in an iPhone build on Godot 4.8 (CI .ipa). Then `ReminderPlanner` (pure), `PhoneNotifications`, permission after the first streak claim or business, Ayarlar → Bildirimler switches. If the spike fails: inbox only, documented. **Tests:** planner (quiet hours, max three, switches). **Checkpoint:** Kaan's iPhone receives "Kasan doldu" and "Etkinlik hazır".
- **Spike result (16 Dec):** with the plugin enabled the iPhone build linked (after the `GDTApplicationDelegate` alias in `ios-build.yml`) but closed at launch on Kaan's iPhone. The plugin is switched off in the iOS preset (`plugins/NotificationSchedulerPlugin=false`) until the crash is understood; `PhoneNotifications` is a no-op without it, so the game runs with the in-game inbox only.
- **As built (spike + code, waiting for the iPhone check):** plugin = `godot-mobile-plugins/godot-notification-scheduler` v6.0 (the same MIT plugin, moved from `cengiz-pz`; built for Godot 4.7) in `client/addons/NotificationSchedulerPlugin`, `client/addons/GMPShared` and `client/ios/plugins`, enabled in the editor plugins and the iOS preset (`plugins/NotificationSchedulerPlugin=true`). Pure `ReminderPlanner` (quiet 23–09 Istanbul, at most three, fixed ids 701–703, streak reminder 20:00 on the next unclaimed day), `ReminderSettings` (`user://notifications.cfg`), `PhoneNotifications` (singleton or no-op; replans on app pause/focus out, cancels on resume). Permission prompt after the first streak claim or opened business, with one line why. Ayarlar → Bildirimler (three switches + "Bildirim testi", 10 s) only where the plugin exists. Server: `GET /v1/me` adds `streak {current, claimed_today}` and `next_event_at` (migration `20261216150000_phase7_reminders.sql`). Tests: 9 GUT in `test_reminders.gd`; server assertions in the engagement and business DB tests.

### 7.7 Wrap-up
- Docs as built, KNOWN_ISSUES Phase 7, ledger check includes `system:rewards`, Backend import for economy_version 4, iPhone test.
- **As built (16 Dec):** docs updated per step; KNOWN_ISSUES Phase 7 rows; `ledger_check.ts` reports every `system:*` account, so `system:rewards` is listed, and the engagement DB test checks it equals the rewards paid. Backend import for economy_version 4 ran after PR 71. DoD: 1–4 and 6 done (server tests, GUT 295/295, CI green); 5 = documented fallback (in-game inbox only) until the plugin is rebuilt for Godot 4.8. Waiting: Kaan's iPhone pass over Günlük, Başarımlar and Bildirimler on `ios-latest`.

### Phase 7 Definition of Done
| # | Item |
|---|---|
| 1 | The streak can be claimed once a day, grows, restarts after a missed day and pays day 7's big reward |
| 2 | Three daily tasks appear, count real actions and pay once each; the bonus pays after all three |
| 3 | Nine achievements show progress; each tier pays once; badges show on the player card |
| 4 | Offers, sales and likes create inbox rows; the bell shows the unread count |
| 5 | The iPhone shows "Kasan doldu" and "Etkinlik hazır" notifications (or the documented fallback) |
| 6 | Every reward is a server ledger transaction; ledger zero-sum; all tests green in CI |

### What Kaan needs to provide for Phase 7
- Approval of this plan, the numbers in architecture §20.1 and the notification plugin (merge = approval), or the changes you want.
- Screenshot feedback at 7.5 and an iPhone test at 7.6 and 7.7. Nothing paid is needed.

## Phase 8 — Detailed implementation plan (proposed 16 Dec 2026)

**Goal:** players can co-own a building and share its income safely (architecture §21). Kaan chose partnerships on 16 Dec 2026. The old Phase 8 (production and live ops) becomes Phase 9. Merging this plan approves the model and the numbers in §21.1 (10 shares, manager keeps ≥ 5, up to 4 partners, 10 % manager cut, prices 0.5–3× book value, 5 % fee). No new dependency.

### 8.0 Phase 8 plan
- This section and architecture §21.

### 8.1 Config and pure formulas
- `partnership` block in `server/economy/config.json` (economy_version 5, other files bumped with no number changes), `src/economy/partnership.ts`: validation, `unitValue`, `splitIncome(earned, partners, cut)`, `unitPriceBounds`, `shareIncomePerHour`, `netWorthShare`. `economy_report.ts` prints share payback vs. owning per business type. **Tests:** split rounding and remainder, zero partners = old payout, bounds. **Checkpoint:** report the payback numbers to Kaan before any SQL.
- **As built:** `partnership` block in `economy/config.json` (economy_version 5; `businesses.json` and `engagement.json` bumped with no number changes; `max_listings_per_building` 3 added from §21.3), `src/economy/partnership.ts` (`validatePartnership`, `bookValue`, `unitValue`, `unitPriceBounds`, `shareFee`, `managerUnits`, `splitIncome`, `shareIncomePerHour`, `netWorthShare`), `partnershipReport` in `src/economy/report.ts`, printed by `economy_report.ts`. 6 unit tests (`test/partnership.test.ts`). **Checkpoint (16 Dec, historical_peninsula export, 1 172 for-sale buildings):** a share bought at unit value pays back in about 1.11× the owner's time (the 10 % cut): kafe opened 211 h owner vs 234 h share, level 3 272 vs 302 h; butik otel 122 vs 136 h; hediyelik 148 vs 165 h. Selling all 5 shares at unit value raises 48 % of the book value at once (after the fee).

### 8.2 Shares and the split payout
- Migration `phase8_partnerships` part 1: `game.shares`, `game.share_events`, the cap-table constraint trigger, ordered multi-wallet locking helper, `game.collect` and the settle path paying the split (§21.4), `game.net_worth` with book value × units, wallet pending/income as the player's share. **Tests (PostGIS):** the existing economy and business DB suites pass unchanged first (zero partners); then split collect by manager and by partner, settle on upgrade, parallel collects without deadlock, ledger zero-sum.
- **As built:** migration `20261216200000_phase8_shares.sql`: `game.shares` (manager units = 10 − Σ partner units, not stored), `game.share_events` (append-only), ledger kinds `share_trade` and `buyout`, deferred cap-table triggers on `shares` and on `ownership.owner_id`, `game.partnership(key, default)` (config with defaults for v4 databases), `game.split` (mirrors `splitIncome`), `game.book_value` (price paid + the current owner's business spend since acquiring), `game.my_income(user)` (own units, own pending and own rate per managed or partnered building), `game.lock_holders` (ownership rows by `property_id`, then every holder's wallet by `user_id`), `game.pay_split`. `collect`, `open_business`, `buy_upgrade` and `book_business_write` recreated: they lock first, then check the key; collect covers partnered buildings and answers `collected` (the caller's part) and `paid_out` (the whole amount); settles pay the split. `game.net_worth` = wallet + book value × own units / 10. `GET /v1/me/wallet` adds `partnerships` and reports the player's own pending and rate. 9 PostGIS tests (`test/db/partnership.test.ts`, incl. five rounds of five parallel collects); the Phase 4–7 DB suites pass unchanged. Server suite 172/172 on PostgreSQL 16 + PostGIS 3.

### 8.3 Share listings, invitations and buyout
- Part 2: `game.share_listings`, `create_share_listing`, `cancel_share_listing`, `decline_share_invite`, `buy_share_listing`, `buyout_partner`, lazy expiry, first partner supersedes whole-building offers and listing, `has_partners` on offers/listing/accept, ledger kinds `share_trade` and `buyout`, retired-property review lists partners. **Tests:** every path and limit of §21.3/§21.5, races (buy vs. buy, buy vs. collect, buyout vs. resale), same key twice.
- **As built:** migration `20261217090000_phase8_share_trades.sql`: `game.share_listings` (public or with `invitee_id`; active/sold/cancelled/expired/declined/superseded), `create_share_listing`, `close_share_listing` (cancel by the seller, decline by the invitee), `buy_share_listing`, `buyout_partner`, helpers `units_of`, `unit_value`, `unit_price_bounds`, `share_fee`, `settle_shared` (pays the old split before any cap-table change), `pay_share_seller`, `move_units`, lazy `expire_share_listings`. The Phase 6 `make_offer`, `accept_offer`, `set_listing`, `buy_listing` are kept as `*_whole` (no API grant) behind wrappers that lock the building and answer `has_partners`; unlisting still works. A manager may buy a partner's listing (units go back to the manager), never their own (`own_listing`); a partner whose units drop below a listing loses that listing. Errors as §21.8 plus `too_many_listings`. Retired-property review of partners stays manual (§21.5) and comes with the ledger check in 8.4. 8 PostGIS tests (`test/db/share_trades.test.ts`, incl. same key twice and two buyers at once). Also fixed a date-dependent expectation in the 7.2 daily API test (U2 has a name by then).

### 8.4 Inbox, achievement and ledger check
- Notification triggers (`share_invite`, `share_sold`, `share_bought_back`, `share_invite_declined`), achievement `partner` in `engagement.json`, `ledger_check.ts` partnership checks (§21.7). **Tests:** rows per action, achievement tiers count both sides, ledger check on a seeded partnership.
- **As built:** migration `20261217100000_phase8_share_notify.sql`: notification kinds `share_invite` (to the invitee), `share_sold` and `share_invite_declined` (to the seller), `share_bought_back` (to the partner, with the price), payload `listing_id`, `property_id`, `units`, `amount`, `from`; achievement `partner` "Ortak" (1 / 5 / 15 share trades: distinct ledger transactions in `share_events` of the player) added to `engagement.json` and `achievement_progress`. `ledger_check.ts` reports `cap_table` (buildings over the sold-unit or partner limit, or a manager who is also a partner). Fix of 8.3: `buy_share_listing` marks the listing sold before moving the units, so a partner selling out still gets `share_sold`. Server suite 181/181.

### 8.5 Partnership API
- Routes of §21.8, `src/db/partnership.ts`, market `?kind=shares`, partners on `GET /v1/me/properties/{id}` and the public building card, deadlock retry once. **Tests:** API against PostGIS for each route and error.
- **As built:** `src/db/partnership.ts`, routes in `src/app.ts`: `GET /v1/properties/{id}/partners` (cap table with names, levels, units, each holder's income per hour, unit value and price bounds, active listings the caller may see) replaces partners on the property detail and public card (the client asks once per screen); `POST /v1/me/properties/{id}/shares {units, unit_price, invitee_name?}` (invitee by display name, ignoring case), `POST /v1/share-listings/{id}/buy|cancel|decline`, `POST /v1/me/properties/{id}/buyout {partner_id, expected_price, idempotency_key}`, `GET /v1/me/partnerships` (partnered buildings with own units, rate and pending, plus open invitations), `GET /v1/market?kind=shares` (public share listings with the buyer's income per hour and payback in days). Collect answers add `paid_out`. Error codes of §21.8 plus `too_many_listings` in `src/http/responses.ts`; writes retry once on a Postgres deadlock (`retryDeadlock`). 5 tests (`test/db/partnership_api.test.ts`).

### 8.6 Client
- `PartnershipService`, pure `PartnershipView`, `ShareBar`; Ortaklar card on the business screen (manager and partner views), "Hisse sat" and invitation sheets, "Geri al", Ortaklıklarım in Mülklerim, Pazar "Ortaklık" chip, invitation sheet from Bildirimler, partners line on the building sheet, teal outline and own-share bubbles. **Tests:** GUT per service, view and screen state. **Checkpoint:** screenshots to Kaan.
- **As built:** `client/src/partnership/`: `PartnershipService` (all §21.8 routes; buy, buyout and collect keep their idempotency key while no answer arrived; Turkish messages for the Phase 8 errors, Phase 6 texts as fallback), pure `PartnershipView` (bar cells, holders, sellable units, price bounds and hint, buyout price, market / Mülklerim / invitation lines), `ShareBar`, and `PartnersCard` (share bar, holder rows, the manager's two-tap "Geri al", own listings with "İptal", an invitation's two-tap "Kabul et" and "Reddet", the inline "Hisse sat" / "Hisseni sat" form: units stepper, price per share with bounds and book value, "Pazara koy" or "Davet et" by player name). The business screen shows the card under the event card and hides the whole-building Pazar box once the building has partners. New page `PartnershipPage` ("partnership") for a building the player has shares in or is invited to: "Payın %20 · +54/sa", the player's pending part, "Topla" (collects the whole building), the card, "Haritada göster". Mülklerim gets "Ortaklıklarım" (invitations with a "Davet" chip, partnerships with "Ortak %20"); Pazar gets an "Ortaklık" tab (units, share of the income, payback in days, two-tap buy). Inbox texts and icons for the four share notifications (`share_invite` opens Mülklerim), the "Ortak" achievement icon. Not done (see KNOWN_ISSUES): the partners line on the building sheet, the teal outline and own-share income bubbles on the map. 7 GUT tests (`tests/unit/test_partnership.gd`); client suite 306/306. Screenshots: `/mnt/project-files/icitylive/phase8/p8_screens.png`.

### 8.7 Wrap-up
- Docs as built, KNOWN_ISSUES Phase 8, Backend import for economy_version 5, live check with two test accounts (sell 2 shares, collect from both sides, buy out), iPhone pass.

### Phase 8 Definition of Done
| # | Item |
|---|---|
| 1 | A manager can sell shares publicly or by invitation; a linked player buys them; limits and price bounds hold |
| 2 | Every collect of a shared building, by the manager or a partner, pays each holder their split exactly once |
| 3 | The manager can buy a partner out at book value; a partner can resell their shares |
| 4 | A building with partners cannot be sold whole; whole-building offers are refunded when the first partner joins |
| 5 | Invitations, sales and buyouts create inbox rows; the business screen, Mülklerim and Pazar show partnerships |
| 6 | Ledger zero-sum, wallet = postings, no deadlock in the parallel tests; all tests green in CI |

### What Kaan needs to provide for Phase 8
- Approval of this plan and the numbers in architecture §21.1 (merge = approval), or the changes you want.
- Feedback on the payback report at 8.1 and the screenshots at 8.6; an iPhone pass at 8.7. Nothing paid is needed.
