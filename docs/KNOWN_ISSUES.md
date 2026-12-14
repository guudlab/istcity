# Known issues at the end of Phase 1 (14 Dec 2026)

| Area | Issue | Plan |
|---|---|---|
| Device performance | ~~No device numbers.~~ iPhone18,2 meets every budget (120 FPS avg, 0 hitches; `docs/RENDERING_NOTES.md`). Still untested on a low/mid-range phone, and release builds don't report memory. | Run Perf testi on a weaker device; add a memory readout that works in release builds. |
| Chunk budget | Full zoom-out keeps all 42 chunks resident (PoC budget 45, final 25). | Far LOD in Phase 2 (architecture §12). |
| Chunk attach | ~~4 ms in the container vs 2 ms budget (mesh + collision shape).~~ Fixed in Phase 2 step 2.2: no collision shapes, 1.4–2.1 ms in the container. | Confirmed on iPhone: 0.9 ms. |
| Colours | Exposure was tuned with the Compatibility renderer; the iPhone uses Mobile/Metal and may look different. | Tune `MapMaterials` albedo and the environment from a device screenshot (`docs/RENDERING_NOTES.md`). |
| Map data | 96 % of building heights are category defaults; 91 % of buildings are category "other", so most panels say "Bina". | Better height and use sources in Phase 2. |
| Touch feel | Tap threshold (14 px, 450 ms), gesture speeds and twist direction are untested on a real phone. | Adjust in `TapClassifier` / `TouchCameraInput` after device feedback. |
| Highlight | The gold shell is translucent and can be hard to see on small buildings. | Revisit with the facade/outline work in Phase 2. |
| Camera focus | "Odakla" centres the building on screen; with the sheet open it sits just above the sheet edge. | Offset the focus by the sheet height. |
| Android | No Android build yet (Kaan tests on iPhone). | Add an Android export preset when Android testing is needed. |
| Demo video | Not recorded (needs a phone screen recording). | Kaan records one from the iPhone. |
| Leftover branch | `osm-snapshot/historical_peninsula_poc` exists on GitHub from the data fetch. | Safe to delete in the GitHub UI. |
| Chunk build time | Since Phase 2 step 2.3 (stylised buildings) the densest chunk takes 22–24 ms to build on a worker thread in the container (budget 8 ms). Frames do not stall, but chunks can appear later while panning. | Measure on iPhone; if pop-in is visible, bake meshes in the pipeline or drop rooftop props on the low tier. |
