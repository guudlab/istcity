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
