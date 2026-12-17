# iCityLive — Technical Architecture

Status: **v1.0, approved 14 Dec 2026, updated to as-built at the end of Phase 1; §13 Phase 2 approved 14 Dec 2026; §15 Phase 4 approved 14 Dec 2026 (PR 46)**; §21 Phase 8 proposed 16 Dec 2026 · Scope: Phase 1 proof of concept (PoC), with the long-term shape it must not block.

---

## 1. Environment inspection (14 Dec 2026)

| Item | Finding | Consequence |
|---|---|---|
| Source repository | Empty at planning time. No Godot project found on the development PC (home folder, top level only). | We start from scratch. **Repository: `guudlab/kentora` (public monorepo).** |
| Developer machine | Windows 11 x64, Node 24, Android SDK folder present (`.android`), Blender installed with an MCP bridge. | Android export is feasible from this machine. Node 24 runs TypeScript natively (type stripping), so the data pipeline needs no build step. Blender is available for later landmark/prop assets. |
| macOS | None detected. | **As built:** iOS builds run on GitHub's macOS runner (Xcode 26) as unsigned `.ipa` files that Kaan sideloads (`docs/IOS_BUILDS.md`). |
| Godot | Not detected on the PC (unverified: folder access was not requested). Not in the cloud container. | The developer installs Godot (see §2). Headless Godot can be downloaded in CI/cloud to run tests. |
| Backend, PostGIS, Supabase | Not provisioned. | Phase 1 has **no backend**. Interfaces are documented only (§9); nothing pretends to be connected. |

## 2. Technology baseline

| Concern | Choice | Notes |
|---|---|---|
| Engine | Godot **4.8.x stable**, pinned exact patch in `project.godot` and CI | 4.8 shipped 10 Dec 2026. If an early 4.8 regression blocks us, fall back to the latest 4.7.x; the PoC uses nothing 4.8-specific. |
| Language | GDScript, static typing everywhere (`var x: int`, typed arrays, `class_name`) | Typed GDScript is faster and catches errors at parse time. |
| Renderer | **Mobile** renderer (Vulkan/Metal); keep **Compatibility** (GLES3) as a fallback switch | Decide from the on-device Perf testi result (step 1.8). Off-screen checks in the cloud use Compatibility. |
| Tests (client) | **GUT 9.7.1** (Godot Unit Test) as a dev-only addon, runnable headless | Only third-party addon in the PoC. 9.7.1 targets 4.7; verified on 4.8.0. Upgrade when a 4.8 GUT release ships. |
| Data pipeline | TypeScript on Node 24, **zero npm dependencies**, `node:test` for tests | Same language as the future backend; projection/chunk code can be shared later. |
| Map data | OpenStreetMap via Overpass API (PoC bbox) → later Geofabrik Turkey extract → PostGIS | ODbL attribution is mandatory (§10, R7). |

## 3. Architecture overview

Three layers that never reach into each other's internals:

```
 ┌──────────────────────── OFFLINE / SERVER ────────────────────────┐
 │  OSM (Overpass / .pbf) ─► tools/osm-pipeline ─► chunk files       │
 │                                  (later: PostGIS ─► tile service) │
 └───────────────────────────────────┬──────────────────────────────┘
                                     │ static chunk data (read-only)
 ┌───────────────────────── GODOT CLIENT ────────────────────────────┐
 │  MAP DATA        →  MAP RENDERING      →  INTERACTION  →  UI       │
 │  ChunkSource        ChunkStreamer         CameraController  Panel  │
 │  GeoProjection      BuildingMeshBuilder   SelectionService         │
 │  BuildingRecord     MapChunk (node)       SpatialIndex             │
 │                                                                     │
 │  GAME STATE (separate)  PropertyService ◄── PropertySource (iface)  │
 │                         Phase 1: MapDerivedPropertySource (read-only)│
 │                         Phase 3+: BackendPropertySource (HTTP)       │
 └────────────────────────────────────────────────────────────────────┘
```

Rules that enforce the architecture principles:

1. **Map data ≠ game logic.** Map chunks carry geometry and descriptive tags only. No price, owner or income ever appears in a chunk file.
2. **Rendering ≠ ownership.** Renderers know a building only by `building_id`. Ownership/economy data comes from `PropertyService`, keyed by `property_id`, and is never baked into meshes.
3. **Client is never authoritative** for money or ownership. The client sends *intents* and renders *server results*. In Phase 1 there are no write paths at all.
4. **Everything is chunked.** The client never holds the district, let alone the city, in memory; it holds the chunks near the camera.
5. **Communication by signals.** Systems talk through typed signals on a small `EventBus` autoload, or direct injected references, never `get_node("../../..")`.

## 4. Coordinate system & chunking

### 4.1 Projection
- Single **local tangent-plane projection** anchored at a fixed origin for the Istanbul world: `ORIGIN = (lat 41.0082, lon 28.9784)` (Sultanahmet).
- Phase 1 math (equirectangular about the origin, error well under 0.1 % within 10 km):
  - `x =  R · cos(lat0) · Δlon_rad` (metres east)
  - `z = −R · Δlat_rad` (metres; Godot −Z = north)
  - `y` = height in metres; ground is `y = 0` in Phase 1 (no terrain).
- 1 Godot unit = 1 metre. Single-precision floats are adequate within ±20 km of the origin (≈2 mm precision), which covers all of Istanbul's core. Wider worlds would need origin rebasing (§10, R5).
- `GeoProjection` exists in **both** the pipeline (TS) and client (GDScript); a shared fixture file of (lat, lon) → (x, z) pairs is tested on both sides so they cannot drift.

