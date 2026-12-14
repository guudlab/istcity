# Rendering notes

## Exposure / colour balance (Dec 2026)
- Ground: `src/map/shaders/ground_grid.gdshader`, `base_color` is an sRGB `source_color`.
- Buildings/roads: one `ShaderMaterial` (`MapMaterials.buildings()`, `shaders/buildings.gdshader`,
  since Phase 2 step 2.3). Base colours come from `BuildingStyle` (pastel facade palette, roof
  palette) and the vertex colour alpha selects the surface kind (facade windows, shopfront, awning
  stripes, solar panel, plain). `albedo_scale = 0.5` keeps lit roofs at the ground's brightness
  under the current sun (0.85, warm) + ambient colour (0.45). To make the city more saturated,
  tune `BuildingStyle.FACADE_PALETTE` / `ROOF_PALETTE` first, then `albedo_scale`.
- `vertex_color_is_srgb` had no visible effect in the Compatibility renderer used for off-screen
  checks, so it is left off to keep Mobile (iPhone/Metal) and Compatibility consistent.
- **Unverified on device:** the Mobile renderer can differ. If iPhone builds look too dark/bright,
  tune `albedo_color` and the environment, not the palette.

## Off-screen render check (cloud container)
```
xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --path client -s <script that saves the viewport>
```

## Performance test (step 1.8)
Tap **Perf testi** (top right). The camera flies a fixed 30 s tour (pan to all four
quarters, zoom 140–1400 m, one full turn); then a card compares the run with
TECHNICAL_ARCHITECTURE.md §11. **Kopyala** copies the text report.

Cloud container baseline (software OpenGL, llvmpipe; FPS and timings are not
meaningful, counts are):

| Metric | Result | Budget |
|---|---|---|
| Draw calls (max) | 86 (was 162 before merging road and building surfaces) | ≤ 100 |
| Triangles on screen (max) | 94k | ≤ 300k |
| Resident chunks (max) | 42 = the whole PoC region at full zoom-out | ≤ 45 for the PoC (Kaan, 14 Dec 2026); 25 after Phase 2 LOD |
| Peak memory | 133 MB | ≤ 150 MB |

### iPhone result (14 Dec 2026)
Kaan's iPhone: `iPhone18,2 | mobile | Apple A19 Pro GPU (Apple9) | 1320x2868`, build 2b85322 (includes Phase 2 steps 2.1–2.2).

| Metric | Result | Budget |
|---|---|---|
| Frames / hitches | 3,598 / 0 | no frame > 50 ms |
| Average FPS | 120 (ProMotion cap) | ≥ 60 |
| 1% low FPS | 109 | ≥ 30 |
| Slowest frame | 32 ms | < 50 ms |
| Draw calls (max) | 86 | ≤ 100 |
| Triangles on screen (max) | 94k | ≤ 300k |
| Resident chunks (max) | 42 | ≤ 45 (PoC) |
| Chunk build (worker, max) | 5.9 ms | ≤ 8 ms |
| Chunk attach (main, max) | 0.9 ms | ≤ 2 ms |
| Peak memory | not reported (release builds return 0) | ≤ 150 MB |

This is a top-end phone, so it proves correctness more than headroom. A low/mid-range device run is still needed before Phase 2 scales the map. Colours on device: no complaints reported.
