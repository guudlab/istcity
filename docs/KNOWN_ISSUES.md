# Known issues (end of Phase 1, updated at the end of Phases 2 and 3, 14 Dec 2026)

| Area | Issue | Plan |
|---|---|---|
| Device performance | ~~No device numbers.~~ iPhone18,2 meets every budget (120 FPS avg, 0 hitches; `docs/RENDERING_NOTES.md`). Still untested on a low/mid-range phone, and release builds don't report memory. | Run Perf testi on a weaker device; add a memory readout that works in release builds. |
| Chunk budget | Full zoom-out keeps all 42 chunks resident (PoC budget 45, final 25). | Far LOD in Phase 2 (architecture §12). |
| Chunk attach | ~~4 ms in the container vs 2 ms budget (mesh + collision shape).~~ Fixed in Phase 2 step 2.2: no collision shapes, 1.4–2.1 ms in the container. | Confirmed on iPhone: 0.9 ms. |
| Colours | Exposure was tuned with the Compatibility renderer; the iPhone uses Mobile/Metal and may look different. | Tune `MapMaterials` albedo and the environment from a device screenshot (`docs/RENDERING_NOTES.md`). |
| Map data | ~~96 % of building heights are category defaults.~~ Phase 2: 87 % of heights now come from İBB neighbourhood floor counts and 4 460 buildings got a category from shop/office/hotel points; still 80 % "other". | Manual curation of visible buildings; Overture spike (`docs/HEIGHT_SOURCES.md`). |
| Touch feel | Tap threshold (14 px, 450 ms), gesture speeds and twist direction are untested on a real phone. | Adjust in `TapClassifier` / `TouchCameraInput` after device feedback. |
| Highlight | The gold shell is translucent and can be hard to see on small buildings. | Revisit with the facade/outline work in Phase 2. |
| Camera focus | "Odakla" centres the building on screen; with the sheet open it sits just above the sheet edge. | Offset the focus by the sheet height. |
| Android | No Android build yet (Kaan tests on iPhone). | Add an Android export preset when Android testing is needed. |
| Demo video | Not recorded (needs a phone screen recording). | Kaan records one from the iPhone. |
| Leftover branch | `osm-snapshot/historical_peninsula_poc` exists on GitHub from the data fetch. | Safe to delete in the GitHub UI. |
| Chunk build time | Since Phase 2 step 2.3 (stylised buildings) the densest chunk takes 22–24 ms to build on a worker thread in the container (budget 8 ms). Frames do not stall, but chunks can appear later while panning. | Measure on iPhone; if pop-in is visible, bake meshes in the pipeline or drop rooftop props on the low tier. |
| Far view budget (Phase 2) | Full zoom-out with the context districts: 112 draw calls and 429 k triangles in the container (§13.10 says 100 / 300 k). | iPhone Perf testi decides; lower `CONTEXT_TILE_TRIANGLES` or the context bbox first. Low tier drops context. |
| Quality tiers (Phase 2) | Auto-pick thresholds (8 / 14 ms) are first guesses; the container always picks low. | Check the picked tier on the iPhone and a mid Android phone. |
| Purchasable share (Phase 2) | ~~97.5 % of peninsula buildings are eligible by type.~~ Phase 3: the server picks 35 % per mahalle in the open zone (1 172 of 3 363 in Sultanahmet). | Tune `server/curation/zones.json` / `overrides.csv`; open the next zone. |
| Region edge (Phase 2) | The region's sea and land end at its bbox; outside it the context draws simplified, unselectable districts. Context buildings use default heights (no İBB data outside Fatih). | Each district that opens becomes a region of its own (GDD §3). |
| Overpass (Phase 2) | The public Overpass servers are often full; the snapshot workflow retries for ~14 min and can still fail. | Run it again later; logs now show the server's reason. |
| Free plan (Phase 3) | Supabase free projects pause after a week without traffic, and the org allows 2 active free projects. | Open the game once a week while testing, or move to Pro before players arrive. |
| OTP email (Phase 3) | Codes go through Kaan's Gmail over SMTP (~500 mails/day, his address is the sender). | A sender domain and a mail service (e.g. Resend, SES) before launch. |
| Sign-in (Phase 3) | Only anonymous + email code. No Sign in with Apple/Google, no sign-out or account delete in the app. | Add with Phase 4; Apple requires Sign in with Apple once any social login exists, and account deletion for App Store review. |
| For-sale outline (Phase 3) | The outline stops at the wall top (pitched roofs are not traced); ribbons are 1.6 m wide, so they look thin when zoomed out. One extra draw call per chunk with for-sale buildings. | Tune width with zoom, or trace roofs, after the iPhone test. |
| Data refresh (Phase 3) | A new OSM snapshot reaches the server only when someone runs `Backend import`; the app's chunk files and the server can briefly differ (unknown ids show the map-only panel). | Run `Backend import` after every snapshot; automate it once snapshots are routine. |
| Landmark grounds (Phase 3) | Site outlines come from OSM tags; a missing or wrong outline makes a garden building purchasable. | Fix in OSM or add a line to `server/curation/overrides.csv`. |
| Leftover workflow run (Phase 3) | An `OSM snapshot` run that overlaps a merge to main fails at the final push (its data is fine). | Re-run it; or make the workflow rebase before pushing. |
