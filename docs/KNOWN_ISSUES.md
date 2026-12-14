# Known issues (end of Phase 1, updated at the end of Phases 2, 3 and 4, 14 Dec 2026)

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
| Inflation (Phase 4) | Income (and the 50 000 grant) is the only faucet and purchases the only sink; with a fixed building supply, Akçe piles up. | Fine for a test group; Phase 5 adds upkeep and upgrades as sinks. Numbers are in `server/economy/config.json`. |
| Grant farming (Phase 4) | Every new anonymous account gets 50 000 Akçe. Harmless while nothing can move between players. | Phase 6 trading must require linked (email) accounts. |
| Static prices (Phase 4) | List prices change only when curation re-runs (Backend import); no market, no selling back. | Dynamic market and selling in later phases (GDD §8). |
| Pending income display (Phase 4) | The top bar ticks pending income locally between refreshes and caps it at the total cap; with several properties bought at different times it can be slightly off until the next refresh (≤ 60 s). | Display only; Topla always pays the server's amount. |
| Rounding (Phase 4) | Topla pays whole Akçe and moves the collect time to now, so less than 1 Akçe per property is lost per collect. | Negligible at current rates; carry fractions if rates drop. |
| Live economy check (Phase 4) | The cloud dev environment cannot reach `*.supabase.co`, so the live purchase/Topla check runs on Kaan's iPhone, not from a script. | `DATABASE_URL=… node server/ledger_check.ts` from any machine with access checks the live ledger. |
| Retired owned buildings (Phase 4) | A re-import that retires an owned building keeps the ownership and logs `retired_review`; nothing in the app shows it yet. | Manual review via `ledger_check.ts`; a merge/split rule for owners later. |
| Inflation (Phase 5) | Businesses, levels and upgrades are sinks, but a player with 20 maxed buildings (about day 30 for a daily player in `economy_report.ts`) has nothing left to spend on. | Phase 6 trading/partnerships and later sinks; numbers live in `server/economy/businesses.json`. |
| Event timing (Phase 5) | The server checks only that a run took at least `tasks × 4 s` and finished inside the window; a scripted client can still claim every event at the minimum time. | Rewards are capped (8 a day, 2 h income each); add anomaly checks if needed. |
| Bubbles after a business-screen collect (Phase 5) | A "Topla" on the business screen clears that building's map bubble only at the next list reload (≤ 90 s). | Share one owned-list cache between the screen and the bubbles. |
| Business screen offline (Phase 5) | Without a connection the screen shows an error; nothing is cached. | Cache the last detail per building. |
| Local GUT hang (Phase 5) | In the cloud container `test_purchase`'s panel test hangs headless (also on PR 59's head), while CI passes. | Investigate if it shows up in CI. |
| Alt accounts (Phase 6) | Cheap sales between one person's accounts are bounded only by the 50 % minimum, the 5 % fee and email-linked accounts. | Device or phone checks in Phase 7. |
| Chat moderation (Phase 6) | Word filter, rate limits and 3-report auto-hide only; reports have no staff screen yet. | Staff tools before a public launch (Phase 7). |
| Chat polling (Phase 6) | Sohbet polls every 5 s while open; fine for a test group on the free plan. | Supabase Realtime when the player count grows. |
| Map ownership colours (Phase 6) | Other players' buildings keep the slate outline; owner names show only in the building sheet. | Name tags over nearby owned buildings if wanted. |
| Localisation (UI pass) | All UI strings are Turkish literals, not `tr()` keys. | Move to a translation table before a second language. |
| Reduce motion (UI pass) | `UiFx.reduce_motion` exists but has no switch in the app, and iOS "Reduce Motion" is not read. | Add to Ayarlar. |
| Loading time (UI pass) | The loading screen shows real progress, but first-view chunks are still built on the phone (45 ms each on the worker, §13 notes). | Bake building meshes in the pipeline so the first view appears faster. |
| Building sheet (UI pass) | "Teklif ver" only explains that offers come with trading (Phase 6). "Turistik bölge" shows landmark distance, not an income bonus: the approved economy has none. | Add offers with Phase 6; a tourist income factor needs an economy rule change (config + server). |
| Shell pages (UI pass) | Pazar, Sohbet and Sıralama are empty states; the mockup's levels, XP, badges, daily tasks, notifications and English are not shown because they do not exist yet. | Fill in with Phase 6 (trading, chat, rankings) and a later localisation step. |
| Sign-in (UI pass) | "Şehre katıl" offers e-mail and guest only; Apple/Google buttons from the mockup are not shown. | Add with Sign in with Apple (required by App Store once any social login exists). |