### 4.2 Chunk grid
- Square chunks of **250 m × 250 m** in projected metres. Key `ChunkCoord(i, j)` with `i = floor(x / 250)`, `j = floor(z / 250)`.
- A building belongs to the chunk containing its **footprint centroid** (no splitting; a building's mesh may overhang its chunk slightly, which is fine).
- Chunk file: `data/map/<region>/chunks/<i>_<j>.bin`, binary format v2 since step 2.1 (§13.2). Phase 1 used `<i>_<j>.json` (schema v1 below).
- A `manifest.json` per region lists bounds, origin, chunk size, chunk list, data snapshot date, schema version and the OSM attribution string.

### 4.3 Chunk schema (v1, JSON; replaced by binary v2 in step 2.1, same fields, §13.2)
```json
{
  "schema": 1,
  "chunk": [3, -2],
  "buildings": [
    {
      "id": "w123456789",            // OSM element id: w=way, r=relation
      "cat": "commercial",           // normalised category (see GDD §4)
      "h": 14.0,                     // final height in metres (pipeline-resolved)
      "lv": 4,                       // building:levels if known, else null
      "outer": [[x,z], ...],         // CCW, closed implicitly, local metres, simplified
      "holes": [[[x,z], ...]],       // optional inner rings
      "name": "…", "addr": "…"       // optional display tags
    }
  ]
}
```
Roads (Phase 1 stretch, Phase 2 core): `"roads": [{ "id", "cls", "w", "pts": [[x,z],…] }]`.

## 5. Data pipeline (`tools/osm-pipeline`)

Deterministic, re-runnable, committed outputs.

1. **Fetch**: Overpass query for `building=*` (ways + multipolygon relations) and `highway=*` inside the PoC bbox. Raw response saved as `raw/<region>_<date>.osm.json` so builds are reproducible without network.
2. **Normalise**: assemble multipolygons, drop degenerate rings (< 3 points, area < 4 m²), fix winding (outer CCW, holes CW), map tags → category.
3. **Project** to local metres with `GeoProjection`.
4. **Simplify** with Douglas–Peucker (tolerance 0.3 m) and remove collinear points; keeps vertex counts mobile-friendly.
5. **Resolve height**: `height` tag → `building:levels × 3.2 m` (+ roof allowance) → category default with a deterministic per-id jitter (hash of id), clamped to sane bounds. Landmarks get an override table (§10, R3).
6. **Chunk & write** files and `manifest.json`, with stats (building count per chunk, vertex totals) printed and checked against budgets.

Tests (`node --test`): projection fixtures, winding, simplification, height resolution, chunk assignment, schema validity of output.

## 6. Godot client

### 6.1 Project layout (as built)
```
client/
  project.godot, export_presets.cfg (iOS), icon.png
  addons/gut/                       # dev-only test framework
  src/
    main.gd                         # composition root
    core/        event_bus.gd, app_config.gd
    geo/         geo_projection.gd, chunk_coord.gd, polygon_utils.gd
    map/         map_manager.gd, chunk_streamer.gd, chunk_source.gd,
                 file_chunk_source.gd, map_chunk.gd, building_record.gd,
                 road_record.gd, building_mesh_builder.gd,
                 building_spatial_index.gd, map_materials.gd,
                 shaders/ground_grid.gdshader
    camera/      camera_controller.gd, camera_state.gd, touch_gesture.gd,
                 desktop_camera_input.gd, touch_camera_input.gd
    selection/   tap_classifier.gd, selection_service.gd, selection_highlight.gd
    property/    property_info.gd, property_source.gd,
                 map_derived_property_source.gd, property_service.gd
    perf/        perf_stats.gd, camera_tour.gd, perf_benchmark.gd
    ui/          property_panel.gd, perf_test_ui.gd, map_input_blockers.gd,
                 debug_overlay.gd, build_info_label.gd, attribution_label.gd
  scenes/        main.tscn
  data/map/historical_peninsula_poc/   manifest.json, chunks/*.json
  tests/unit/    test_*.gd
  tests/integration/ test_*.gd
```
UI panels build their controls in code (no separate `.tscn` per panel) so they are testable without the editor. UI font (Kaan, 14 Dec 2026): **Nunito** (SIL OFL, `client/assets/fonts/`), weight 800 as the project default (`gui/theme/custom_font` → `ui_font.tres`), 900 for panel titles, values and buttons.

### 6.2 Scene hierarchy (`scenes/main.tscn`, as built)
```
Main (Node3D)                         main.gd: composition root, wires services
├── Environment
│   ├── WorldEnvironment              procedural sky, warm ambient, filmic tonemap; no SSAO/SSR/GI
│   └── Sun (DirectionalLight3D)      warm, shadows on
├── World (Node3D)
│   ├── Ground (MeshInstance3D)       6 km plane, ground_grid shader (50 m / 250 m lines)
│   ├── MapManager (Node3D)           map_manager.gd
│   │   └── Chunk_<i>_<j> (Node3D)    map_chunk.gd, created/freed at runtime
│   │       └── Mesh (MeshInstance3D)        ONE surface: buildings + roads (no collision since step 2.2)
│   └── SelectionHighlight (MeshInstance3D)  translucent gold shell
├── CameraRig (Node3D)                camera_controller.gd
│   └── Yaw (Node3D)
│       └── Pitch (Node3D)
│           └── Camera3D              orthographic, keep width
├── Input (Node)
│   ├── DesktopCameraInput (Node)     mouse + keyboard → camera intents
│   ├── TouchCameraInput (Node)       multi-touch → camera intents
│   └── SelectionService (Node)       tap/click → analytic ray pick → building_id
├── PropertyService (Node)            selection → PropertyInfo (map-derived source)
├── PerfBenchmark (Node)              30 s camera tour + stats (step 1.8)
└── UI (CanvasLayer)
    ├── Attribution (Label)           "© OpenStreetMap contributors", lifts above the sheet
    ├── BuildInfo (Label)             version + commit
    ├── DebugOverlay (Label)          FPS, draw calls, chunks, triangles
    ├── PropertyPanel (PanelContainer) bottom sheet
    └── PerfTest (Control)            "Perf testi" button + result card
```
A HUD with recentre/zoom buttons was planned but not built; gestures and the panel's "Odakla" cover it for the PoC.

Autoloads (kept minimal): `EventBus` (signals only), `AppConfig` (constants, quality tier). Services are plain nodes wired by `main.gd`, not singletons, so tests can construct them in isolation.

### 6.3 Core scripts and responsibilities

| Script | Responsibility | Depends on | Must NOT |
|---|---|---|---|
| `GeoProjection` | lat/lon ↔ local metres | — | know about chunks or nodes |
| `ChunkCoord` | chunk key math, neighbours, metres → chunk | — | load anything |
| `ChunkSource` (abstract) / `FileChunkSource` | return parsed `BuildingRecord` lists for a chunk key; off main thread | file system | create nodes |
| `BuildingRecord` | typed value object (id, category, height, rings, tags) | — | hold game state |
| `BuildingMeshBuilder` | footprints → one merged `ArrayMesh` (walls + roof caps, normals, UVs, per-vertex category colour) | `Geometry2D.triangulate_polygon` | touch the scene tree (pure, testable) |
| `BuildingSpatialIndex` | per-chunk uniform grid; `building_at(x, z)` via point-in-polygon | `PolygonUtils` | render |
| `MapChunk` | owns the chunk's mesh and spatial index; frees cleanly | builder, index | load data itself |
| `ChunkStreamer` | which chunks should be resident given camera focus + zoom; load radius / unload radius with hysteresis; frame budget for mesh uploads | `ChunkCoord` | build meshes |
| `MapManager` | orchestrates source → background build (`WorkerThreadPool`) → `MapChunk` attach; answers `building_at(world_pos)`; emits `chunk_loaded/unloaded` | streamer, source, builder | know about UI or ownership |
| `CameraState` | pure data: focus (x,z), yaw, pitch, distance; clamping to bounds | — | read input |
| `CameraController` | applies intents to a target `CameraState`, damps current → target frame-rate-independently, positions rig, `focus_on(aabb)` | `CameraState` | read raw input events |
| `DesktopCameraInput` | RMB/MMB drag pan, wheel zoom to cursor, Q/E rotate, R/F tilt, WASD pan → intents | controller | select buildings |
| `TouchCameraInput` | 1-finger pan, pinch zoom, 2-finger twist rotate, 2-finger vertical drag tilt; tap/drag disambiguation | controller | select buildings |
| `SelectionService` | on a confirmed tap/click: ray from camera → `MapManager.raycast_building()` (analytic prism test per resident chunk, §13.3) → emit `building_selected(id)` / `selection_cleared` | camera, map manager | read ownership |
| `SelectionHighlight` | builds highlight mesh for the selected footprint | builder | — |
| `TapClassifier` | pure tap-vs-drag rule (travel, duration, extra finger) used by `SelectionService` | — | — |
| `PropertySource` (abstract) | `get_property(building_id) -> PropertyInfo` (async-shaped) | — | — |
| `MapDerivedPropertySource` | Phase 1 read-only source: OSM-derived facts only (id, category, footprint area, height, levels, name/address). Ownership fields are **"unavailable — no backend"**, not invented. | map manager | fabricate owners or prices |
| `PropertyService` | façade the UI uses; caches; later swaps source to backend | `PropertySource` | — |
| `PropertyPanel` | shows `PropertyInfo`; "Focus" button calls camera `focus_on`; close on deselect | service, EventBus | compute game values |
| `PerfStats` / `CameraTour` | pure: frame-time aggregation and §11 budget rows; scripted 30 s camera path | — | — |
| `PerfBenchmark` / `PerfTestUI` | "Perf testi" button: runs the tour, shows the result card, copies the report | camera, map manager | — |
| `MapInputBlockers` | tells map input whether a press started on a visible UI panel (touch events are not consumed by Controls) | — | — |

### 6.4 Rendering strategy (mobile-first)
- **One merged mesh per chunk** for all buildings, one shared material using **vertex colours** for category tint and a simple triplanar/UV-based facade pattern later. Target: 1 draw call per chunk (buildings and roads share one surface since step 1.8; +1 in the shadow pass), so ~9–25 resident chunks stay well under 100 draw calls.
- Roofs flat in Phase 1. Facade detail comes from a texture atlas in Phase 2, not geometry.
- Collision: none since step 2.2. Selection intersects the camera ray with the building prisms analytically (`RayPrismPicker` via `BuildingSpatialIndex.raycast`, §13.3). Phase 1 used one `ConcavePolygonShape3D` per chunk.
- LOD (Phase 2): per-chunk `visibility_range` with a low-detail merged mesh (simplified footprints, no holes) for far chunks; Phase 1 keeps the camera zoom range tight instead.
- Shadows: one directional cascade, low resolution on low tier; off on the lowest tier.
- Mesh building runs on `WorkerThreadPool`; only the final `MeshInstance3D`/shape attachment happens on the main thread, capped at **one chunk attach per frame**.

### 6.5 Camera design
- **Default view (decided by Kaan, 14 Dec 2026): 2D-isometric map look**, like an illustrated isometric city map: **orthographic** camera, `yaw` **45°** (streets run diagonally), `pitch` **30°** below the horizon (between 2:1 dimetric 26.6° and true isometric 35.3°). Constants in `AppConfig.CAMERA_*`.
- **Portrait phone layout** (decided by Kaan, 14 Dec 2026; see the final game mockup `previews/final_game_mockup.png` in the project files): 720×1280 reference viewport, portrait orientation, bottom-sheet panels over the map.
- Orbit rig `CameraRig/Yaw/Pitch/Camera3D` (`CameraController` + pure `CameraState`): focus point on the ground; zoom = orthographic **visible width** (`keep_aspect = KEEP_WIDTH`, 90–6000 m since step 2.5 (was 1400 m), default 320 m); `pitch` 25°–50°; `yaw` free.
- Input: `TouchCameraInput` (1 finger drag = pan, pinch = zoom at midpoint, twist = rotate, 2-finger vertical drag = tilt; math in `TouchGesture`) and `DesktopCameraInput` (left/middle drag pan, right drag rotate/tilt, wheel zoom at cursor, WASD/QE/RF/+-/Home). Both only emit intents; `CameraController` smooths and clamps to the region bounds.
- A perspective mode stays possible as an option, but is not the default.
- Smoothing: `current = lerp(current, target, 1 − exp(−k · dt))`, k per channel; frame-rate independent and unit-testable.
- Zoom to cursor / pinch midpoint: the world point under the cursor stays fixed while zooming.
- Bounds: focus clamped to the region bounds from `manifest.json` (with margin); distance and pitch clamped.
- `focus_on_aabb(aabb)`: moves the focus to the building centre and picks a zoom width that frames it (3× its largest side + 60 m).
- Tap vs drag (`TapClassifier`): a touch is a **tap** only if it moves < 14 px (in the 720-wide reference space) and lasts < 450 ms, with no second finger; otherwise it is camera input. Touches that start on a UI panel never reach the world (`MapInputBlockers`). Tune both on device. Finger counting and touch releases are tracked in `_input` (before the GUI), because the GUI can consume a release over a panel; a swallowed release once left a stale finger and every later tap was treated as a two-finger gesture (fixed 14 Dec 2026).

## 7. Events (EventBus signals)
```
building_selected(building_id: String)
selection_cleared()
chunk_loaded(coord: Vector2i)
chunk_unloaded(coord: Vector2i)
camera_focus_requested(world_aabb: AABB)
sfx_requested(cue: StringName)   # §19, emit via Sfx.play()
```

## 8. Testing strategy
- **Pipeline**: `node --test` unit tests; golden-file test on a tiny committed OSM fixture.
- **Client unit (GUT, headless)**: projection fixtures, chunk math, polygon utils (point-in-polygon, area, winding), mesh builder (vertex/index counts, normals, closed walls), spatial index lookups, camera state clamping/damping, tap/drag classifier, streamer set computation (which chunks load/unload for a given focus).
- **Client integration (GUT)**: load the fixture region, assert chunks attach and free without leaks (`Performance.OBJECT_COUNT` stable after load/unload cycles), ray-select a known building id.
- **Manual on-device checklist**: FPS, draw calls, memory, touch feel on one low-end and one mid-range Android device.
- CI (as built): GitHub Actions runs pipeline tests (plus a check that committed map data matches a rebuild) and headless GUT on every push and PR, and builds an unsigned iOS `.ipa`. Phase 1 ends with 79 GUT tests and 35 pipeline tests.
- Off-screen render checks: `xvfb-run` + `--rendering-driver opengl3` in the cloud container (`docs/RENDERING_NOTES.md`).

## 9. Future backend interfaces (Phase 1 sketch; superseded by §14 and §15)

Authentication: Supabase Auth issues a JWT; the client sends `Authorization: Bearer <jwt>`; the **TypeScript backend verifies it** and is the only writer to the game database. The client never talks to PostGIS directly.

Identity: a game-owned **`property_id` (UUID)** lives in PostGIS with its own geometry snapshot and a mapping `property_id ↔ osm_id (+ source version)`. OSM ids can change when mappers edit, so they are not the long-term ownership key (§10, R6).

Sketch of the read/write API (REST, JSON):
```
GET  /v1/properties/{property_id}            → PropertyInfo (owner, price, level, business)
GET  /v1/properties?chunk=i,j                → ownership overlay for a chunk (ids + state)
GET  /v1/map/manifest/{region}               → chunk manifest (later: tiles from PostGIS)
POST /v1/properties/{property_id}/purchase   body: {expected_price, idempotency_key}
     → 200 {property, wallet} | 409 price_changed | 409 already_owned | 402 insufficient_funds
GET  /v1/me/wallet                           → balances (server-computed incl. offline income)
```
Server rules: purchases run in a DB transaction with row locks, idempotency keys, and a double-entry ledger; offline income is computed server-side from timestamps. The client may show optimistic UI but always reconciles to the server response.

## 10. Technical risks

| # | Risk | Impact | Mitigation |
|---|---|---|---|
| R1 | **iOS needs macOS + Xcode**; no local Mac | Slower iOS iteration; signing limits | GitHub Actions macOS runner builds an unsigned .ipa for sideloading (7-day expiry with a free Apple ID). Paid Apple Developer account + TestFlight before external testers. |
| R2 | **OSM height/levels data is sparse** in Istanbul | Flat or uniform skyline | Category defaults + deterministic jitter; landmark override table; later manual curation in PostGIS. |
| R3 | **Landmarks (Hagia Sophia, Blue Mosque) extrude badly** (domes, courtyards, minarets) | The district's signature look suffers | Landmark override list → hand-made or Blender-made models placed by id (Phase 2). Phase 1 accepts plain extrusions. |
| R4 | **JSON chunk parsing cost and size** at district scale | Load hitches, big APK | Done in step 2.1: binary v2 with int16 centimetre coordinates (§13.2), 61 % smaller than JSON; gzip not used. |
| R5 | **Float precision** if the world grows beyond Istanbul's core | Jitter far from origin | Per-city origin; origin rebasing if needed. Not a Phase 1 concern. |
| R6 | **OSM ids are not stable ownership keys** | Ownership breaks when OSM edits split or merge buildings | Game-owned `property_id` with geometry snapshot; reconciliation job on data refresh. |
| R7 | **ODbL licence obligations** (attribution; share-alike for derivative databases) | Legal exposure if ownership DB is considered a derivative database | Always show attribution in-game; keep OSM-derived data and proprietary game data in separate tables; **get legal review before launch**. |
| R8 | **Overpass API rate limits / availability** | Pipeline flakiness | Small bbox, cache raw snapshot in repo; Geofabrik extract + osmium/PostGIS for Phase 2. |
| R9 | **Malformed polygons** (self-intersections, triangulation failures) | Missing buildings, errors | Validate and repair in pipeline; `triangulate_polygon` failure → skip roof cap, log id; counted in stats. |
| R10 | **Mobile GPU/thermal limits** | Low FPS, throttling | Merged meshes, budgets (§11), quality tiers, test on low-end hardware early (Phase 1 checkpoint). |
| R11 | **Touch gesture conflicts** (pan vs rotate vs tap vs UI) | Feels bad on device | Explicit gesture state machine; tested classifier; tunable thresholds in `AppConfig`. |
| R12 | **Real-money/legal implications of virtual real-estate economy** (gambling/loot-box rules, consumer law, sanctions on real places) | Store rejection | Product/legal review before monetisation design (GDD open question). |
| R13 | **Godot 4.8 is days old** | Early regressions | Pin exact version; fallback to 4.7.x. |
| R14 | **The repository is public** | Leaked signing keys, API keys or Supabase service keys | `.gitignore` covers keystores and `.env`; secrets only in CI secrets; the client only ever holds the Supabase anon key. Review every commit for secrets. |

## 11. Phase 1 performance budgets (mid-range Android, 1080p)
- 60 FPS target, 30 FPS floor on low-end.
- ≤ 100 draw calls, ≤ 300k triangles on screen.
- ≤ 25 resident chunks (PoC exception, decided by Kaan on 14 Dec 2026: ≤ 45, because full zoom-out shows the whole 42-chunk Sultanahmet region and memory stays at 133 MB; back to 25 once far LOD lands in Phase 2); chunk build ≤ 8 ms on a worker thread, attach ≤ 2 ms on main thread.
- Resident map memory ≤ 150 MB; APK data for the PoC region ≤ 10 MB.

## 12. Notes for Phase 2 (from Phase 1 experience)
- **Far LOD** is the main open budget item: full zoom-out keeps all 42 PoC chunks resident (PoC budget raised to 45). Phase 2 adds a per-chunk low-detail mesh (simplified footprints, no holes, no roads) with `visibility_range`, and a streaming radius that follows zoom, then returns to ≤ 25 full-detail chunks.
- **Binary chunks.** JSON chunks total 622 KiB for 3,133 buildings; the whole peninsula will be ~10×. Move to a compact binary (quantised int16 coordinates per chunk) before scaling.
- **Height data.** 96 % of heights are category defaults with jitter and 91 % of categories are "other". Phase 2 needs better sources (Istanbul municipal open data or manual landmark overrides) before facades and prices depend on them.
- **Collision cost.** Chunk attach (mesh + `ConcavePolygonShape3D`) measured 4 ms in the container, over the 2 ms budget. Solved in step 2.2 by removing collision shapes (§13.3).
- **Property scope** (GDD §3, 14 Dec 2026): one building = one property, only residential/retail/office purchasable, landmarks give area bonuses. The pipeline should tag `purchasable` and `landmark` per building so the server import and the client agree.
- **Backend** (§9) stays documented only. `PropertyService` already treats answers as async, so a `BackendPropertySource` can replace `MapDerivedPropertySource` without UI changes.

## 13. Phase 2 architecture: map engine at scale (approved by Kaan 14 Dec 2026)

Goal (ROADMAP Phase 2): the **whole Historical Peninsula** streams and renders at 60 FPS on a mid-range phone, has a colourful stylised low-poly look (§13.6), and carries the descriptive data that Phase 3 (server) needs. No backend, no prices and no ownership in this phase.

### 13.1 Region
- New region `historical_peninsula`: bbox lat 40.990–41.040, lon 28.915–28.990, **clipped by a region polygon** (`regions/historical_peninsula.json` → `mask`: the Theodosian land walls on the west, the Golden Horn on the north, the Marmara shore on the south). Buildings whose centroid is outside the mask are dropped. Sultanahmet (the PoC region) becomes a part of it; the PoC region stays in the repo for tests until step 2.4 lands, then is removed.
- Estimate (to be measured in step 2.4): 35–45 k buildings, ~300 land chunks of 250 m, ~8 MB as JSON v1, ~2–3 MB as binary v2.
- **As built (step 2.6, part 1):** `regions/historical_peninsula.json` with a coarse 25-point `mask` (land walls ~60 m outside, shores ~100 m into the water; 19 km², ≈ 300 chunks). `RegionConfig.mask` drops buildings (centroid), road pieces (midpoint), area pieces (centroid) and points outside it; `stats.dropped.outside_mask` counts them. The Overpass timeout is 600 s for the larger area. The data itself comes from Kaan's `OSM snapshot` run for `historical_peninsula`; switching the client's default region and removing the PoC region follow once that data is committed and measured.
- **As built (step 2.6, part 2):** snapshot osm_base 2026-12-14T10:07Z (307 k elements, 3.9 MB gz). **30 911 buildings, 6 496 roads, 319 chunks, 2.3 MB chunk data**; 504 parks, 21 cemeteries, 436 OSM trees, 290 crossings; 344 mosques and 47 churches by form; densest chunk 401 buildings. 13 618 buildings dropped by the mask, 1 by `MAX_BUILDING_REACH_M` (320 m from the chunk centre: the land walls mapped as one building). Far tiles: 28, 745 KiB, **292 k triangles for the whole peninsula** at full zoom-out with `MAX_TILE_TRIANGLES` = 20 k (3 038 tiny buildings left out of tiles). Fixed with it: tagged nodes (crossings, lamps) were overwritten by their untagged `out skel` copy in `OsmIndex`. The client's default region is now `historical_peninsula`; the PoC region stays for tests. Container: default zoom 24 near chunks, **197 k near triangles** (trees in parks are most of the rise from 47 k) + 42 k tile triangles, 50 draw calls; ≥ 2000 m: 28 tiles, 292 k triangles, 48–63 draw calls. Coastline/sea: see part 3.
- **As built (step 2.6, part 3, sea):** the query adds `natural=coastline`. `src/coast.ts` (pure) joins coastline ways end to start (never reversed: OSM keeps land on the left), cuts each chain to the region rectangle (Liang–Barsky) and closes the water side clockwise along the rectangle edge; islands and chains ending inside the rectangle are skipped. The sea ring is cut into chunk pieces as ordinary `water` areas (id `sea<n>`, no mask test: the sea is what lies outside the mask), so near chunks and far tiles draw it with no client change. Manifest stat `sea` {rings, pieces}. Measured with a test coast traced from the mask (not committed): 566 chunks (+247 sea-only), 2.5 MB, 47 far tiles, far view 87 draw calls / 293 k triangles. The sea ends at the region rectangle; beyond it the ground stays land-coloured. The `OSM snapshot` workflow no longer commits when the build fails; it uploads the raw snapshot as a run artifact instead. **Measured** (snapshot osm_base 2026-12-14T11:41Z): 1 sea ring, 222 sea pieces, **471 chunks, 2.7 MB**, 41 far tiles, 753 KiB, 293 k far triangles. Outside the region the districts are drawn as context (§13.11).
- The snapshot is fetched by the existing `OSM snapshot` workflow (Kaan starts it; the cloud environment cannot reach Overpass). The Overpass query also fetches `natural=coastline`, water areas and green areas (§13.6).

### 13.2 Binary chunk format v2 (schema 3 since step 2.4, schema 4 since step 2.7: landmark spec string per building)
- `chunks/<i>_<j>.bin`, little-endian. Header: magic `ICK2`, schema `2`, chunk `i`, `j` (int16 each), counts. Then a **string table** (UTF-8, length-prefixed: ids, names, addresses, deduplicated), then buildings, roads and areas.
- Coordinates: **int16 in centimetres relative to the chunk centre** (range ±327 m covers buildings that overhang the chunk). Error ≤ 5 mm, well below the 0.3 m simplification tolerance.
- Building record: string index of id, category (u8), height (u16, decimetres), levels (u8, 0 = unknown), flags (u8: landmark, has holes, eligible, …), ring count, then per ring a vertex count (u16) and the vertices.
- Roads: class (u8), width (u8, decimetres/2), points. Areas (§13.6): kind (u8) and rings.
- Reader: `BinaryChunkReader` (pure `RefCounted`, `PackedByteArray.decode_*`), returning the same `BuildingRecord` / `RoadRecord` objects as today, so the mesh builder does not change. Writer: `binary.ts` in the pipeline. A shared fixture (`tools/osm-pipeline/test/fixtures/chunk_v2.bin` + `chunk_v2.json`) is tested on both sides, like `geo_projection.json`.
- No gzip at first: iOS/Android app packages are already compressed. Measure load time and package size; add `decompress_dynamic` only if the numbers ask for it.
- The manifest stays JSON (schema 2, `"format": "bin"`) and gains per-chunk byte sizes (`bytes`); the LOD tile list comes in step 2.5.
- **As built (step 2.1):** Sultanahmet chunk data 622 KiB JSON → **243 KiB** binary (−61 %). Reading + decoding all 42 chunks in the container: 38 ms JSON → 28 ms binary (GDScript per-point decode dominates; ~0.7 ms per chunk on a worker thread, well inside the 8 ms budget). Strings (ids, categories, names, addresses) live in a per-chunk table; road names are stored but not read by the client yet.

### 13.3 Picking without physics
- Phase 1 measured chunk attach at 4 ms (2 ms budget), mostly the `ConcavePolygonShape3D`. Phase 2 **removes collision shapes**: the orthographic camera ray is intersected analytically with the building prisms (footprint × height) in `BuildingSpatialIndex`: walk the grid cells under the ray's ground projection, test candidate footprints with a 2D ray-vs-polygon step plus the height range, keep the nearest hit.
- Pure and unit-testable (`RayPrismPicker`); same result as today for tap → `building_id`. Removes physics work and memory per chunk.
- **As built (step 2.2):** `RayPrismPicker.intersect` (roof/ground planes + every ring edge as a vertical quad, holes included), `GridWalk.cells` (Amanatides–Woo over the 25 m index grid), `BuildingSpatialIndex.raycast` (chunk AABB reject, then walks only the cells under the ray between the tallest roof and the ground) and `MapManager.raycast_building` (nearest hit over resident chunks). Container numbers, all 42 Sultanahmet chunks resident: max chunk attach **4.3–6.6 ms → 1.4–2.1 ms**; one pick ≈ **0.065 ms** (200 oblique picks in 13 ms). The `map_buildings` physics layer name and `AppConfig.PHYSICS_LAYER_MAP_BUILDINGS` stay reserved but unused.

### 13.4 Far LOD and zoom-driven streaming
- Two detail levels:
  - **Near (full) chunks** of 250 m: today's mesh (walls, roofs, holes, roads, areas), facade shader, picking. Budget back to **≤ 25 resident**.
  - **Far tiles** of 1 km (4×4 chunks): one merged mesh per tile, built by the pipeline into `lod/<I>_<J>.bin`. Each building becomes a simple prism (convex hull simplified to ≤ 8 vertices; oriented box for small ones), buildings under a minimum area are dropped, no holes, no roads; water and green areas stay. No picking.
- `ChunkStreamer` gains a zoom-driven policy: the near radius follows the visible width; far tiles fill the rest of the view. A near chunk hides the matching part of its far tile (tile split into 4×4 sub-surfaces, or a per-tile hide mask in the shader; chosen by measurement). Tapping at far zoom zooms in to that point instead of selecting.
- Camera max zoom width grows from 1400 m to ~6000 m so the whole peninsula fits on a portrait screen.
- Budget at full zoom-out: ≤ 40 far tiles, ≤ 100 draw calls, ≤ 300 k triangles; the pipeline checks the triangle count per tile and tunes the hull size and minimum area to fit.
- **As built (step 2.5):** `tools/osm-pipeline/src/lod.ts` writes `lod/<I>_<J>.bin` ("ICL1": per building the id hash, category, sub-chunk index 0..15, height, a convex hull reduced to ≤ 8 corners (4 under 300 m²) in decimetres from the tile centre; park, cemetery and water pieces) and lists the tiles in the manifest (`lod.tiles`: buildings, dropped, triangles, bytes). Buildings under 25 m² are dropped; a tile over **12 k triangles** drops its smallest buildings first. Client: `LodTileReader`, `LodMeshBuilder` (prism walls in the facade colour, flat top in the roof colour, both from the id hash like `BuildingStyle`), `shaders/lod_tiles.gdshader` with a per-tile `hide_mask` uniform (one material per tile): UV2.x carries the sub-chunk index, and a resident near chunk sets its bit, so its part of the tile collapses. `MapManager` streams tiles with a second `ChunkStreamer` (1 km cells) after the near chunks around the focus are queued. Zoom policy (`ChunkStreamer.near_radius_for`/`far_radius_for`): near radius = 1.25 × width + 150 m clamped to **450–500 m** (≤ 24 chunks wanted wherever the focus is; 600 m allowed 32), none above **2000 m** width; far radius 1.9 × width + 300 m. The camera distance grows with zoom (`CameraState.camera_distance_for`: max(1500 m, 2 × width), far plane 2 × distance + 1 km), the ground plane is 40 km and its chunk grid fades out when zoomed out. A tap in the far view frames the tapped ground at the default zoom instead of selecting. Container numbers on Sultanahmet: 6 tiles, 72 KiB, 28.9 k tile triangles (densest tile 12 k, 409 small buildings dropped); default zoom 22 near chunks + 4 tiles; ≥ 2000 m: 0 near chunks, 22 draw calls.

### 13.5 Landmark overrides
- `tools/osm-pipeline/landmarks.json`: OSM id → name, category, height override and a **procedural model description**: domes (centre, radius, height), half-domes, minarets (position, height, balconies), towers. Initial list: Ayasofya, Sultanahmet Camii, Süleymaniye, Yeni Cami, Beyazıt, Fatih Camii, Şehzade, Rüstem Paşa, Topkapı Sarayı gates, Beyazıt Kulesi, Valens Su Kemeri, Galata Köprüsü approach (if inside the mask).
- The client builds the landmark mesh from that description (`LandmarkMeshBuilder`, pure): a low base from the footprint plus parametric domes and minarets. No external 3D assets in Phase 2; Blender-made models can replace a description later with the same id.
- **Building forms (as built with step 2.4, Kaan 14 Dec 2026: "mosques need domes and minarets, a church must read as a church; show what the building is"):** the pipeline stores a descriptive `form` per building (`classify.formOf`: mosque, church, synagogue, ruins, canopy; religion and Turkish names like "Camii"/"Mescid"/"Kilise" decide). `FormBuilder` (pure) draws it from the footprint: a mosque is a hall plus a grey dome on a drum over the footprint's largest inner circle (so courtyards stay open), smaller side domes on big halls and 1, 2 or 4 pencil minarets by area (< 600, < 2500, larger); a church gets a steep gable, a bell tower with a pyramid roof and a cross; synagogues, ruins and canopies get their own simple shapes. The per-landmark `landmarks.json` overrides below stay planned for the big monuments (step 2.7). Region numbers: 49 mosques, 5 churches, 5 ruins, 5 canopies in Sultanahmet.
- **As built (step 2.7):** `landmarks.json` maps an OSM id (`w…`/`r…`) to name, form and a procedural description: `hall` (wall height, m), `dome` [radius, top height], `half` (0, 2 or 4 half domes), `minarets` [count, height]; an entry with an empty form only overrides the height (Beyazıt Kulesi). `src/landmarks.ts` validates the file and turns an entry into a spec string; the pipeline sets name, form and height = max(hall, dome top) for the matched building and `build.ts` lists landmarks found and missing per region. **Chunk schema 4** adds that spec string (`lm`) per building after `form` (empty for ordinary buildings); LOD tiles use the hall height. Client: `LandmarkSpec.parse` (pure); `FormBuilder._mosque` uses it for the dome (radius, drum + cap to the given top), half domes (0.6 r, leaning on the main dome along the long axis, plus the cross axis for 4) and minarets (count and height; 5–8 add sites mid long sides; a minaret whose corner never reaches the footprint stands free at the corner). `BuildingMeshBuilder.top_height` returns the spec top so picking and the selection shell cover the dome. `BuildingRecord.is_landmark()` → `PropertyInfo.landmark` → panel "Simge yapı · satılık değil".
- Landmark flag is descriptive map data. The info panel shows "Simge yapı · satılık değil" for landmarks, as GDD §3 decided; the server keeps the final say on purchasability (Phase 3).

### 13.6 Map look (stylised low-poly, decided by Kaan 14 Dec 2026)
Style target: Kaan's reference image (colourful toy-like low-poly city: pastel facades, gable and flat roofs with details, windows, awnings, trees, sidewalks, crosswalks, street props) on top of the orthographic 45°/30° camera. The reference is a **style target only**; none of its assets are used. Real OSM blocks are dense and attached (row houses around courtyards), so the result is "colourful attached houses", not isolated toy houses.

#### 13.6.1 Buildings (procedural, from footprints)
- **Palette**: per-building facade colour from a pastel palette by category + id hash; roofs grey-blue, terracotta or light by hash; trims (cornice, window frames) a lighter tone. Vertex colours, one material.
- **Roof shapes**: a footprint whose area is within ~85 % of its oriented bounding box and that is small (< ~400 m², ≤ 5 levels, residential/other) gets a **gable or hip roof** built on the oriented box (ridge along the long side); everything else gets a **flat roof with a parapet** (inset ring, 0.6 m). No straight skeleton in Phase 2.
- **Facade detail** in the shader, from wall UVs in metres (u along the wall, v up): window grid per floor (3.2 m) and bay (~3 m) with frames and sills, a darker ground-floor band with doors/shop windows, a cornice line under the roof. Walls shorter than one bay stay plain.
- **Awnings** on retail ground floors (striped, per-building colour) as thin geometry in the chunk mesh.
- **Rooftop details** (chimneys on pitched roofs; AC units, water tanks and solar panels on flat roofs) merged into the chunk mesh (no extra draw calls; `MultiMesh` would cost one draw call per prop type per chunk), placed deterministically inside the roof polygon shrunk by the prop size.
- Budget: the chunk mesh stays one surface; triangles per building rise from ~20 to ~60–120; checked per chunk against §11.
- **As built (step 2.3):** `BuildingStyle` (palette, roof rule, FNV-1a shared with the pipeline), `OrientedBox` (minimum-area rectangle), `RoofBuilder` (gable/hip on the box, 0.35 m eaves, ridge 60 % of the half width clamped to 1.2–4 m), `RooftopDetails`, parapets via `Geometry2D.offset_polygon`, awnings, and `shaders/buildings.gdshader` (vertex-colour alpha = surface kind: 1.0 plain, 0.5 facade, 0.6 shopfront, 0.8 awning, 0.3 solar; walls carry UV = (metres along the edge, height) and UV2 = (edge length, cornice height); windows fade out below ~1.5 px per metre). The selection shell is a plain prism up to `BuildingMeshBuilder.top_height()` so it covers any roof. Surface arrays and the spatial index are now built on the worker; the main thread only uploads.
- **Minimal restyle (Kaan, 14 Dec 2026: "sweet, minimal, simple, no AI slop", reference = the final-game mockup):** warm cream/sand facades with a few soft accents, terracotta tiled roofs on most buildings (≤ 900 m², ≤ 22 m, ≥ 75 % of the box; 5 of 8 hip, 2 gable, 1 flat), light grey flat roofs, small plain windows without frames, chimneys on about a third of tiled roofs, no flat-roof props (`RooftopDetails.FLAT_PROPS_ENABLED = false`), muted awnings, no 50 m ground grid.
- **Numbers (container, all 42 Sultanahmet chunks):** triangles 47.6 k → **74 k** after the minimal restyle (102 k with all rooftop props; densest chunk 3.9 k → 6.0 k; ≤ 300 k on screen holds); worker build of the densest chunk 9–11 ms → **22–24 ms** (over the 8 ms budget; it runs on a worker thread, so chunks appear later but frames do not stall); main-thread attach ~2–3 ms. If the iPhone shows slow chunk pop-in, the next steps are baking building meshes in the pipeline or simplifying rooftop props on the low tier (§13.7).

#### 13.6.2 Streets and ground
- **Roads**: asphalt by class width; **sidewalks with kerbs** as a strip along each side; lane markings and dashed centre lines in the road shader; **crosswalks** at intersections found by the pipeline (shared road nodes).
- **Ground layers**: land base; sea from `natural=coastline` assembled into a land polygon per chunk (stitch coastline ways, close along the bbox, clip per chunk) with a sea plane under everything; parks, gardens, cemeteries (green) and squares (paving) as flat areas in the chunk mesh.
- **Greenery and props**: trees from OSM `natural=tree` plus deterministic scatter in green areas and along wide sidewalks; street lamps, benches, bus stops along roads. All drawn with one `MultiMesh` per prop type per chunk; only on near chunks; density capped per chunk.
- Cars and people are out of Phase 2 scope (they need animation and traffic logic).
- **As built (step 2.4):** schema 3 adds a `form` string per building, **areas** (`id`, `kind` park/cemetery/square/water, ring clipped to the chunk with Sutherland–Hodgman) and **points** (`kind` tree/lamp/bench/crossing, position, and for crossings the road angle and width from the road through that node). `StreetBuilder` draws the street layer (one surface): a sidewalk band (road half width + 2.2 m) under the asphalt of vehicle classes, asphalt with pale edge lines and a dashed centre line for roads ≥ 7 m (shader kind 0.7, UV = metres along/across, UV2.x = width), paved footways, flat areas and zebra crossings (kind 0.9, 3 m deep). Layer heights: water 0.01, squares 0.02, green 0.03, sidewalks 0.04, footways 0.05, asphalt 0.06, crossings 0.07 m.
- **Props as built:** not `MultiMesh`. `PropLibrary` loads the Kenney glTF models once on the main thread (Nature Kit trees `tree_default/oak/fat/small`, `plant_bush`), flattens them to triangles with baked vertex colours (leaves tinted toward the map green, bark brown) and scales them to 7 m trees. Street lamps (City Kit Roads `light-square`) were drawn at first and removed at Kaan's request (step 2.7); OSM lamp points stay in the data but are not drawn. `PropPlacer` (pure) stamps copies into the chunk's building surface on the worker: OSM trees where the map puts them, plus a jittered 11 m grid of trees in parks and cemeteries, seeded by the area id, ≥ 2.5 m inside the edge, ≥ 1.5 m off roads and paths and outside buildings; cap 220 trees per chunk (50–196 triangles per tree). Merging keeps draw calls flat. Benches and bus stops: the kits have no bench, so OSM benches are kept in the data but not drawn yet.

#### 13.6.3 Prop source (Kaan chose A, 14 Dec 2026)
- **A. CC0 kits** (chosen): Kenney "City Kit" packs (Roads, Suburban, Commercial) and Quaternius packs, CC0 licence, glTF, low-poly and close to the reference style. Free; credited in `THIRD_PARTY.md` although CC0 does not require it.
  As built: the files and their licences are in `client/assets/props/kenney/` (README there lists each model and its kit).
- **B. Procedural props** in code (spheres/cylinders for trees, boxes for lamps and benches): no assets at all, simpler look.
- **C. Generated or made models** (Tripo, or Blender on Kaan's PC): custom look, costs credits or time; quality varies and every model needs a low-poly check.
- Buildings stay procedural in every option; a modular facade kit is not needed because OSM footprints are irregular.

Colours and exposure are tuned on Kaan's iPhone screenshots (docs/RENDERING_NOTES.md).

### 13.7 Quality tiers
- `QualitySettings` (pure) + `AppConfig.quality_tier` with **low / medium / high**: shadows (off / 1 cascade low-res / 1 cascade), MSAA (off / 2× / 4×), render scale (0.75 / 0.9 / 1.0), facade detail (off / on / on), near radius (smaller on low).
- Default from a quick on-device check (first-launch frame time) with a manual override in a small settings sheet. The Perf testi result shows the tier.
- **As built (step 2.8):** `QualitySettings` (pure: `for_tier`, `auto_pick`, keys/labels). Low: no shadow casters, no MSAA, render scale 0.75, no windows/shop fronts (`facade_detail` uniform), no trees/bushes, no rooftop details or awnings (`BuildingMeshBuilder.build(..., details)`), near radius ≤ 400 m. Medium: shadows to 500 m, MSAA 2×, scale 0.9, everything else on. High: shadows to 800 m, MSAA 4×, scale 1.0. `QualityManager` (node in `main.tscn`) applies a tier to the sun, the viewport, the building material and `MapManager.apply_quality` (which drops resident chunks when props/details change so they rebuild, and switches `cast_shadow` on chunks and tiles). Mode `auto` measures once per device: after 2 s, 90 frames of max(CPU render + frame setup, GPU render) time via `RenderingServer` measure-render-time, which vsync does not hide; median ≤ 8 ms → high, ≤ 14 ms → medium, else low; stored in `user://settings.cfg` (`[quality] mode`, `auto_tier`) with the player's manual choice. UI: `QualitySheet` ("Grafik" button under "Perf testi": Otomatik / Düşük / Orta / Yüksek); the Perf testi report names the tier. Two renderer findings: switching the sun's `shadow_enabled` off made the whole map ~30 % darker in the GL renderer, so the sun keeps shadows on and low drops the casters instead; a 3D render scale below 1 also darkens the GL renderer (~10 %), so `render_scale_for` keeps 1.0 under `gl_compatibility` (the phones use the Mobile renderer). Container, Sultanahmet Camii view: high 112 k triangles / 60 draw calls, low 41 k / 27.

### 13.8 Descriptive property data (no prices)
- The pipeline computes, per building, **descriptive** fields the server import will use: `use` (residential / retail / office / landmark / other), `frontage` (longest edge on a main road, m), `landmark_dist` (m to the nearest landmark), footprint area. An `eligible` flag marks buildings whose use class GDD §3 allows for sale.
- These are map facts, not game state: the server decides what is for sale and at what price (Phase 3/4). The client never derives a price from them.
- **As built (step 2.9):** `tools/osm-pipeline/src/property.ts` (pure). `use`: religious/historic/public and every landmarks.json entry → landmark; commercial/retail/hotel → retail; residential; office; industrial and unknown → other. `el` (eligible): residential, retail, office and the generic `other` lot (`building=yes`, GDD §4 "generic purchasable lot"); never landmarks or industry. `fr` (frontage): the longest footprint edge whose midpoint is within road width / 2 + 8 m of a trunk/primary/secondary/tertiary centreline and runs within 25° of it (segment grid, 250 m cells). `ld`: metres from the centroid to the nearest landmark centroid (0 for landmarks, capped at 5 km, null when the region has none). **Chunk schema 5** adds per building after the landmark spec: use (string), frontage (u16 dm), landmark distance (u16 m, 65535 = none), flags (u8, bit 0 eligible). Manifest stats `uses`, `eligible`, `with_frontage`. Client: `BuildingRecord.use/frontage_m/landmark_dist_m/eligible` → `PropertyInfo.facts_line()` ("Kullanım: Ticaret · Cadde cephesi 11 m · Simge yapıya 47 m") and `sale_line()` ("Satışa uygun tür (karar sunucuda)" / "Bu tür satışa kapalı" / "Simge yapı · satılık değil"); buy stays disabled. Peninsula: 579 residential, 257 retail, 24 office, 763 landmark, 29 288 other; **30 141 of 30 911 eligible by type (97.5 %)** because 95 % of OSM buildings are plain `building=yes`, so type alone cannot give the GDD §3 target of well under half: the curated share has to come from server-side district rules (Phase 3). 5 778 buildings have main-road frontage. Chunk data 2.48 → 2.75 MB.

### 13.9 Better heights and categories
- Candidates, checked for licence compatibility with ODbL before use: Overture Maps buildings (heights from several sources), Istanbul municipal open data (data.ibb.gov.tr; only district-level building counts found so far), manual curation for the peninsula's main streets. Step 2.10 is a short research spike with a recommendation; no import without Kaan's decision.
- **Result (step 2.10):** see `docs/HEIGHT_SOURCES.md`. Google Open Buildings 2.5D does not cover Turkey; Microsoft ML footprints have no confirmed heights for Turkey; İBB data is per neighbourhood (floor bands), not per building; Overture is ODbL and mostly OSM here. Recommended order: OSM POI nodes inside footprints for categories, İBB neighbourhood floor distributions for default heights, manual curation, Overture spike later.
- **As built (Kaan's pick, 14 Dec 2026: OSM POIs + İBB floor distribution):** query adds `node[shop]`, `node[office]`, hotel-type `tourism` and café/restaurant/bank-type `amenity` nodes, and `relation[boundary=administrative][admin_level~8|9|10]`. `extractPois` + point-in-footprint: a building categorised `other` that contains a business node takes `classify(node tags)` (stat `poi_categorised`); tagged buildings keep their own category. `src/districts.ts`: `parseFloorCsv` (UTF-8 copy of the İBB CSV, district from `RegionConfig.ibb_district` = "FATİH"), `normName` (Turkish upper case, "Mahallesi"/spaces/punctuation removed, so "Sultanahmet Mahallesi" matches "SULTAN AHMET"), `floorsFor` (band by the mahalle's share, floor uniform in the band, both from the id hash). Applies to buildings with no height/levels, ≥ 40 m², in residential/commercial/office/retail/hotel/other; height = floors × 3.2 m + 0.8 m; `lv` stays unknown (an estimate is not shown as a fact); height source `district`, stat `districts_used`. Manifest `attribution` becomes "© OpenStreetMap contributors · İBB Açık Veri" when used; `AttributionLabel` shows the manifest text (always keeping the OSM credit). Licence: İBB Açık Veri Lisansı 1.0 (commercial use, attribution), see `tools/osm-pipeline/data/README.md`.

### 13.11 Context districts around the region (asked by Kaan 14 Dec 2026)
Kaan: the map must not end at the region edge; the other districts are shown, slightly darkened and disabled.
- **Data.** A region may name a `context.bbox` (historical_peninsula: lat 40.980–41.055, lon 28.895–29.030: Beyoğlu/Karaköy, Üsküdar, Zeytinburnu side and the sea between). `node fetch.ts --region <id> --context` takes a **light snapshot** (buildings, coastline, park/garden/forest/cemetery/water areas; no roads, POIs or point features) into `raw/<id>.context.osm.json.gz`; the `OSM snapshot` workflow fetches it after the main one (allowed to fail without stopping the build).
- **Build** (`src/context.ts`, pure): the ordinary pipeline runs over the context bbox, then everything the region draws is removed: buildings and areas whose centroid is in the region (bbox and mask), buildings under 40 m², roads and points, and the part of the sea inside the region bbox (the region's own sea stops at its bbox, §13.1; `rectMinus` cuts the bbox out of each sea piece). What is left becomes far-tile records (§13.4 "ICL1" format, same code; the tile size is in the header) in **2 km tiles (8 × 8 chunks) with ≤ 5 k building triangles each**, written to `context/<I>_<J>.bin` and listed in `manifest.context` (bbox, snapshot, buildings, tiles). Without a context snapshot the manifest has no `context` and nothing changes. The manifest also carries the region mask in metres (`mask_m`, ≤ 32 points).
- **Client.** `MapManager` streams context tiles with a third `ChunkStreamer` after the near chunks and far tiles are queued; load radius = far radius, at least 1500 m (`AppConfig.CONTEXT_MIN_RADIUS_M`) so the region edge shows its neighbours in close-up. One shared material (`MapMaterials.context_tile()`: the far-tile shader with `dim` = 1, colours 75 % greyed and 12 % darker; water keeps its colour, marked by UV2.y = 1, so the sea runs on across the region edge), no shadows. The ground shader greys and darkens the same way outside the region bbox and mask (`RegionGround` passes the rect and mask; point-in-polygon over ≤ 32 edges per pixel). Context is never picked: picking only searches near chunks (§13.3), so taps there do nothing. The low tier drops context (`QualitySettings.context_tiles`).
- **Budget.** Context counts against §13.10. Its worst case is full zoom-out with every context tile resident; the pipeline prints the total, and step 2.11 measures it on the iPhone. If it does not fit, the per-tile cap or the context bbox shrinks first.
- **As built (Kaan's snapshot 14 Dec 12:34Z, 6.4 MB gz):** 55 434 context buildings after the subtraction, **34 tiles, 368 KiB, 136 k triangles** (44 660 small buildings left out by the cap). The first build with 1 km tiles and 6 k each gave 108 tiles, 289 k triangles and 159 draw calls at full zoom-out; 2 km tiles brought that to **112 draw calls and 429 k triangles** (293 k far + 136 k context) in the container: still over §13.10 (100 / 300 k) at full zoom-out only. Default zoom: +23 k context triangles, 80 draw calls. Decision deferred to the iPhone Perf testi (step 2.11): the iPhone ran 293 k at 120 FPS; if the far view drops below 60 FPS, the context cap goes down first.
- **Map edge (Kaan, 14 Dec: "Haritanın dışına gidilemesin").** The camera never shows ground past the drawn map: `manifest.context.bounds_m` (the region bounds without context) is the camera's `view_bounds`. `CameraState` computes the axis-aligned box around the visible ground from zoom, yaw, pitch and the viewport aspect, first lowers the zoom until that box fits, then slides the focus so it stays inside. On the peninsula (context 11.3 × 8.3 km) a portrait iPhone can zoom out to ~2.2 km width at the default 45° yaw (it was 6 km). That covers most of the peninsula, not all of it. Full zoom-out is now 73 draw calls / ~400 k triangles in the container.
- **Later.** When a district opens for play (GDD §3, districts unlock one by one), it becomes a region of its own and leaves the context.

### 13.10 Phase 2 performance budgets (mid-range phone, full district)
- 60 FPS target, 30 FPS floor on the low tier.
- ≤ 100 draw calls and ≤ 300 k triangles at any zoom.
- ≤ 25 near chunks + ≤ 40 far tiles resident; resident map memory ≤ 150 MB.
- Chunk read + build ≤ 8 ms on a worker; attach ≤ 2 ms on the main thread.
- Map data in the app package ≤ 15 MB for the whole peninsula.

## 14. Phase 3 architecture: backend foundation (approved by Kaan 14 Dec 2026, PR 36)

Goal (ROADMAP Phase 3): the client shows **real server data** for properties, a player can sign in, and the server decides which buildings are purchasable. **Read-only:** no purchases, wallets, prices or any other client write path; those are Phase 4. Nothing in this section is "connected" until Kaan's Supabase project exists (§14.10); until then the client keeps showing "sunucu bağlı değil".

### 14.1 Hosting and runtime
- **Supabase only** (Kaan chose this hosting on 14 Dec 2026; one project, region Frankfurt `eu-central-1`, nearest to Istanbul): PostgreSQL with **PostGIS**, **Supabase Auth**, and **Edge Functions** for the API. One account, nothing else to host. Free plan to start; it pauses a project after 7 days without traffic (data kept, resume in the dashboard) and has a 500 MB database, far above what the peninsula needs (~31 k buildings, estimated < 50 MB with geometry). Paid plan before outside testers.
- **API = one TypeScript Edge Function** (`api`), written against the web-standard `Request`/`Response`, so the same code runs on **Deno** (Supabase Edge Functions) and on **Node 24** (tests, local dev). Runtime-specific code is a 10-line entry file per runtime.
- **Database driver:** [`postgres`](https://www.npmjs.com/package/postgres) (porsager/postgres) — the **only new dependency**, server only, itself has zero dependencies (CLAUDE.md: needs Kaan's OK). Imported as `postgres` on Node (`server/package.json`) and through an import map (`npm:postgres@3`) on Deno. Edge Functions connect through the Supabase transaction pooler (`SUPABASE_DB_URL`, `prepare: false`).
- **Alternative (not recommended now):** a Node API on a separate host (Render, Fly.io, Cloud Run) with the same Supabase database and auth. Same code (that is why handlers are web-standard); costs a second account and either money or cold starts. We can move there later without rewriting.

### 14.2 Repository layout
```
server/
  package.json            dependency: postgres (only); scripts: test, dev, import
  src/
    http/router.ts        tiny path router, JSON errors, CORS off (mobile client only)
    http/handlers/*.ts    one file per endpoint, pure: (req, ctx) → Response
    auth/jwt.ts           JWKS fetch + cache, ES256/RS256 verify with WebCrypto (no library)
    db/*.ts               typed queries (no ORM)
    curation/*.ts         pure share/score rules (§14.6)
    identity/*.ts         pure property matching rules (§14.5)
  supabase/
    config.toml
    migrations/*.sql      schema, RLS lock-down, grants (§14.3)
    functions/api/index.ts   Deno entry: Deno.serve(handle)
    functions/api/deno.json  the function's import map (postgres → npm:postgres@3), per Supabase's one-deno.json-per-function rule
  dev.ts                  Node entry for local runs and tests
  import.ts               CLI: buildings export → PostGIS (§14.4)
  test/*.test.ts          node:test; unit tests + integration tests against a real PostGIS
```
- `tools/osm-pipeline` stays zero-dependency; it only gains an export (§14.4).
- The Edge Function imports `server/src/` from outside `supabase/functions/`. Supabase supports this when deploying with `supabase functions deploy --use-api` (no Docker); the deploy workflow (step 3.7) uses that flag. If it ever stops working, the fallback is to move `src/` to `supabase/functions/_shared/`, with no code changes. The import lives in `server/` because it needs the database driver.

### 14.3 Database
Two kinds of tables, kept apart for ODbL (§10 R7): **map data** (derived from OSM, schema `map`) and **game data** (ours, schema `game`). Neither schema is exposed through Supabase's auto-generated Data API; **RLS is enabled on every table with no policies**, so the publishable key and player JWTs cannot read or write any table directly. Only the API's database role reads them.

| Table | Kind | Columns (main) |
|---|---|---|
| `map.snapshots` | map | `snapshot_id`, `region`, `osm_timestamp`, `pipeline_version`, `imported_at`, `stats jsonb` |
| `map.buildings` | map | `snapshot_id`, `building_id` (`w123`/`r456`, as in chunks), `geom geometry(MultiPolygon,4326)`, `centroid`, `area_m2`, `category`, `use`, `frontage_m`, `landmark_dist_m`, `height_m`, `eligible`, `mahalle_id`, `chunk_i`, `chunk_j`, `name`, `address` |
| `map.mahalleler` | map | `mahalle_id`, `name`, `district_name` (FATİH), `geom` (from the OSM admin_level 8–10 boundaries already in the snapshot) |
| `game.properties` | game | `property_id uuid` (generated by the server), `geom` (footprint snapshot at creation), `created_snapshot`, `retired_snapshot`, `retired_reason` |
| `game.property_buildings` | game | `property_id`, `snapshot_id`, `building_id`, `match` (`same_id` / `geometry` / `new`), `iou` |
| `game.zones` | game | `zone_id`, `name`, `mahalle_ids[]`, `state` (`closed` / `open`), `opened_at`, `target_share` |
| `game.property_curation` | game | `property_id`, `listing` (`for_sale` / `not_for_sale` / `landmark` / `zone_closed`), `score`, `reason`, `curation_run` |
| `game.curation_overrides` | game | `building_id` or `property_id`, `force` (`for_sale` / `not_for_sale` / `landmark`), `note` — from a committed CSV (§14.6) |
| `game.players` | game | `user_id` (= Supabase `auth.users.id`), `created_at`, `last_seen_at`, `display_name` (null in Phase 3) |

**As built (3.2):** buildings link to mahalleler by `mahalle_key` (the pipeline's normalised name, stable across snapshots), zones list `mahalle_keys`; the API role is `icitylive_api` (no login), entered per request with `set local role` inside a transaction, so it works through the transaction pooler. Phase 4 adds `game.ownership`, wallets and the ledger; the shape above leaves room (`property_id` is the only key they reference). Migrations are plain SQL in `server/supabase/migrations/`, applied with the Supabase CLI; CI applies them to a throwaway PostGIS and runs the tests against it.

### 14.4 Import (OSM snapshot → PostGIS)
- **Pipeline export (zero deps):** `node build.ts --region <id> --export-buildings` also writes `tools/osm-pipeline/out/<id>.buildings.ndjson.gz` (gitignored): one line per building with WGS84 rings, the same `building_id`, category, use, frontage, landmark distance, height, eligible flag, mahalle name and chunk index, plus a header line (region, snapshot timestamp, pipeline version). Lat/lon, not chunk-local metres, so PostGIS gets real geometry. Same code path as the chunks, so the ids and facts match the client exactly.
- **Import (`server/import.ts`):** reads that file, writes `map.snapshots` + `map.buildings` + `map.mahalleler` in one transaction (COPY in batches), then runs identity matching (§14.5) and curation (§14.6) and prints a report (counts per mahalle, matched/new/retired). Idempotent: importing the same snapshot twice changes nothing.
- **As built (3.3):** see ROADMAP 3.3. Building ids keep the pipeline's multipolygon part suffix (`r123_1`); `frontage_m` is stored as null when the building has no main-road frontage. Mahalle polygons go through `ST_MakeValid` (OSM boundaries are sometimes slightly invalid); building footprints are stored as exported.
- **Where it runs:** a manual GitHub Actions workflow `Backend import` (inputs: region) that builds the export from the committed raw snapshot and imports it, using the database secret (§14.10). Kaan does not need to run anything locally.

### 14.5 Stable `property_id` (identity across OSM edits)
OSM ids change when mappers split, merge or redraw buildings (§10 R6), so ownership (Phase 4) hangs on `property_id`, never on `building_id`.
- **First import:** every building gets a new `property_id` (as built: all buildings, so any tap has an answer; curation decides what is for sale); the footprint is stored on the property.
- **Re-import of a newer snapshot**, per building, in order:
  1. same `building_id` and footprint **IoU ≥ 0.5** with the property's footprint → same property (`same_id`);
  2. otherwise the unmatched property with the largest overlap if **IoU ≥ 0.6** → same property (`geometry`; covers re-drawn buildings with a new id);
  3. otherwise a **new** property.
  Properties left unmatched are **retired**, never deleted (`retired_reason`: `demolished`, `split`, `merged`). From Phase 4 on, a retired property that has an owner goes to a manual-review list instead of disappearing.
- Matching is a pure function (`identity/match.ts`, tested on synthetic split/merge/redraw cases); PostGIS only supplies candidate pairs (`ST_Intersects` + areas).
- **The client never stores `property_id`s in map data** (§3 rule 1): it asks the server per chunk (§14.7), so the mapping can change without a client update.

### 14.6 Curation: which buildings are purchasable
GDD §3: the whole city is visible, but only a selected share is for sale, opened district by district, and landmarks are never for sale. Today 97.5 % of the peninsula is eligible by type (§13.8), so the share comes from server rules:
- **Zones** are groups of mahalleler. A building in a `closed` zone is `zone_closed` ("Yakında açılacak"). **Proposed first zone: "Sultanahmet"** = the mahalleler of the PoC area (Sultan Ahmet, Binbirdirek, Alemdar, Cankurtaran, Küçük Ayasofya, Mollafenari, Mimar Kemalettin and neighbours; ~3 100 buildings). The rest of the peninsula is visible but closed; Kaan opens more zones by changing one row (no client update).
- **Landmark grounds** (decided by Kaan 14 Dec 2026): buildings inside the OSM area of a palace, museum, mosque complex, school, hospital and similar (`src/sites.ts`) are landmarks too, so Topkapı's outbuildings or a külliye's medrese are never for sale.
- **Never for sale:** `use = landmark` (mosques, churches, museums, schools, hospitals, landmarks.json), industry, footprints < 40 m² or > 5 000 m², buildings without an address-able shape (area/perimeter checks). These get `landmark` or `not_for_sale`.
- **The rest is ranked** in each mahalle by a score that favours playable lots: main-street frontage, near-but-not-on a landmark, mid-size footprint (80–1 500 m²), a deterministic hash term so the pick looks natural; the top **`target_share` of all buildings in the mahalle** (proposed **35 %**, GDD: well under half) become `for_sale`, the others `not_for_sale`. Same input → same result.
- **Overrides:** `server/curation/overrides.csv` (committed; `building_id,force,note`) beats the rules, for hand fixes Kaan spots on the map.
- **As built (3.5):** zones and overrides live in `server/curation/zones.json` and `overrides.csv` (reviewed in PRs, synced into `game.zones`/`game.curation_overrides` on every import run), so opening a zone is a one-line JSON change plus a `Backend import` run. The share counts all buildings of the mahalle (landmarks included). Listing reasons: `override`, `landmark`, `no_zone`, `zone_closed`, `type`, `too_small`, `too_large`, `ranked`, `below_share`.
- Re-running curation never takes a building away from an owner (Phase 4: owned properties keep `owned` regardless of rules). **As built (4.3):** they stay `for_sale` with reason `owned` and count towards the share; the API shows them as owned from `game.ownership` (§15.6).
- Pure scoring and selection in `curation/*.ts` with unit tests; the import prints the resulting share per mahalle so the < 50 % target is checked on every run.

### 14.7 API (read-only, REST/JSON, `/v1`)
All endpoints except `health` require `Authorization: Bearer <Supabase access token>` (anonymous players included). Responses are JSON with `Cache-Control`/`ETag` where useful.
```
GET /v1/health                                  → {ok, snapshot, version}
GET /v1/me                                      → {user_id, is_anonymous, created_at, online, online_window_s}  (upserts game.players.last_seen_at: a server-side bookkeeping write, not economy; the client calls it once a minute as a heartbeat, and `online` counts players seen in the last 300 s)
GET /v1/zones                                   → [{zone_id, name, state, for_sale, buildings}]
GET /v1/regions/{region}/chunks/{i}_{j}         → {snapshot, items: [{building_id, property_id, listing}]}   (ETag per chunk + curation run)
GET /v1/properties/{property_id}                → PropertyInfo
```
**As built (3.6):** `/v1/health` → `{ok, version, db, snapshots: [{region, snapshot_id, osm_timestamp}]}`; `/v1/zones` → `{zones: [{zone_id, region, name, state, opened_at, for_sale, buildings}]}`; chunk overlay → `{region, chunk, snapshot, items}`; `PropertyInfo` also carries `region` and `mahalle {key, name}`, and `facts` adds `name`/`address`.

`PropertyInfo` (Phase 3): `property_id`, `building_id`, `zone {id, name, state}`, `mahalle`, `listing`, `owner: null`, `price: null`, `facts {category, use, area_m2, frontage_m, landmark_dist_m, height_m}`. `owner` and `price` are present and **null** on purpose: price needs the GDD §8 formula and currency decision, ownership needs Phase 4. Errors: `401 unauthenticated`, `404 not_found`, `503 db_unavailable`.
- **JWT verification in our code**, not only at the gateway: the key set is fetched from `<SUPABASE_URL>/auth/v1/.well-known/jwks.json` (asymmetric signing keys, which Kaan turns on, §14.10), cached 10 min, verified with WebCrypto; `aud = authenticated`, `exp`, issuer checked. Unit tests use a locally generated key pair.
- Rate limiting: not in Phase 3 (read-only, small user base); noted in risks for Phase 4.

### 14.8 Client
- **`AuthService`** (autoload-free `RefCounted` + a small node for HTTP): on first launch signs in **anonymously** through the Supabase Auth REST API (no SDK, `HTTPRequest`), keeps the refresh token in `user://auth.cfg`, refreshes before expiry. A small "Hesap" sheet shows the state and offers **"E-posta ile kaydet"** (email + 8-digit code, links the anonymous account so it survives a reinstall). Sign in with Apple/Google later (Apple requires Sign in with Apple once any social login exists).
- **`ApiClient`**: `HTTPRequest` wrapper, adds the bearer token, parses JSON, maps errors; no retries in hot paths.
- **`BackendPropertySource`** implements `PropertySource`: when a chunk becomes resident it asks for that chunk's overlay (§14.7, cached by ETag); on tap it maps `building_id → property_id` from the overlay and fetches `PropertyInfo`. The panel shows the server's listing: "Satılık (satın alma yakında)", "Satışa kapalı", "Simge yapı · satılık değil", "Bölge yakında açılacak". Buy stays disabled. **Offline or not configured → `MapDerivedPropertySource`** exactly as today; no invented data.
- **Configuration:** `SUPABASE_URL` and the **publishable key** (public by design; it cannot read any table, §14.3) come from GitHub repository *variables* and are written into the build by CI, like `build_info.json`. Without them the client behaves as now. The secret key and database password never reach the client or the repo.
- **Top bar (Kaan's design, 14 Dec):** `TopHud`: avatar with initials (guest "M"; otherwise from the email's name part until players have a name), Akçe and Lale pills ("—" until the wallet exists), settings card (Hesap, Grafik, Perf testi; the old top-right buttons are hidden), the mahalle at the screen centre (`MahalleLocator` over the region's `mahalleler.json`, written by the pipeline: OSM admin_level 8 outlines, 5 m simplified, "Mahallesi" dropped, district from `ibb_district`) and the online count from the `/v1/me` heartbeat ("—" offline). Build/debug text moved to the bottom left.
- **OTP email:** sent through custom SMTP (for now Kaan's Gmail, ~500 mails/day; a proper sender domain before launch). The "Change email address" template must contain `{{ .Token }}` because the app asks for the code (8 digits: Auth → Email → "Email OTP Length"; the client constant is `WelcomePage.CODE_LENGTH`, and "Doğrula" accepts 6–10 digits); the designed template is `server/supabase/templates/email_change.html` (logo `docs/brand/email/`), pasted into the dashboard.
- **As built (3.8/3.9):** the lookup is `BackendPropertyLookup`, called by `PropertyService` after the map-derived info is shown (two emits: "loading", then the server listing); overlays are fetched lazily on the first tap in a chunk, cached by ETag. Step 3.10: `ForSaleMarkers` fetches each chunk's overlay when the chunk loads (304 afterwards) and outlines for-sale buildings in yellow with "Satılık" tags near the screen centre, one draw call per chunk that has any. `client/backend.json` is gitignored and written only by CI.
- No rendering changes in Phase 3's core; a "for sale" tint on the map is optional step 3.10 after Phase 2's rendering work has merged.

### 14.9 Testing
- **Unit (node:test):** router, JWT verify (good/expired/wrong audience/wrong key/unknown kid), identity matching, curation scoring/selection, export format.
- **Integration (node:test + real PostGIS):** CI job with PostgreSQL 16 + PostGIS from the runner's Ubuntu packages (until 16 Dec 2026 a `postgis/postgis` service container; Docker Hub rate-limits anonymous pulls): apply migrations, import a fixture snapshot, re-import an edited fixture (split/merge/redraw), call every endpoint through the Node entry. Also checks that the `anon` and `authenticated` roles **cannot** select or write any `map`/`game` table (RLS lock-down test).
- **Client (GUT):** `ApiClient` response parsing, `BackendPropertySource` overlay mapping and offline fallback, auth token refresh timing (pure parts); HTTP itself is behind an interface so tests inject canned responses (a `Mock*` named test double, used in tests only).
- **Edge Function:** a deploy smoke test in the deploy workflow (`GET /v1/health`).

### 14.10 What Kaan creates (credentials stay out of the public repo)
1. A **Supabase** account and one project (region Frankfurt, free plan), name e.g. `icitylive`. Note the database password.
2. In the project: Authentication → **enable anonymous sign-ins** and email (OTP code); Project Settings → JWT → **switch to asymmetric signing keys** (new projects may already use them).
3. GitHub repo **secrets** (Settings → Secrets → Actions): `SUPABASE_ACCESS_TOKEN` (personal access token, for the CLI), `SUPABASE_PROJECT_REF`, `SUPABASE_DB_PASSWORD`, `SUPABASE_DB_URL` (session pooler connection string with the password, for the import).
4. GitHub repo **variables**: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` (public by design).
5. Approve the `postgres` npm dependency (server only) and the official Supabase CLI in workflows.
Everything up to step 3.6 is built and tested against a local/CI PostGIS without these; they are needed from step 3.7 (deploy).

### 14.11 Phase 3 risks
- **Free-plan pause** after 7 idle days: the client must show "sunucuya ulaşılamıyor" cleanly (same fallback as offline). Paid plan before outside testers.
- **ODbL:** OSM-derived tables stay separate from game tables (§14.3); legal review before launch stays open (R7).
- **Anonymous accounts** are lost on reinstall unless linked by email: the Hesap sheet says so.
- **Edge Function limits** (CPU time per request, cold starts): endpoints are single indexed queries; if limits bite, the same code moves to a Node host (§14.1).
- **Abuse:** no writes in Phase 3; rate limits and request signing come with purchases in Phase 4.

## 15. Phase 4 architecture: ownership and economy core (approved by Kaan 14 Dec 2026, PR 46)

Goal (ROADMAP Phase 4): a player can **buy** a for-sale building with the soft currency **Akçe**, owns it alone, earns **income** that keeps accruing while the app is closed (up to a cap) and brings it in with **"Topla"**. The server is the only writer of money and ownership; every change is atomic, idempotent and recorded in a double-entry ledger. Builds on §14 (same Supabase project, same `api` Edge Function, same `icitylive_api` role). Replaces the sketch in §9.

**Out of scope for Phase 4:** businesses, upgrades and active income (Phase 5); player-to-player sales, trading, visits (Phase 6); selling back to the game; real-money purchases and a premium currency (needs legal review, R12); dynamic market prices.

### 15.1 Currency (GDD §8.3, proposal)
- **One soft currency, Akçe**, stored as a whole number (`bigint`, no fractions, no floats anywhere in money code). Shown with thousands separators ("12.500 Akçe").
- **No premium currency and no real money in Phase 4.** "Lale" stays a reserved name; adding it later is a second wallet row and a second account type, nothing in this design blocks it.
- **Starting grant:** every player gets **50 000 Akçe** once, on the first `/v1/me`, as a ledger transaction with a fixed idempotency key (`starting_grant`). Enough for two or three ordinary buildings, so the first purchase happens in the first minute.

### 15.2 Price formula (GDD §8.2, proposal; inputs decided by Kaan in GDD §3)
List price of a for-sale property, computed by the server from the facts already in `map.buildings`:
```
size      = clamp(area_m2, 40, 1500)
frontage  = 1 + 0.5 × min(frontage_m or 0, 30) / 30                 → 1.00 … 1.50 (main-street frontage)
landmark  = 1 + 0.5 × clamp((300 − landmark_dist_m) / 270, 0, 1)   → 1.00 … 1.50 (closer = dearer, full bonus from 30 m)
zone      = zone.price_factor (zones.json, default 1.0)
price     = round_3_significant(100 × size × frontage × landmark × zone)    [Akçe]
```
- Examples: a 120 m² back-street house ≈ 12 000; a 150 m² house with 30 m of main-street frontage 100 m from Ayasofya ≈ 15 000 × 1.5 × 1.37 ≈ 30 800; a 1 500 m² hotel on Divanyolu next to a mosque ≈ 338 000.
- **Static in Phase 4:** prices are recomputed only when curation runs (import or config change), stored with the curation run, and quoted to the client. A purchase must send the price it showed (`expected_price`); if the server's price differs, it answers `409 price_changed` with the new price.
- Height is not an input (GDD §3 names frontage, landmark proximity and footprint); floors arrive as upgrades in Phase 5.
- **As built (4.1):** `src/economy/price.ts`; measured on the 1 172 for-sale Sultanahmet buildings: median 21 600 Akçe, 5 950–333 000 (ROADMAP 4.1). `node economy_report.ts <export>` prints the distribution for any config change.
- All constants live in **`server/economy/config.json`** (versioned, reviewed in PRs, `economy_version` stored on every price and ledger row), so Kaan tunes numbers without code changes.

### 15.3 Income and "Topla" (GDD §8.5, proposal)
- Each owned property earns **`income_per_hour = round(price × 0.005 × category_factor)`** Akçe (0.5 % of its price per hour → it pays for itself in about 8 days of accrual). `category_factor`: hotel 1.2, commercial/retail 1.1, office 1.0, residential 0.9, other 0.8 (config).
- Income **accrues by server time** from `last_collected_at`, capped at **8 hours** per property ("depo doldu"). The client never sends a time or an amount.
- **"Topla"** collects all owned properties in one call: for each, `earned = floor(rate × min(now − last_collected_at, cap) / 1 h)`, one ledger transaction for the total, `last_collected_at = now` for every property collected. A collect with nothing earned is a no-op.
- The client shows the pending amount ticking up locally from the rates the server sent (display only) and replaces it with the server's numbers after every call.
- Active boosts, upkeep and other sinks come with businesses in Phase 5; until then purchases are the only sink (noted in §15.9).

### 15.4 Data model (new migration, schema `game`)
| Table | Purpose / main columns |
|---|---|
| `game.property_prices` | `property_id`, `curation_run`, `price`, `income_per_hour`, `economy_version`; written by curation for `for_sale` properties (and kept for owned ones) |
| `game.ownership` | `property_id` **PK** (one owner, enforced by the database), `owner_id` → `game.players`, `acquired_at`, `price_paid`, `purchase_tx`, `income_per_hour`, `last_collected_at` |
| `game.wallets` | `user_id` PK, `balance bigint check (balance >= 0)`, `updated_at`; a cache of the ledger, updated in the same transaction |
| `game.ledger_tx` | `tx_id uuid`, `user_id`, `kind` (`grant` / `purchase` / `income` / `admin`), `idempotency_key`, `request jsonb`, `result jsonb`, `created_at`, `economy_version`; **unique (`user_id`, `idempotency_key`)** |
| `game.ledger_postings` | `tx_id`, `account` (`player:<uuid>`, `system:grants`, `system:sales`, `system:income`), `amount bigint`; the postings of a transaction always sum to 0 (checked by a deferred constraint trigger) |
| `game.ownership_events` | append-only audit: `property_id`, `owner_id`, `event` (`acquired`, `retired_review`), `tx_id`, `at` |

- Ownership references **`property_id` only** (§14.5). A re-import that retires an owned property puts it on a manual-review list (`ownership_events.retired_review`) instead of removing it; curation never changes the listing of an owned property (it shows as `owned`).
- **Write path through database functions only:** `game.grant_starting(user)`, `game.purchase(user, property, expected_price, key)`, `game.collect(user, key)` are `security definer` PL/pgSQL functions owned by a dedicated role. `icitylive_api` gets `execute` on them and **no** insert/update/delete on wallets, ledger or ownership. So even a bug in the TypeScript layer cannot write a balance directly, and each operation is one round trip through the transaction pooler. RLS stays on with no policies; `anon`/`authenticated` still reach nothing.

- **As built (4.2):** also `game.economy_versions` (the config file copied in by the import run; functions read the newest row, never numbers from a request) and `game.rate_counters`. Functions return `{ok: true, …}` or `{ok: false, error}` instead of raising, so the rate counter survives a refused call; the API maps codes to HTTP in 4.4. `ledger_tx.user_id` is not a foreign key (the ledger outlives deleted accounts); a wallet and ownership rows go with their player.

### 15.5 Purchase (atomic and idempotent)
`game.purchase` in one transaction:
0. (As built) lock the buyer's wallet row first, then check the key, so two identical requests at once also replay instead of racing.
1. If a `ledger_tx` with this (`user_id`, `idempotency_key`) exists, return its stored `result` (a retried request never charges twice; same key with a different property → `409 idempotency_conflict`).
2. Lock the buyer's wallet row (`select … for update`), so one player's requests run one after another.
3. The property must be `for_sale` in the current curation run, in an `open` zone and not retired → else `409 not_for_sale`.
4. Current price ≠ `expected_price` → `409 price_changed` (with the price).
5. Balance < price → `402 insufficient_funds`.
6. `insert into game.ownership … on conflict (property_id) do nothing`; no row inserted → `409 already_owned` (two buyers at once: exactly one wins, the other pays nothing).
7. Postings `player:<uid> −price`, `system:sales +price`; wallet update; ownership event; store and return `result` = `{property, wallet}`.
- Failures that happen before step 6 are not recorded as transactions, so the player can retry the same key after topping up.
- Limits: at most **20 owned properties per player** in Phase 4 (config; keeps early players from buying a whole mahalle) → `409 limit_reached`.

### 15.6 API additions (`/v1`, all need the bearer token)
```
GET  /v1/me                                 + {wallet: {balance}} ; first call creates the player and the starting grant
GET  /v1/me/wallet                          → {balance, pending, cap_hours, income_per_hour, full_at, properties: n}
GET  /v1/me/properties                      → [{property_id, building_id, region, chunk, price_paid, income_per_hour, pending, full_at}]
POST /v1/properties/{property_id}/purchase  body {expected_price, idempotency_key}
     → 200 {property, wallet} | 402 insufficient_funds | 409 price_changed | already_owned | not_for_sale | limit_reached | idempotency_conflict
POST /v1/me/collect                         body {idempotency_key} → 200 {collected, wallet}
```
- `PropertyInfo` gains `price` (number when for sale, else null), `income_per_hour`, and `owner` = `{is_me: bool}` or null (no names: `display_name` stays null until Phase 6).
- Chunk overlays add `listing: "owned"` with `mine: true|false`; the overlay ETag adds the chunk's latest ownership change, so a purchase shows up on the next tap/refresh.
- **Idempotency keys** are UUIDs made by the client per user action and reused on retry.
- **As built (4.4):** error bodies are `{error: {code, message, …details}}` (`price` on `price_changed`; `price`, `balance` on `insufficient_funds`; `limit` on `limit_reached`). Purchase answers `{property: {property_id, price, income_per_hour, owner}, replayed, wallet: {balance}}`, collect `{collected, properties, replayed, wallet}`, wallet `{balance, pending, income_per_hour, cap_hours, properties, full_at, server_time}`. Every economy call first makes sure the player and the starting grant exist. A database without an economy config (before the first Phase 4 import) answers `/v1/me` with balance 0 and the write endpoints with 503 `economy_unavailable`.
- **Rate limit:** at most 30 write calls per player per minute, counted in the write functions (`game.rate_counters`) → `429 rate_limited`. Request signing is not needed: every write is tied to the verified JWT and checked by the server.

### 15.7 Client
- **`WalletService`** (`RefCounted` + `ApiClient`): balance, pending, rates; refreshes on launch, on resume from background and after each write; ticks the pending number locally for display only.
- **HUD top bar** (portrait, final-mockup style): Akçe balance and a **"Topla"** button with the pending amount (disabled when 0; a full store shows "Dolu").
- **Panel:** price and hourly income for `for_sale` buildings; **"Satın al"** enabled only when signed in, online and for sale; a confirm sheet ("12.500 Akçe ile satın al?"); results mapped to Turkish messages (yetersiz bakiye, fiyat değişti → show new price, başkası aldı). Owned: "Sahibi: Sen", hourly income, pending; someone else's: "Sahibi: bir oyuncu".
- **"Mülklerim"** sheet: list of owned buildings with income and "Odakla".
- **Map:** owned buildings get their own marker colour next to the for-sale tint (§14, PR 45): mine and others' differ.
- Offline or not configured: everything economic is hidden or disabled with "sunucuya bağlı değil"; no cached balance is ever presented as current.
- **As built (4.5–4.7):** `WalletState`/`WalletService` (`src/economy/`), the Akçe pill and "Topla" button live in the top bar from PR 50; buying is a two-tap confirm in the panel ("Satın al" → "Onayla") through `PurchaseService`; "Mülklerim" is an entry of the top bar's settings card; owned outlines are green (mine) and slate (others) next to the yellow for-sale outline.

### 15.8 Testing
- **Pure (node:test):** price and income formulas (examples above, clamps, rounding), collect maths at the cap, config validation.
- **PostGIS integration:** purchase happy path; `price_changed`, `insufficient_funds`, `not_for_sale`, `limit_reached`; **two concurrent buyers → one owner, one charge**; **same key twice (also concurrently) → one charge, same result**; concurrent collects → paid once; every transaction's postings sum to 0; wallet = sum of postings for every player; `icitylive_api` cannot update wallets/ownership directly; `anon`/`authenticated` reach nothing; re-import keeps owners and flags retired owned properties.
- **Client (GUT):** wallet parsing and local tick, panel states for each listing/owner/error, idempotency key reused on retry (with `MockHttpTransport`).
- **Live check:** after deploy, a scripted purchase + collect on a test account against the real project, then the ledger check query.

### 15.9 Risks
- **Inflation:** income is the only faucet besides the grant, purchases the only sink; with a fixed building supply, money piles up. Fine for a test group; Phase 5 adds upkeep and upgrades as sinks. Numbers are config so they can be tuned after the first players.
- **Grant farming** with new anonymous accounts: harmless while nothing can be transferred between players; Phase 6 trading needs linked accounts.
- **Clock:** only database time (`now()`) is used; the client clock never matters.
- **Changing config** changes prices of unsold buildings only; owned buildings keep their `price_paid`; `income_per_hour` is fixed at purchase in Phase 4 (simple and predictable for players).
- **Free plan:** writes are tiny; the 7-day pause risk stays as in §14.11.

## 16. UI system (UI/UX pass, requested by Kaan 14 Dec 2026)

Kaan asked for a responsive, "iOS premium" UI built on the `game-ui-ux` / `godot-ui-control`
skills and the Claude-Code-Game-Studios UI rules (only the rules; its framework is not adopted).

- **Design tokens** live in `client/src/ui/ui_theme.gd` (`UiTheme`): brand navy `#1e3a6e`, coral
  `#f0485b`, teal `#21b0a4`, background `#f4f7fb`, 8 px spacing grid, radii 16/24/32, type scale
  20/24/28/34/40 on the 720 px wide canvas, touch targets at least 76 canvas px (about 42 pt).
  `UiTheme.build_theme()` is set on every Control under `$UI`; widgets use `style_button`,
  `card`, `sheet`, `pill`, `title_label`, `caption_label`. No hard-coded colours elsewhere.
- **Scaling and safe areas**: one policy, `canvas_items` + `expand` at 720×1280 (width stays 720
  on phones, grows on tablets). Everything that touches a screen edge reads
  `UiTheme.current_insets()` (DisplayServer safe area converted to canvas pixels) and re-lays out on
  `size_changed`. Cards and sheets are at most `CARD_MAX_W` (660) wide.
- **Top bar** (`TopHud`): rows inside the safe area; the location pill hugs its text but is capped
  by the room the other row-2 items leave (`TopHud.location_width`), with ellipsis, so the
  settings and "Topla" buttons can never be pushed off screen. The online pill drops the word
  "çevrimiçi" while "Topla" is shown.
- **Bottom tab bar** (`BottomNav`): Harita, Mülklerim, Profil, Ayarlar (Kaan's reference: icons
  only, the active tab is an amber pill with its label). Icons are SVGs from the Hugeicons free
  set (MIT, `client/assets/icons/hugeicons/`, licence file alongside). The active tab follows the
  open card. The property sheet docks on top of the bar; the OSM credit is lifted above both.
- **Building sheet** (`PropertyPanel`, Kaan's design 14 Dec): name left, status chip right
  (Satılık / Senin / Sahipli / Simge yapı, from the server; none offline), meta line
  (kind • floors • m² • address or mahalle), three equal cards Fiyat / Tahmini gelir / Turistik
  bölge, then "Satın al" with the Akçe coin, "Teklif ver" and an icon-only focus button. Turistik
  bölge is descriptive: "Evet · 120 m" within 300 m of a landmark (the price already includes the
  landmark bonus, §15); there is no tourist income bonus in the economy. "Teklif ver" says offers
  come with player trading (Phase 6) and doubles as "Vazgeç" while a purchase waits for "Onayla".
- **Pages** (all-screens mockup, Kaan 14 Dec): `client/src/ui/pages/`. `UiPage` is the
  full-screen base (title, optional back, header slot, scrolling body, safe area, clear of the tab
  bar); `UiKit` holds the shared widgets (grouped rows, segmented control, chips, stat tiles,
  switches, avatars, empty states); `PageStack` decides which page is open. The tab bar has five
  tabs: Harita (closes pages), Mülklerim, Pazar, Sohbet, Profil. Sıralama, İlçeler (İstanbul) and
  Ayarlar stack on Profil. Mülklerim shows server data only (`/v1/me/properties`, wallet) and the
  Phase 5 `business` field when present. Pazar, Sohbet and Sıralama are honest empty states until
  their systems exist (Phase 6). `PurchaseConfirm` is the "Satın almayı onayla" card (price and
  balance after; no deed fee because the economy has none). `WelcomePage` ("Şehre katıl") shows
  once per device with e-mail and guest only (Apple/Google sign-in not built).
  `UiFx.load_settings/save_settings` keep reduce-motion, haptics and the welcome flag in
  `user://ui.cfg`. Business screens (Phase 5) are built as `UiPage` subclasses by that phase.
- **Cards** (`UiTheme.frame_card`): modal cards under the top bar with a dimmed scrim; tapping the
  scrim closes the card. All cards, the scrim, the bars and the loading screen join
  `MapInputBlockers`.
- **Motion and haptics** (`UiFx`): press squish + light haptic tick, card pop-in, sheet slide-up, all
  ≤ 0.3 s, never blocking input; `UiFx.reduce_motion` skips them. The sheet slides by moving its
  offsets, not `position`, so it keeps fitting its content.
- **Navigation motion** (PR 62): `UiPage.open/close(Transition)`. Sub-pages PUSH in from the right
  while the page below drifts 30 % left and dims; Geri POPs them out to the right; tab changes
  crossfade (incoming page raised on top); the map fades in/out. Slides 0.36 s quint-out. Pages
  with a back button take an edge swipe (first 36 px) with the page below revealed underneath
  (`PageStack.below()`); it completes past 40 % of the width or on a quick flick. The tab bar's
  amber pill is drawn by the tab row and slides/stretches between tabs.
- **Building sheet gestures**: follows the finger; detents full and compact (name + meta line);
  release decided by `PropertyPanel.release_target`; pulling up rubber-bands by stretching the
  bottom margin; dismiss slides it down and clears the selection; tapping the grabber toggles.
- **Card exit**: `UiFx.pop_out` keeps a hidden `frame_card` drawn for 0.16 s while it shrinks and
  fades with its scrim. The loading logo is capped at min(60 % width, 34 % height) on tablets.
- **Loading, messages, spacing** (14 Dec 2026): lists show `UiKit.skeleton` placeholders (pulsing
  grey rows) on their first load instead of "Yükleniyor…" and keep stale rows while refreshing;
  the building sheet pulses its value cards while the server answers. Status and error lines go
  through `UiFx.show_text` (fade + slight lift in, instant clear). `UiTheme.page_side` is the one
  side inset for pages, the building sheet, the top bar and the tab bar. The welcome screen has a
  shader background (`src/ui/shaders/welcome_bg.gdshader`: gradient, drifting light, faint iso
  grid), rising Akçe coins at the sides, and a staged entrance (logo bounce + bob, wordmark
  letter by letter, card spring); all motion is skipped with reduce-motion.
- **Feedback banners, no jumping cards** (Kaan, 17 Dec 2026): a card never grows or shrinks
  because a feedback line appears. Results, hints and errors of the building sheet and the
  İşletme screen ("Geliştirme alındı!", "Satın alındı!", server refusals, two-tap prompts) go to
  `UiToast`: one top-level banner per host (outside every container), below the top bar, card
  width, green / red / navy with a Hugeicons mark, fading out after 2.4–6 s by text length; taps
  pass through. A text line that must stay in a card keeps a fixed height (the name card's hint).
- **Player name** (Kaan, 17 Dec 2026): "Oyuncu adı" in Profil and in Ayarlar → Hesap opens
  `NameSheet`, a modal `frame_card` instead of a field under the list: live initials avatar, one
  large field with an n/20 counter, a fixed-height hint that checks the server's rules while
  typing (§18.1: 3–20 characters, letters, digits, space, `_`, `.`; blocked words stay
  server-only), Vazgeç / Kaydet (spinner while saving, Enter saves), a banner on success.
- **Welcome / sign-in** (Kaan, 14 Dec 2026; a drawn mini city was rejected as "AI slop", our own
  logo required): `WelcomePage` lies over the real game map, which drifts slowly
  (`CameraController.rotate_by`, back to home on enter); soft gradients keep the logo
  (`assets/brand/splash.png`: app icon + wordmark) and the join card readable; the top bar is
  hidden until the player is in. "E-posta ile devam et" stays on the screen: e-mail → 8-digit
  code → verified → enter; the game is never entered from this path before the code is
  verified. A new e-mail is linked to the guest account (`start_email_link`/`verify_email_code`,
  type `email_change`); an e-mail that already has an account (`email_exists`) signs in to it
  with `AuthService.start_email_login`/`verify_email_login` (`/otp` with `create_user:false`,
  verify type `email`). The Supabase "Magic Link" template must contain `{{ .Token }}`.
- **Keyboard and scrolling** (iPhone feedback, PR 63): `KeyboardHelper` closes the keyboard on a
  tap outside the focused field and announces its height on `EventBus.keyboard_height_changed`;
  pages end at the keyboard and scroll the field into view, the building sheet rides on top of
  it. Page lists scroll under the tab bar with a tail spacer (`UiPage.tail_height`); cards and
  buttons in a page body pass drags up to the scroll (`scroll_friendly_filter`). See-through
  pages (İşletme: `see_through`, `fill_height`) crossfade instead of sliding, and the top bar
  only shows on the map. Pages are prebuilt one per frame after the map loads.
- **Start-up**: the boot splash (`application/boot_splash/*`) shows the iCityLive icon + wordmark
  (`client/assets/brand/splash.png`) on `#f4f7fb`; the iOS launch storyboard uses the same colour.
  `LoadingScreen` then repeats the same image at the same on-screen size, so the hand-over is
  invisible, and shows real progress (resident near chunks ÷ chunks needed for the first view;
  never faked), rotating tips and the OSM credit. It fades out when nothing near the camera is
  left to load, after at least 0.6 s and at most 20 s.
- **States**: every card shows loading ("Yükleniyor…"), empty and error text; colour is never the
  only signal (labels, icons and text accompany it).
- Not done yet: `tr()` localisation (all strings are Turkish literals), a reduce-motion setting in
  the UI, Dynamic Type. See `docs/KNOWN_ISSUES.md`.

## 17. Phase 5 architecture: businesses and upgrades (approved by Kaan 14 Dec 2026, PR 56)

Goal (ROADMAP Phase 5): the **playable core loop end to end** (GDD §5): buy a building → open a
business in it → collect offline income → play a short active event for extra income → spend on
upgrades and levels → buy more. The business screen follows the final-game mockup (second phone,
"Sur Kahvesi": header with type, level and street, "+3.100/sa" chip, navy "Sen yokken kazandın"
card with the store bar and "Topla", an event card "Turist kafilesi geldi … Başla", and the
"Geliştirmeler" list with prices). Builds on §15: same ledger, same write-through-functions rule,
same idempotency keys, numbers in config.

**Out of scope for Phase 5:** other players' businesses, visits, offers ("Teklif ver"), market
("Pazar"), chat ("Sohbet") and public business names (Phase 6); premium currency, real money,
player level/XP shown in the mockup's avatar badge (proposed for Phase 6, where levels matter to
other players); dynamic prices; staff, supply chains, closing or selling a business.

### 17.1 Business catalog (config, proposal)
New file **`server/economy/businesses.json`** next to `config.json`, versioned by the same
`economy_version` (bumped to 2) and copied into `game.economy_versions` by the import run, like
the Phase 4 config. Nothing about businesses is hard-coded in TypeScript, SQL or GDScript; the client
gets the catalog from the API.

| Type (id) | Turkish name | Allowed building categories | Income factor | Event |
|---|---|---|---|---|
| `kafe` | Kafe | commercial, retail, other | 1.30 | Turist kafilesi (siparişler) |
| `lokanta` | Lokanta | commercial, retail, other | 1.40 | Öğle kalabalığı |
| `hediyelik` | Hediyelik eşya | commercial, retail | 1.35 | Turist kafilesi |
| `pansiyon` | Pansiyon | residential, hotel, other | 1.25 | Check-in dalgası |
| `butik_otel` | Butik otel | hotel, residential (≥ 300 m²) | 1.50 | Check-in dalgası |
| `ofis` | Ofis / Tur acentesi | office, commercial | 1.20 | Tur rezervasyonu |

- A building **without** a business keeps earning its Phase 4 rent (`income_per_hour` at purchase,
  shown as "Kira"). Opening a business costs **`open_cost = 10 % × price_paid`** and multiplies the
  income by the type's factor. One business per building; the type cannot be changed in Phase 5.
- **Name:** the player types a name (2–24 characters, letters, digits, spaces and `'.-&`), default
  "<street> <type>" (e.g. "Sur Kahvesi" style). Checked by the server against a small blocked-word
  list; only the owner sees it in Phase 5, so moderation comes with Phase 6 visits.
- **Levels 1–5 ("Seviye"):** level `n → n+1` costs `price_paid × level_cost[n]`
  (0.15, 0.25, 0.40, 0.60) and gives the income multiplier `level_mult` (1.0, 1.25, 1.55, 1.9,
  2.3). A level also raises the store cap by 1 h (8 → 12 h at level 5).
- **Upgrades ("Geliştirmeler"):** 3 per type, each bought once, cost a share of `price_paid`
  (5–20 %), with one effect each: `income_pct` (e.g. Teras katı +18 %), `event_reward_pct`
  (Espresso makinesi +25 % event reward) or `cap_hours` (Çelik kasa +2 h); the mockup's Çini tabela becomes an `income_pct` upgrade (+10 %). Floors as upgrades
  (GDD §3 "kat/birim") are modelled as `income_pct` upgrades named after the floor ("Teras katı",
  "Üst kat odaları"). Each upgrade has an icon id from the Hugeicons set.

**Income of an owned property:**
```
base      = ownership.base_income_per_hour          (the Phase 4 rate, fixed at purchase)
business  = type.income_factor or 1.0 without a business
level     = level_mult[level]
upgrades  = 1 + Σ income_pct of bought upgrades
income_per_hour = round(base × business × level × upgrades)
cap_hours = 8 + (level − 1) + Σ cap_hours of bought upgrades
```
Payback targets the report in 5.1 checks: opening pays back in ≤ 1 day of accrual, each level and
upgrade in 2–4 days, so every purchase is worth it but the next building stays attractive.
- **As built (5.1):** `src/economy/business.ts`, catalog `economy/businesses.json`. The report showed
  that with the planned level costs (15/25/40/60 %) levelling beats buying, so a new player maxes the
  first building at once; the committed catalog uses **40/70/100/150 %** and an event reward of
  **2 h** instead (ROADMAP 5.1, chosen by Kaan 14 Dec 2026). Opening pays back in 33–99 h (median by
  type), levels in 7–30 days, upgrades in 4–9 days. Names: also `/` is allowed ("Ofis / Tur acentesi");
  blocked words match whole words only ("Klasik" is fine).

### 17.2 Changing a rate without losing income
Any change to a property's rate (open, level, upgrade) first **settles** that property: its
pending income (old rate, capped) is paid into the wallet in the same database transaction, as an
`income` posting of the same ledger transaction, and `last_collected_at = now()`. So the store
never mixes two rates and the collect maths of §15.3 stays a single multiplication.
`ownership.income_per_hour` and a new `ownership.cap_hours` are recomputed by the function and
stored; `base_income_per_hour` keeps the purchase-time rate.

### 17.3 Active income: events (server-timed, client-played)
The mockup's event card: "Turist kafilesi geldi · 2 dk içinde 3 sipariş hazırla · ödül 2× gelir".
- **Offer:** each business has `next_event_at`; when the server time passes it, reading the
  business shows an event (type-specific text). After an event ends (done, missed or expired)
  the next one is scheduled `60–180 min` later by the server (`random()` in the function, not the
  client). An offered event expires after 30 min unseen.
- **Play:** "Başla" → `start_event` stores `started_at`. The client runs the mini-game (tap order
  cards; each takes a short fill animation; 3–5 orders in 120 s). "Bitir" → `complete_event`.
- **Server checks** (the tapping itself cannot be verified, so the reward is bounded instead):
  `now − started_at` between `tasks × 4 s` (no instant bots) and `window + 15 s` grace; one
  completion per event; at most **8 rewarded events per player per day** (config).
- **Reward:** a fixed Akçe payout = **`reward_hours (1.0) × income_per_hour × (1 + event_reward_pct)`**,
  one `event` ledger transaction. ("2× gelir" in the mockup's copy becomes "+1 sa gelir", which is
  what it pays; a temporary 2× rate would break the single-rate store of §17.2.)
- Missing the window just reschedules; there is no penalty.
- **As built (5.3):** `game.refresh_events` / `start_event` / `complete_event` (migration
  `20261214180000_phase5_events.sql`). Offers are made lazily when the API reads the player's
  businesses; a new business gets its first event at once. The daily limit counts rewarded events
  since midnight Istanbul time. A `too_fast` completion keeps the event running (the client may retry
  with the same key); an expired one is closed as missed. Reward with the 5.1 numbers: 2 h of the
  property's income × (1 + event upgrades).

### 17.4 Map: income bubbles and per-building "Topla"
The first mockup phone shows "+1.240" bubbles over owned buildings. Owned buildings whose pending
income is at least 10 % of their cap get a small teal bubble with the amount (one quad per
bubble, same chunk pass as `ForSaleMarkers`, hidden at far zoom). Tapping it collects **that
building only**: `game.collect` gains an optional `property_id` (null = all, as in Phase 4).
The top bar's "Topla" stays the collect-all.

### 17.5 Data model (new migration, schema `game`)
| Table / change | Purpose / main columns |
|---|---|
| `game.ownership` + columns | `base_income_per_hour` (backfilled from `income_per_hour`), `cap_hours` (default 8) |
| `game.businesses` | `property_id` **PK** → `game.ownership` (one business per building), `owner_id`, `type`, `name`, `level` (1–5), `opened_at`, `next_event_at`, `economy_version` |
| `game.business_upgrades` | (`property_id`, `upgrade_id`) PK, `bought_at`, `tx_id` |
| `game.business_events` | `event_id uuid`, `property_id`, `kind`, `offered_at`, `expires_at`, `started_at`, `completed_at`, `status` (`offered` / `started` / `done` / `missed`), `reward`, `tx_id` |
| `game.ledger_tx.kind` | adds `business` (open), `upgrade` (level or upgrade), `event` |
| accounts | `system:business` (open + upgrades + levels sink), `system:events` (event faucet) |

- Write functions, `security definer`, same pattern as §15.4/§15.5 (lock the wallet row first, then
  the idempotency key, return `{ok, …}`): `game.open_business(user, property, type, name, expected_cost, key)`,
  `game.buy_upgrade(user, property, upgrade_id | 'level', expected_cost, key)`,
  `game.start_event(user, event_id, key)`, `game.complete_event(user, event_id, key)`,
  `game.collect(user, key, property default null)`. `expected_cost` works like `expected_price`
  (`409 price_changed`). All count against the 30 writes/min limit.
- Ownership rows keep `on delete restrict` for businesses; retiring an owned property (§15.4 review
  list) now also lists its business.
- **As built (5.2):** migration `20261214170000_phase5_businesses.sql`. The catalog is stored as the
  `businesses` key of the `game.economy_versions` row (economy_version 2, `mergeEconomy`). Formula
  functions in SQL (`game.share_cost`, `game.recompute_income`, `game.pending_of`) and `business.ts`
  both use whole hundredths and integer maths with half-up rounding, so a cost quoted by the API
  always equals the one charged. The business name is cleaned and checked by the API
  (`cleanBusinessName`); the database only bounds its length and refuses `<`, `>`, `"`, `\` and
  control characters. A write books one complete ledger row (charge + settled income) after the
  change is applied; error codes so far: `not_owner`, `business_exists`, `type_not_allowed`,
  `bad_name`, `no_business`, `unknown_upgrade`, `already_bought`, `max_level`, plus the Phase 4 ones.
- `ledger_check.ts` gains: business only on an owned property of the same owner, stored
  `income_per_hour` = formula of §17.1 for every property, events paid at most once.

### 17.6 API additions (`/v1`, bearer token)
```
GET  /v1/catalog/businesses                 → types, levels, upgrades (with costs as factors), event texts; ETag = economy_version
GET  /v1/me/properties                      + business {type, name, level, upgrades[], income_per_hour, cap_hours, event?}
GET  /v1/me/properties/{property_id}        → one property with its business, pending, full_at, next upgrade costs in Akçe, event
POST /v1/me/properties/{id}/business        body {type, name, expected_cost, idempotency_key}
POST /v1/me/properties/{id}/upgrade         body {upgrade: <id>|"level", expected_cost, idempotency_key}
POST /v1/me/properties/{id}/collect         body {idempotency_key}            (one building)
POST /v1/me/events/{event_id}/start         body {idempotency_key}
POST /v1/me/events/{event_id}/complete      body {idempotency_key} → {reward, wallet}
```
New error codes: 409 `business_exists`, `type_not_allowed`, `already_bought`, `max_level`,
`event_not_ready` / `event_expired` / `too_fast`, 422 `bad_name`, 429 `event_limit`.
- **As built (5.4):** also 403 `not_owner`, 409 `no_business`, `unknown_upgrade`, `event_done`.
  `GET /v1/me/properties/{id}` returns `costs` = `{open, level, upgrades: {id: cost}}` (only what
  can still be bought), `allowed_types`, `default_name`, `place`, `server_time`, `events_today` and
  `events_daily_limit`; the business write answers carry `{cost, settled, business, income_per_hour,
  cap_hours, wallet: {balance}}`. Event start takes no key (starting is idempotent by state).

### 17.7 Client
- **`BusinessCatalog`** (pure parse + cost/income helpers that mirror §17.1 for display only),
  **`BusinessService`** (`ApiClient`; open, upgrade, collect one, events; keeps idempotency keys per
  action like `PurchaseService`).
- **İşletme ekranı** (`BusinessSheet`, mockup phone 2): back button + "Mülklerim · n bina" pill and
  the Akçe pill on top; the camera flies to the building; sheet with name, "Kafe • Seviye 3 •
  street", rate chip, navy store card (time away, amount, store bar, "kasa dolmasına …", yellow
  "Topla"), the event card (dashed pink, "Başla" → mini-game overlay), "Geliştirmeler" rows (icon,
  name, effect line, navy price button; disabled with the reason when unaffordable or bought) and
  "Seviye atla". All with `UiTheme` tokens, `UiFx` motion and the states rule of §16.
- **İşletme aç** (owned building without business): type cards allowed for its category with
  factor and cost, name field with the default, confirm.
- **Mini-game** (`EventPlay`): full-screen card, order cards to tap, timer ring, "Bitir"; pure
  `EventRun` state for the timer and order logic (GUT-tested); the server decides the reward.
- **Entry points:** "Mülklerim" tab rows and the building sheet of an owned building open the
  business screen; map bubbles (§17.4).
- Offline: as §15.7, nothing economic is shown as current.

### 17.8 Testing
- **Pure (node:test):** catalog validation, income formula with every factor, cap hours, costs,
  name rules, event timing rules; report numbers (5.1).
- **PostGIS:** open/upgrade/level happy paths and each error; settle-on-change pays the old rate
  exactly once; concurrent upgrade + collect on one property → consistent; same key twice → one
  charge; event start/complete windows, `too_fast`, double complete, daily limit; ledger zero-sum
  and wallet = postings after all of it; API role still cannot write tables.
- **Client (GUT):** catalog parse, sheet states (no business / business / event / offline), costs
  disabled when unaffordable, `EventRun` timer, retry keeps the key (`MockHttpTransport`).

### 17.9 Risks
- **Event botting:** taps can't be proven; bounded by the minimum duration, one reward per event,
  60–180 min spacing and 8 per day. Worst case a bot earns 8 h of income a day more.
- **Inflation:** levels and upgrades are the new sinks (together ≈ 4× the building's price per
  building with the 5.1 costs); the report in 5.1 shows faucet vs sink per day for a typical player before numbers are
  stored. Upkeep is not proposed (punishes players who leave the app, against GDD pillar 3).
- **Catalog changes** after launch: bought upgrades and levels keep working; changed effects apply
  on the next rate change of that property (stored `income_per_hour`), never retroactively.
- **Tourist income bonus** (Kaan's open UI question, building sheet "Turistik bölge"): if decided, it
  becomes one more factor in §17.1 (`tourist` from landmark distance), stored like the others.

## 18. Phase 6 architecture: social multiplayer (decided 14 Dec 2026 while Kaan was away)

Goal (ROADMAP Phase 6): **two players can see each other, visit and trade safely.** Kaan's
instruction of 14 Dec 17:12 ("finish all phases, apply your recommended options, report at the
end") stands in for the usual plan review: every choice below is my recommendation and is listed
in the final report so Kaan can change it. Builds on §15 and §17: same ledger, writes only through
security-definer functions, idempotency keys, numbers in `server/economy/config.json`.

**Out of scope for Phase 6:** partnerships (shared ownership of a building; needs a split-income
model and its own UI, proposed for Phase 8), private messages, push notifications, Supabase
Realtime (chat polls), real money, dynamic prices beyond player listings, moderation tools for
staff (Phase 9 live ops; Phase 6 stores reports only).

### 18.1 Identity: display names and linked accounts
- `game.players.display_name` becomes the public name: 3–20 characters, letters, digits, space,
  `_`, `.`; the business-name blocked-word list applies; unique ignoring case
  (`players_name_lower` unique index). Set with `POST /v1/me/profile {display_name}`; changing it
  is free once, then every 7 days.
- Until a name is set the player is "Misafir" with a 4-digit suffix from the user id and cannot
  chat, list, offer or accept.
- **Trading needs a linked (email) account** (§15.9 grant farming): offers, listings and accepting
  offers check `game.players.linked`, which the API sets from the verified token's `is_anonymous`
  claim on every social call.
  Anonymous players can still visit, like and read chat.

### 18.2 Player level (XP) and net worth
- **XP** is earned server-side: 1 XP per 100 Akçe spent on buildings, businesses, levels and
  upgrades (purchases, opens, upgrades), plus 10 XP per completed event. Stored in
  `game.players.xp`, written only inside the same functions that book the spend.
- **Level** = floor(sqrt(xp / 50)) + 1 (level 2 at 50 XP, 5 at 800, 10 at 4 050, 20 at 18 050):
  pure function in TS and SQL; shown in the avatar badge and the leaderboard.
- **Net worth** = wallet balance + Σ price_paid of owned buildings + Σ Akçe spent on their
  business (open, levels, upgrades, from the ledger). Computed by `game.net_worth` view.

### 18.3 Visiting
- Tapping another player's building shows its owner's name and level, the business name, type and
  level (public), and "Ziyaret et": a read-only business screen (no store amount, no costs).
- **Beğen (like):** one like per player per building per Istanbul day; the owner gets a tip of
  1 % of the building's hourly income (min 1 Akçe) from `system:visits`, max 20 tips a day per
  owner. Visitors get nothing, so there is nothing to farm with alt accounts beyond the owner's
  small, capped tip (and likes need a display name).
- The likes count shows on the business screen ("124 beğeni").

### 18.4 Offers ("Teklif ver")
- A linked player offers Akçe for another player's building: `POST /v1/properties/{id}/offers
  {amount, idempotency_key}`. The amount moves from the buyer's wallet to an **escrow account**
  (`escrow:<offer_id>` in the ledger) at once, so an accepted offer can always settle.
- Minimum offer: 50 % of what the owner paid (`price_paid`), maximum 10×; one open offer per buyer per building;
  at most 5 open offers per buyer; offers expire after 48 h (refunded lazily on the next read and by
  the accept/reject functions).
- The owner sees offers in "Teklifler" (Profil) and on the business screen: **accept** moves the
  building (with its business, level, upgrades and pending income settled to the seller first) to
  the buyer, pays the seller amount − 5 % fee (fee to `system:fees`, an Akçe sink), refunds every
  other open offer on that building; **reject** refunds the buyer. The buyer can withdraw.
- The buyer's 20-building limit is checked at offer time and again at accept.
- Every step is one transaction in a security-definer function with `for update` locks on the
  ownership row and the offer, so concurrent accepts, withdrawals and purchases resolve to one
  outcome.

### 18.5 Market ("Pazar")
- An owner lists a building for a fixed price (same bounds as offers):
  `POST /v1/me/properties/{id}/listing {price}`; `{price: null}` removes it. A listed building can still
  receive offers.
- `GET /v1/market?sort=price|new|income&page=` lists player listings (building, district, business,
  level, price, income/h, seller name), plus a "Şehirden" section with buildings still for sale
  from the game (§15).
- Buying a listing (`POST /v1/market/{listing_id}/buy {expected_price, idempotency_key}`) settles
  like an accepted offer: seller paid minus 5 %, building and business transfer, open offers on it
  refunded. Only linked accounts buy or list.

### 18.6 Chat ("Sohbet")
- One public channel per district (`sultanahmet` first) plus a "Genel" channel. Messages: 1–200
  characters, blocked-word filter (replaced with `***`), 1 message per 3 s and 20 per 10 min per
  player, display name required. Polling: `GET /v1/chat/{channel}?after=<id>` every 5 s while the
  page is open (no Realtime dependency). Last 200 messages kept per channel (older ones deleted by
  the insert function).
- **Report:** `POST /v1/reports {kind: chat|name|business, target}` stores a report; 3 distinct
  reporters hide a chat message automatically. Staff review is Phase 9.

### 18.7 Leaderboard ("Sıralama")
- `GET /v1/leaderboard?kind=worth|level` → top 50 by net worth or XP, plus the caller's own rank.
  Computed by a query over `game.net_worth`, cached 60 s in the Edge Function memory.

### 18.8 Data model (migration `phase6_social`)
| Table / change | Purpose |
|---|---|
| `game.players` + `xp bigint`, `linked boolean`, `name_changed_at` | §18.1–18.2 |
| `game.likes` | (`property_id`, `user_id`, `day`) PK, `tip_tx` |
| `game.offers` | `offer_id`, `property_id`, `buyer_id`, `seller_id`, `amount`, `status` (open/accepted/rejected/withdrawn/expired/superseded), `created_at`, `expires_at`, `escrow_tx`, `settle_tx` |
| `game.listings` | `listing_id`, `property_id` unique where active, `seller_id`, `price`, `status` (active/sold/cancelled), `created_at`, `sold_tx` |
| `game.chat_messages` | `id bigserial`, `channel`, `user_id`, `body`, `created_at`, `hidden` |
| `game.reports` | `report_id`, `reporter_id`, `kind`, `target`, `reason`, `created_at`; unique (reporter, kind, target) |
| `game.ledger_tx.kind` | adds `offer`, `refund`, `trade`, `like_tip` |
| accounts | `escrow:<offer_id>`, `system:fees`, `system:visits` |

Ownership transfer keeps `property_id`, writes `game.ownership_events` (`traded`), settles the
seller's pending income first (§17.2), and resets `last_collected_at` for the buyer.

### 18.9 API additions (`/v1`)
```
POST /v1/me/profile                         {display_name}
GET  /v1/players/{user_id}                  → name, level, buildings, worth rank
GET  /v1/properties/{id}/public             → owner {name, level}, business {name, type, level}, likes, liked_today
POST /v1/properties/{id}/like               {idempotency_key}
POST /v1/properties/{id}/offers             {amount, idempotency_key}
GET  /v1/me/offers                          → {incoming[], outgoing[]}
POST /v1/offers/{id}/accept|reject|withdraw {idempotency_key}
POST /v1/me/properties/{id}/listing         {price}   ({price: null} unlists)
GET  /v1/market                             ?sort&page
POST /v1/market/{listing_id}/buy            {expected_price, idempotency_key}
GET  /v1/chat/{channel}                     ?after
POST /v1/chat/{channel}                     {body}
POST /v1/reports                            {kind, target, reason}
GET  /v1/leaderboard                        ?kind=worth|level
```
New errors: 403 `needs_name`, `needs_link`; 409 `own_building`, `offer_exists`, `offer_closed`,
`listing_closed`, `name_taken`, `name_cooldown`; 422 `bad_amount`; 429 `chat_slow`, `too_many_offers`.

### 18.10 Client
- **Profil:** display-name editor, level badge from XP, "Teklifler" (incoming/outgoing with
  accept/reject/withdraw), link-account prompt where trading needs it.
- **Building sheet:** for another player's building shows owner name + level, business, likes;
  "Teklif ver" opens an amount sheet; "Ziyaret et" opens the read-only business screen with "Beğen".
- **Pazar:** listings with sort chips, "Şehirden" section, buy with two-tap confirm; owners list or
  unlist from the business screen ("Pazara koy").
- **Sohbet:** channel chips, message list, input with send; long-press a message → "Bildir".
- **Sıralama:** worth/level tabs, top 50, own rank pinned.
- Avatar badge shows the level.

### 18.11 Testing
- **PostGIS:** offer escrow/accept/reject/withdraw/expiry; concurrent accept vs purchase vs
  withdraw; listing buy; fee sink; transfer settles pending; like once a day and tip cap; chat
  rate limits and trimming; names unique and filtered; ledger zero-sum and the ledger check
  extended with escrow balance = open offers.
- **Pure:** level formula, name rules, offer bounds. **GUT:** services, page states.

### 18.12 Risks
- **Alt-account transfers** (selling a building cheaply to oneself): bounded by the 50 % minimum,
  the 5 % fee and linked accounts; a real fix needs device/phone checks (Phase 9).
- **Chat abuse:** word filter + reports + auto-hide only; needs staff tools before a public launch.
- **Polling cost:** 5 s polls × players online; fine for a test group on the free plan, move to
  Supabase Realtime when the user count grows.

### 18.13 As built (14 Dec 2026)
- Migration `20261214200000_phase6_social.sql`; numbers in `economy/config.json` `social`
  (economy_version 3, both files), with the same defaults in SQL (`game.social`) so the functions
  work before the next `Backend import`. XP is booked by a trigger on ledger postings (purchase,
  business, upgrade spend; +10 per event), so no write function had to change.
- `src/economy/social.ts` (config validation, `levelOf`, `cleanDisplayName`, `guestName`,
  `cleanChat`, `priceBounds`, `tradeFee`, `likeTip`), `src/db/social.ts`, routes in `src/app.ts`.
  `GET /v1/me/profile` is added for the caller's own card (name, XP, level, worth, rank, linked).
  Offer actions: `POST /v1/offers/{id}/accept` needs an idempotency key; reject/withdraw are
  idempotent by state.
- Ledger check adds `escrow_drift` (escrow postings = open offers).
- Tests: `test/social.test.ts` (5), `test/db/social.test.ts` (8, PostGIS),
  `test/db/social_api.test.ts` (6, API against PostGIS); server suite 140/140.

## 19. Audio: music, ambience and effects (Kaan's request, 14 Dec 2026)

Kaan asked for music and sound effects. ElevenLabs (his first choice) had no credits
left, so he chose free royalty-free packs instead; every file is **CC0** (sources and
authors in `client/assets/audio/CREDITS.md`, licence texts next to it).

### 19.1 Pieces (`client/src/audio/`)
- `AudioCatalog` (pure): cue id → files, volume, pitch spread, cooldown; the music
  playlist, the shore ambience loop and seagull calls. Unit-tested, including that every
  file it names is in the project.
- `AudioSettings` (pure): music / effects / ambience volume (0..1) and a mute switch,
  saved in `user://audio.cfg`; `to_db` maps a slider to bus dB (0 → -80 dB and muted).
- `GameAudio` (Node, made by `main.gd`, offline too): creates buses **Music**, **Sfx**
  and **Ambience** under Master at runtime (no `default_bus_layout.tres`), one music
  player (tracks in turn, 1.5 s fades, 6 s gap), the ambience loop with a gull call every
  14–40 s, and a pool of 6 effect voices made once (oldest cut when all are busy; no
  per-cue allocation; streams load on first use and stay cached). Phones mute Master
  while the app is in the background.
- `Sfx.play(cue)`: the only way systems ask for a sound. It emits
  `EventBus.sfx_requested`; it does nothing without a scene tree, so pure code and
  headless scripts stay silent. `Sfx.play_result(r, cue)` plays `cue` on `"ok"`,
  `error` on a server refusal and nothing when the request never left (`"offline"`).

### 19.2 What makes a sound
| Cue | Trigger |
|---|---|
| tap | `UiFx.tick()` (every button with the press effect, switches) |
| select | `EventBus.building_selected` |
| buy | `PurchaseService.purchase`, `SocialService.buy_listing` succeed |
| coin | wallet "Topla", per-building collect, accepted offer |
| business_open / upgrade | `BusinessService` open / upgrade or level |
| event_start / event_win | event "Başla" / completed event |
| notify / like / message | offer made or withdrawn, listing change / Beğen / chat sent |
| error | any of the writes above refused by the server |

Sounds follow server answers, never client guesses: a buy jingle means the server
booked it.

### 19.3 Settings
Ayarlar → **Ses**: a switch for all sound and three sliders (Müzik, Efektler, Şehir ve
deniz). Defaults 0.6 / 0.8 / 0.5. Values apply live and save when the finger lifts; the
effects slider plays a coin so the level can be heard.

### 19.4 Budgets and formats
Ogg Vorbis, loudness-normalised (music -20 LUFS, effects -16 LUFS, shore -24 LUFS),
6.8 MB in total (music 3 tracks ≈ 6 MB, q3). Decoding one music stream and one
ambience stream is well inside the §11 CPU budget; check on the iPhone Perf testi.
Future: no notifications system exists yet, so `notify` only marks the player's own
actions; push or in-game alerts reuse it when they arrive.

## 20. Phase 7 architecture: daily engagement (proposed 16 Dec 2026, Kaan chose "Bağlılık paketi")

Goal (ROADMAP Phase 7): **give players a reason to open the game every day.** Kaan picked this
package on 16 Dec 2026 out of four options (engagement, a livelier city, a new district, launch
preparation). Four pieces: a daily login streak, three daily tasks, achievements with badges, and
notifications (an in-game inbox plus scheduled phone notifications). Builds on §15, §17 and §18:
same ledger, writes only through security-definer functions, idempotency keys, numbers in config.

Every reward is decided and booked by the server from facts it already stores (ledger, events,
likes, offers). The client only shows progress and asks to claim; it never reports "I did a task".

**Out of scope for Phase 7:** remote push from the server (needs the paid Apple Developer
Program, an APNs key and signed builds; today's builds are unsigned and sideloaded), partnerships,
staff moderation tools, store builds and new districts (partnerships Phase 8, the rest Phase 9; §21), premium currency, seasonal
events (the task catalog can carry them later), streak protection items.

### 20.1 Numbers (`server/economy/engagement.json`, economy_version 4, proposal)
Rewards that must stay useful later in the game are counted in **hours of the player's own
income** (Σ `ownership.income_per_hour`, the rate the top bar shows), with a floor for new
players, the same idea as event rewards (§17.3). Fixed amounts are used where the number is
part of the fun (the streak calendar).

| Reward | Amount | XP |
|---|---|---|
| Streak day 1–7 (then repeats) | 500 / 750 / 1 000 / 1 500 / 2 000 / 2 500 / **5 000** Akçe | 10 |
| One daily task | max(300, 1 h of income) | 15 |
| All three tasks ("Günün sandığı") | max(1 000, 2 h of income) | 40 |
| Achievement tier bronze / silver / gold | 1 000 / 5 000 / 20 000 Akçe | 25 / 100 / 400 |

A daily player who claims everything gets about 13 250 Akçe a week from the streak plus
4–5 h of income a day from tasks. `economy_report.ts` prints this faucet next to income so the
numbers can be tuned before players arrive. XP from rewards is added in the claim functions
(the §18.2 ledger trigger keeps counting spending only).

### 20.2 Login streak ("Giriş serisi")
- One claim per **Istanbul calendar day** (`game.istanbul_day_start()`, §17.3). If the last
  claim was yesterday the streak grows by one, otherwise it restarts at 1. `longest` is kept.
- The reward is the calendar day `((current − 1) mod 7) + 1` from §20.1, so day 7, 14, 21… pay
  the big one. Missing a day only restarts the calendar; nothing is taken away.

### 20.3 Daily tasks ("Günlük görevler")
- Three tasks a day per player, picked on the day's first read and stored, so they stay the same
  all day. Picking is deterministic from hash(user_id, day) over the kinds the player can do at
  that moment (no business tasks without a business, no social tasks without a name or a linked
  account, no "buy" at 20 buildings), three different kinds.
  The API picks them (`pickTasks`: kinds ordered by FNV-1a of `user|day|kind`, a pure function
  in `src/economy/engagement.ts`) and stores them with an insert that keeps the first pick, so two
  parallel first reads still agree.
- Progress is **counted on the server** from rows made since the day started; nothing new is
  tracked:

| Kind | Target | Counted from | Needs |
|---|---|---|---|
| `collect` | 3 | `collect` ledger transactions | a building |
| `event` | 2 | `business_events` done | a business |
| `upgrade` | 1 | level-up or upgrade ledger transactions | a business |
| `open` | 1 | business opened | an empty owned building |
| `buy` | 1 | purchase or trade as buyer | < 20 buildings |
| `like` | 3 | `likes` given | a display name |
| `chat` | 1 | `chat_messages` sent, not hidden | a display name |
| `offer` | 1 | offers made | linked account |

- Each task is claimed by itself ("Al"); when all three are claimed the day's bonus opens.
  Unclaimed rewards are lost at midnight (Istanbul).

### 20.4 Achievements and badges ("Başarımlar")
- Catalog in `engagement.json`; each achievement has three tiers. Progress is computed on read from
  existing data; each tier is claimed once (`achievement_claims` primary key).

| Id | Name | Bronze / Silver / Gold | Counted from |
|---|---|---|---|
| `owner` | Emlakçı | 1 / 5 / 20 buildings bought | purchases + trades as buyer |
| `merchant` | Esnaf | 1 / 5 / 15 businesses opened | business opens |
| `master` | Usta | a business at level 3 / 4 / 5 | business levels |
| `events` | Etkinlik ustası | 10 / 50 / 200 events | `business_events` done |
| `loved` | Sevilen | 10 / 100 / 1 000 likes received | `likes` on owned buildings |
| `explorer` | Gezgin | 10 / 100 / 500 likes given | `likes` |
| `trader` | Tüccar | 1 / 10 / 50 trades | accepted offers + market buys, either side |
| `loyal` | Sadık | 7 / 30 / 100 day streak | `streaks.longest` |
| `rich` | Zengin | 100 000 / 1 000 000 / 10 000 000 Akçe net worth | `game.net_worth` |

- Badges are **Hugeicons icons in the tier colour** (bronze, silver, gold) inside the existing card
  style; no drawn decorative shapes (Kaan's UI rule, §16).
- Other players see a badge count and the three best badges on the player card (§18.9).

### 20.5 Notifications
**In-game inbox ("Bildirimler").** `game.notifications` rows are written by triggers on the tables
the Phase 6 functions change (`offers`, `listings`, `likes`), in the same transaction, so no money
function changed (step 7.4):

| Kind | Written by | Opens |
|---|---|---|
| `offer_received` | make offer (to the seller) | Teklifler |
| `offer_accepted` / `offer_rejected` / `offer_expired` / `offer_superseded` | accept / reject / expiry / another sale | Teklifler or the building |
| `listing_sold` | market buy | the building |
| `likes` | like (one row per building per day, count updated) | the building |

Kept 30 days, at most 100 per player (older ones deleted on insert). The heartbeat `GET /v1/me`
(once a minute) returns `unread` and `claimable` (streak, tasks, bonus, achievement tiers) so the
top bar can show dots without another call.

**Phone notifications (local, scheduled on the device).** No server involved, so no APNs and no
paid Apple account. Whenever the app goes to the background (and after a collect, an event or a
claim) the client cancels its notifications and schedules at most three:

| Notification | When |
|---|---|
| "Kasan doldu" | when the total pending income reaches its cap (from the wallet answer) |
| "Etkinlik hazır" | the earliest `next_event_at` of the player's businesses |
| "Serini kaybetme" | 20:00 Istanbul time if today's streak is not claimed and the streak is ≥ 2 |

Times inside 23:00–09:00 (Istanbul) move to 09:00. A pure `ReminderPlanner` computes the list
from a snapshot (unit-tested); `PhoneNotifications` hands it to the plugin and does nothing where
the plugin is missing (editor, CI, desktop). The permission prompt is not shown at first launch:
it comes after the first streak claim or the first opened business, with one line saying why.
Ayarlar → **Bildirimler** has a switch per kind.

**Dependency (needs Kaan's approval).** Godot has no local-notification API, so this needs the
**iOS Notification Scheduler plugin** (`godot-sdk-integrations`, MIT, Godot Asset Library 3186;
latest release targets Godot 4.6, there is a matching Android plugin for later). It is a native
addon copied into `client/addons/` and enabled in the iOS export preset. Step 7.6 starts with a
spike on an iPhone build for Godot 4.8; if it does not work, the fallback is the in-game inbox only
and the plan says so. Approving this plan approves this one addon.

**As built (7.6).** The plugin now lives at `godot-mobile-plugins/godot-notification-scheduler`
(same author and licence); v6.0 is vendored unmodified (see
`client/addons/NotificationSchedulerPlugin/README_ICITYLIVE.md`). `PhoneNotifications` calls the
`NotificationSchedulerPlugin` singleton directly (`initialize`, `schedule` with `delay` seconds,
`cancel`, permission calls); the addon's GDScript wrapper is not exported. Plans are made when
the app is paused or loses focus and cancelled when it comes back, so nothing fires while the
player is in the game. Inputs: the wallet's `full_at` and the heartbeat's `streak` and
`next_event_at` (added to `GET /v1/me` by `game.me_counts`). "Kasan doldu" uses the wallet's
`full_at`, i.e. when every store is full.

### 20.6 Data model (migration `phase7_engagement`)
| Table / change | Purpose |
|---|---|
| `game.streaks` | `user_id` PK, `current`, `longest`, `last_day date` |
| `game.daily_tasks` | (`user_id`, `day`, `slot` 1–3) PK, `kind`, `target`, `claim_tx` |
| `game.daily_bonus` | (`user_id`, `day`) PK, `claim_tx` |
| `game.streak_claims` | (`user_id`, `day`) PK, `streak_day`, `amount`, `claim_tx` |
| `game.achievement_claims` | (`user_id`, `achievement`, `tier`) PK, `claim_tx`, `claimed_at` |
| `game.notifications` | `id bigserial`, `user_id`, `kind`, `payload jsonb`, `created_at`, `read_at`; index (`user_id`, `id desc`) |
| `game.ledger_tx.kind` | adds `streak_reward`, `task_reward`, `achievement_reward` |
| accounts | `system:rewards` |

Claims lock the player's wallet (`for update`), check the day and the progress, book one ledger
transaction and are idempotent by a server-made key (a second claim replays the first result).

### 20.7 API additions (`/v1`, bearer token)
```
GET  /v1/me/daily                              → {streak{current, longest, calendar_day, claimed_today, rewards[7]},
                                                  tasks[{slot, kind, target, progress, reward, xp, claimed}],
                                                  bonus{ready, claimed, reward}, day_ends_at}
POST /v1/me/daily/streak
POST /v1/me/daily/tasks/{slot}/claim
POST /v1/me/daily/bonus
GET  /v1/me/achievements                       → [{id, tier_claimed, progress, next_target, claimable}]
POST /v1/me/achievements/{id}/{tier}/claim     (tier 1 = bronze; keyed ach:<id>:<tier> on the server)
GET  /v1/me/notifications                      ?before=<id>  → 30 newest {id, kind, property_id, amount, count, from, from_name, created_at, read}, unread
POST /v1/me/notifications/read                 {up_to}
GET  /v1/me                                    + unread, claimable
GET  /v1/players/{user_id}                     + badges{count, top[3]}
```
New error: 409 `not_ready` (with `progress` and `target`). Daily claims need no client key: the
server keys them by the Istanbul day (`streak:<day>`, `task:<day>:<slot>`, `bonus:<day>`), so a
repeated claim answers the first result with `replayed: true` (step 7.2).

### 20.8 Client
- **Günlük sheet** opens once a day after loading (and from a calendar icon in the top bar with a
  dot when something is claimable): the 7-day row with today highlighted and "Al", then the three
  tasks with progress bars and "Al", then the day's bonus. Claims play `coin` (§19) and show the
  amount with the existing fade-in message.
- **Profil → Başarımlar:** grid of the nine achievements with tier, progress and "Ödülü al".
- **Bildirimler page** from a bell in the top bar with an unread count; tapping a row opens its
  target; opening the page marks rows read.
- **Ayarlar → Bildirimler:** one switch per phone notification kind.
- New pieces: `EngagementService` (HTTP, keys kept per claim), pure `EngagementView`
  (labels, progress text, Turkish copy), `ReminderPlanner` (pure), `PhoneNotifications`.
- **As built (7.5):** the Günlük screen is a page (`DailyPage`) rather than a sheet, opened from the
  calendar button or by itself once per Istanbul day (stored in `user://engagement.cfg`) when the
  heartbeat reports something claimable and no other page or the welcome/loading screen is up.
  Profil carries Günlük and Başarımlar rows. Notification rows show a short title and a detail
  line (amount/name and time ago); offer rows open Teklifler. Rewards and progress come only from
  the server; the client never computes a claim.

### 20.9 Testing
- **PostGIS:** streak grows, restarts after a gap and pays the right calendar day across Istanbul
  midnight (time travel); tasks are stable during a day and only eligible kinds are picked;
  progress counts only today's rows; each claim once, bonus only after three; achievement tiers
  once each and in order; notifications written by offer/market/like and trimmed at 100; ledger
  zero-sum including `system:rewards`.
- **Pure:** reward amounts, calendar day, task picking, `ReminderPlanner` (quiet hours, at most
  three, nothing when switched off). **GUT:** services and page states.

### 20.10 Risks
- **Faucet and inflation:** rewards add Akçe on top of income; amounts are in config and the
  economy report shows the share. Sinks stay as in §17.
- **Alt accounts:** a new account gets streak and task rewards like anyone, but Akçe can only move
  to another player through trading, which needs a linked account (§18.1).
- **Plugin risk:** the notification plugin is built for Godot 4.6; 7.6 checks it on 4.8 first and
  falls back to the inbox only.
- **Notification fatigue:** at most three, quiet hours, a switch per kind, permission asked late.

## 21. Phase 8 architecture: partnerships (proposed 16 Dec 2026, Kaan chose "Ortaklıklar")

Goal (ROADMAP Phase 8): **players can co-own a building and share its income safely.** Deferred
from Phase 6 (§18) and Phase 7 (§20); Kaan picked it as the next work on 16 Dec 2026. Builds on
§15, §17 and §18: same ledger, writes only through security-definer functions, idempotency keys,
numbers in config. Merging the plan approves the model and the numbers in §21.1.

**The model in one paragraph.** Every owned building is split into **10 shares** ("hisse",
10 % each). The owner is the **manager** ("yönetici ortak"): they keep at least 5 shares and make
every decision (business, levels, upgrades, events, listing). The manager can sell up to 5 shares
to at most 4 partners, publicly in Pazar or by inviting a named player. Partners take no decisions
and do no work; they receive their share of the building's **passive income** every time anyone
collects it. The manager can buy a partner out at the shares' book value; a partner leaves by
selling their shares to another player (or to the manager) in Pazar. A building with partners
cannot be sold as a whole.

Why players want it: the manager raises Akçe without giving up the building (and, for a new
player, the money for the next purchase); a player at the 20-building limit gets a new thing to
invest in (the "nothing left to spend on" problem in KNOWN_ISSUES, Phase 5 inflation); and two
friends get a reason to play together. Every share trade pays the 5 % fee into `system:fees`,
so partnerships are also a new Akçe sink.

**Out of scope for Phase 8:** voting or shared decisions, partners paying for upgrades, handing
the manager role to someone else, selling a whole building that has partners, shares of
buildings without an owner (from the city), partner chat, everything of the old Phase 8
(analytics, staff moderation, remote push, store builds, new districts), which moves to Phase 9.

### 21.1 Numbers (`server/economy/config.json` → `partnership`, economy_version 5, proposal)
| Setting | Value | Meaning |
|---|---|---|
| `units` | 10 | shares per building (one share = 10 %) |
| `max_sold_units` | 5 | the manager always keeps at least 5 shares (≥ 50 %) |
| `max_partners` | 4 | partners per building |
| `max_partnerships` | 10 | buildings a player can hold shares in (not counted in the 20-building limit) |
| `manager_cut` | 0.10 | the manager takes 10 % of the income first, for running the business |
| `min_unit_price` / `max_unit_price` | 0.5 / 3 | bounds of a share's price, × its book value |
| `trade_fee` | 0.05 | from the seller, to `system:fees` (same as §18.4) |
| `invite_hours` / `listing_days` | 48 / 7 | an invitation / a public share listing expires |

- **Book value of a building** = `price_paid` + Akçe spent on its business (open, levels,
  upgrades), the same sum `game.net_worth` already uses (§18.2). **Unit value** = book value / 10,
  rounded down.
- **Income split.** For an amount `E` collected from a building:
  `pool = E − floor(E × manager_cut)`, each partner gets `floor(pool × units / 10)`, the manager
  gets everything left (their own units, the cut and the rounding remainder). Events (§17.3) are
  active play by the manager and pay the manager only.
- **Example** (5.1 numbers): a 20 000 Akçe building with a Kafe (open cost 2 000) earns 130/h;
  book value 22 000, unit value 2 200. A partner buys 2 units for 4 400; their income is
  130 × 0.9 × 0.2 = 23.4/h, so the shares pay back in ~188 h of accrual against ~169 h for the
  manager's own money. Shares pay a little less than owning, because the partner does nothing.
  The manager gets 4 400 − 220 fee = 4 180 Akçe at once and keeps 82 % of the income.
- `economy_report.ts` adds a partnership line: payback of a share vs. owning, per business type.
- **As built (8.1):** `src/economy/partnership.ts`; config also has `max_listings_per_building: 3`
  (§21.3). Measured: share payback ≈ 1.11 × the owner's (median kafe 234 h vs 211 h opened),
  selling 5 shares at unit value raises 48 % of the book value (ROADMAP 8.1).

### 21.2 Who can do what
| Action | Manager | Partner | Anyone else (linked, named) |
|---|---|---|---|
| Collect the building (split to everyone) | ✓ | ✓ | |
| Open business, level, upgrades, events | ✓ | | |
| Sell shares (public listing or invitation) | own units above 5 | own units | |
| Buy a share listing / accept an invitation | own listing: no | ✓ (adds units) | ✓ |
| Buy a partner out at book value | ✓ | | |
| List the whole building, receive or accept offers | only with no partners | | |

- Only linked accounts with a display name trade shares (§18.1), the same rule as offers.
- A partner's collect ("Topla" on the building, or the top bar's collect-all, which now includes
  buildings the player has shares in) collects the **whole building** and pays everyone their
  part, so no partner depends on the manager opening the game.

### 21.3 Selling shares: listings and invitations
- One table for both: a **share listing** = `units` at `unit_price` from a `seller` (manager or
  partner), with an optional `invitee`. With an invitee it is a private invitation (only that
  player sees and can accept it; inbox row `share_invite`); without one it shows in Pazar under a
  new **"Ortaklık"** chip. A listing is bought whole (no partial buys).
- Creating a listing checks: the seller has the units (and the manager keeps ≥ 5 after all their
  active listings), the price is inside the bounds of §21.1 at that moment, the building would not
  exceed 4 partners, and at most 3 active share listings per building. Units in an active listing
  stay with the seller (and keep earning) until it is bought.
- **Buying** (`game.buy_share_listing`) in one transaction: lock the building's ownership row,
  then every wallet involved in `user_id` order (§21.6); check the listing is active, not expired,
  the buyer is not the manager (no buying back your own listing; use buyout), the buyer's
  `max_partnerships` and the building's `max_partners`; **settle the building first** (pending
  income paid out with the old split, §21.4), then move the units, pay the seller `price − fee`,
  the fee to `system:fees`. `expected_price` works as everywhere (`409 price_changed`).
- When a building gets its first partner, open whole-building offers on it are refunded
  (`superseded`) and its whole-building listing is cancelled, in the same transaction.

### 21.4 Paying income out (collect and settle)
- `game.collect` and the settle-on-change of §17.2 keep computing `earned` per building exactly
  as now; only the payout changes: instead of one `player:<owner> +earned` posting, the
  transaction has one posting per holder (`player:<manager>`, `player:<partner>`…) from the split
  of §21.1, all from `system:income`. The ledger transaction's `user_id` stays the caller (so the
  Phase 7 "collect" task still counts only the player who tapped).
- Wallet `pending` and `income_per_hour` (§15.6) become **the player's own share**: own buildings
  at the manager's share, partnered buildings at the partner's share. The top bar's "Topla"
  collects both kinds.
- Any change of the cap table (a sale, a buyout) settles the building first, so a store never
  mixes two splits (same idea as §17.2 for rates).
- **As built (8.2):** `game.split`, `game.pay_split`, `game.my_income` (migration
  `20261216200000_phase8_shares.sql`); collect answers `collected` = the caller's part and
  `paid_out` = the whole amount; the wallet adds `partnerships`. Book value counts the current
  owner's business spend since they acquired the building.

### 21.5 Leaving: buyout and resale
- **Buyout ("Hisseyi geri al"):** the manager pays a partner `units × unit value` (book value
  today, so the partner never gets less than the building is worth on paper) and takes the units
  back. Settles first; fee 5 % from the partner (the seller), like every share trade. Inbox row
  `share_bought_back` to the partner. There is no forced buyout by partners (it would make the
  manager spend money they may not have).
- **Resale:** a partner lists their units in Pazar or invites a player (§21.3); the manager may
  buy such a listing like anyone (that is the friendly way back).
- **Whole-building sale** needs zero partners: making an offer, listing the building and accepting
  an offer answer `409 has_partners` while partners exist.
- **Retired property** (§15.4 review list): the review also lists the partners and their units;
  the manual fix pays everyone book value.
- **As built (8.3):** whole-building functions are wrapped (`make_offer` → `make_offer_whole` etc.)
  so the `has_partners` check locks the ownership row first; at most 3 active share listings per
  building (`max_listings_per_building`, error `too_many_listings`).
- **Net worth** (§18.2) becomes: wallet + Σ (book value × own units / 10) over owned and
  partnered buildings. Leaderboard and the `rich` achievement use it unchanged.

### 21.6 Locking and safety
- Income now moves into wallets that are not the caller's, so a write that touches a shared
  building locks **all wallets involved in one statement ordered by `user_id`**
  (`select … from game.wallets where user_id = any($1) order by user_id for update`) right after
  locking the building's ownership row(s) in `property_id` order, then checks the idempotency key.
  Every function that can touch a shared building (collect, settle in open/upgrade, buy share,
  buyout, cancel) uses this order, so two partners collecting at once cannot deadlock. The API
  retries once on a Postgres deadlock error as a second net.
- A deferred constraint trigger checks, per building, that partner units sum to ≤ 5, every
  partner has 1–5 units, the manager is not also a partner, and there are ≤ 4 partners.
- The API role still has no write grants; everything goes through the functions.

### 21.7 Data model (migration `phase8_partnerships`)
| Table / change | Purpose |
|---|---|
| `game.shares` | (`property_id`, `user_id`) PK, `units smallint check 1..5`, `paid bigint`, `acquired_at`; manager's units = 10 − Σ partner units (not stored) |
| `game.share_listings` | `listing_id`, `property_id`, `seller_id`, `units`, `unit_price`, `invitee_id` null, `status` (active/sold/cancelled/expired/declined/superseded), `created_at`, `expires_at`, `buyer_id`, `sold_tx` |
| `game.share_events` | append-only audit: `property_id`, `user_id`, `event` (`bought`, `sold`, `bought_back`, `settled_retired`), `units`, `tx_id`, `at` |
| `game.ledger_tx.kind` | adds `share_trade`, `buyout` |
| `game.notifications.kind` | adds `share_invite`, `share_sold`, `share_bought_back`, `share_invite_declined` (triggers on `share_listings` and `share_events`, like §20.5) |
| `game.net_worth` | uses book value × units (§21.5) |
| `engagement.json` | new achievement `partner` "Ortak": 1 / 5 / 15 share trades, either side (economy_version 5) |

`ledger_check.ts` gains: partner units per building within bounds, every partner holds a share of
an owned building, and the income postings of each collect sum to `earned` with the manager
getting at least their units' share.

### 21.8 API additions (`/v1`, bearer token)
```
GET  /v1/properties/{id}/partners             → {units: 10, unit_value, manager {user_id, name, level, units},
                                                 partners[{user_id, name, level, units}], listings[] (public + mine)}
POST /v1/me/properties/{id}/shares            {units, unit_price, invitee_name?}   → listing (manager or partner)
POST /v1/share-listings/{id}/cancel           (seller)
POST /v1/share-listings/{id}/decline          (invitee)
POST /v1/share-listings/{id}/buy              {expected_price, idempotency_key}
POST /v1/me/properties/{id}/buyout            {partner_id, expected_price, idempotency_key}
GET  /v1/me/partnerships                      → [{property_id, building, place, manager_name, units, income_per_hour (mine), pending (mine), full_at}]
                                                 + invitations[]
POST /v1/me/properties/{id}/collect           also allowed for partners
GET  /v1/market                               + ?kind=shares → public share listings
GET  /v1/me/wallet, /v1/me                    pending / income_per_hour are the player's share (§21.4)
```
New errors: 409 `has_partners`, `too_many_partners`, `partnership_limit`, `not_enough_units`,
`manager_must_keep`, `listing_closed`, `own_listing`, `not_invited`; 403 `not_partner`; 422
`bad_units`, `bad_amount`.

### 21.9 Client
- **Business screen, manager** (§17.7): a new **"Ortaklar"** card under the store card: a 10-cell
  share bar (manager navy, each partner a token colour), rows with name, level and "%20", the
  manager's buttons "Hisse sat" (sheet: units stepper, price per share with the bounds and the
  book value shown, "Pazara koy" or "Oyuncuya davet et" with a name field) and per partner
  "Geri al" (two-tap confirm with the amount).
- **Business screen, partner:** read-only like a visit (§18.3), plus "Payın %20 · +23/sa", the
  store bar with the partner's own pending amount and "Topla", and "Hisseni sat".
- **Mülklerim** tab: a second section "Ortaklıklarım" with the same rows and an "Ortak %20" chip.
- **Pazar:** an "Ortaklık" chip listing share listings (building, business, units, price, income
  share per hour, payback in days).
- **Davetler:** invitations show in Bildirimler (`share_invite` opens the invitation sheet:
  building, manager, units, price, "Kabul et" / "Reddet").
- **Building sheet** of a building with partners: "Ortaklar: Ali %20, Ayşe %10".
- **Map:** buildings the player has shares in get a teal outline (green = mine, slate = others',
  yellow = for sale, §15.7) and income bubbles with the player's own share.
- New pieces: `PartnershipService` (HTTP, keys per action), pure `PartnershipView` (split maths
  for display, Turkish copy, bounds), `ShareBar` control. Icons from Hugeicons; no drawn
  decorative shapes (§16).

### 21.10 Testing
- **Pure (node:test):** split (rounding, cut, remainder to the manager, zero partners = old
  behaviour), unit value, price bounds, config validation, net worth with shares, report line.
- **PostGIS:** list/invite/buy/cancel/decline/expiry; each limit; first partner supersedes
  whole-building offers; `has_partners` on offer/listing/accept; collect by a partner pays
  everyone exactly once; settle on upgrade splits with the old cap table; buyout at book value;
  **two partners collecting at once and a collect racing a share sale** finish without deadlock
  and pay once; same key twice → one charge; ledger zero-sum and wallet = postings; API role
  still cannot write tables.
- **GUT:** service, `PartnershipView`, business screen states (manager / partner / visitor),
  share bar, Pazar chip.

### 21.11 Risks
- **Manager stops upgrading** once partners take a share of the gain: the 10 % cut and the higher
  book value at buyout reward upgrading; if it still happens, a later step can let partners
  co-pay an upgrade (out of scope now).
- **Alt-account transfers** through shares: bounded by the 0.5× minimum price, the 5 % fee,
  linked accounts and the ≥ 50 % rule; same level as §18.12.
- **Deadlocks** from multi-wallet writes: ordered locking (§21.6), tested with parallel collects.
- **Migration risk:** `game.collect` and the settle path are rewritten; with zero partners they
  must pay exactly as before, so the existing economy and business DB tests run unchanged as the
  regression net before anything new is added.

## 22. Legal safety for real buildings (Kaan's request, 17 Dec 2026)
iCityLive sells **virtual** rights to real Istanbul buildings. Selling a game right does not touch
real ownership, but four details can create claims: real business and brand names, personal data,
an impression of a link with the real owner, and player content about real businesses. This section
is engineering, not legal advice: a Turkish IT lawyer should review it before a public launch.

### 22.1 No real names on sellable buildings
OSM `name` tags on sellable buildings are real shops, hotels, banks, offices and apartment blocks
(17 Dec snapshot: 316 of the region's sellable buildings had one, e.g. a hotel chain, two banks, a
law office, "… Apt."). Showing them would let a player "own" a real brand's building and open their
own business in it under that name. Rule: a building keeps its OSM name only when it can never be
sold (`keepsName(eligible)` in `tools/osm-pipeline/src/property.ts`; landmarks, mosques, museums,
schools, hospitals keep theirs). The pipeline drops the rest (`stats.names_dropped`), the server
import stores `name = null` for eligible buildings, and migration `20261217120000_legal_safety`
clears names already imported. Addresses stay: they are public street data, not personal data.
The panel title falls back to the address, then the category.

### 22.2 No real brand names for players
`server/src/economy/brands.ts` lists well-known chains, hotels, banks, phone and fuel brands
(`BRAND_NAMES`). `brandIn(name)` matches them as whole words, spaced or run together; business names
(`openBusiness`) and display names (`setProfile`) using one are refused with 422 `brand_name`.
Brands that are everyday Turkish words (mavi, şok, file, metro, vatan, divan, getir, garanti) are
left out or listed with a second word. The list is code, not economy config, so it changes without
a new `economy_version`. Reports catch the rest.

### 22.3 Reports and removal requests
`game.reports.kind` gains `property` (target = property_id). The building sheet has a small
"Bildir" button on every sellable building that is not the player's: on another player's building
with a business it reports the business name (`business`), otherwise the building (`property`,
"I own this building in real life" or anything else). Nothing is automatic. Staff handling until
the Phase 9 staff tools: an unowned building goes to `server/curation/overrides.csv` as
`not_for_sale` and curation re-runs; an owned one needs a refund to its owner (not built yet, see
KNOWN_ISSUES). Players' and owners' names never appear in reports shown to anyone.

### 22.4 Virtual-ownership notice
`AppConfig.VIRTUAL_NOTICE_SHORT` ("Sanal mülk: gerçek sahibi ya da işletmesiyle ilgisi yoktur.")
shows under the welcome card and in the building sheet's source line on every sellable building;
the long `VIRTUAL_NOTICE` is in Ayarlar → Hakkında. The welcome tagline says "sanal mülk".

### 22.5 Already in place
- Map data from OSM with "© OpenStreetMap contributors" always visible (ODbL), İBB Açık Veri credit.
- No real owner or tenant data anywhere: chunks hold geometry and descriptive tags only (§13.8).
- No photos or logos of real businesses; buildings are procedural.
- Chat and names: word filter, rate limits, reports, auto-hide (§18.6).

### 22.6 Still open (before a public launch)
Privacy notice (KVKK aydınlatma metni) and terms of use, in-app account deletion (App Store rule),
a contact address for removal requests in the store listing, staff screens for reports, a refund
tool for removed owned buildings, and the lawyer's review. Listed in `docs/KNOWN_ISSUES.md`.
