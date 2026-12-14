# Rendering notes

## Exposure / colour balance (Dec 2026)
- Ground: `src/map/shaders/ground_grid.gdshader`, `base_color` is an sRGB `source_color`.
- Buildings/roads: one `StandardMaterial3D` (`MapMaterials.buildings()`), vertex colours from
  `BuildingMeshBuilder.CATEGORY_COLORS`, multiplied by `albedo_color = 0.5` so lit roofs sit at the
  same brightness as the ground under the current sun (0.85, warm) + ambient colour (0.45).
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

iPhone numbers: pending.
