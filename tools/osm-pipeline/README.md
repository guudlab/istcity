# OSM pipeline

Converts OpenStreetMap data into iCityLive map chunks for the Godot client.
Zero dependencies. Needs Node **22.18+** (Node 24 recommended), which runs TypeScript directly.

```
node fetch.ts --region historical_peninsula_poc   # download raw snapshot (needs internet access to Overpass)
node build.ts --region historical_peninsula_poc   # raw snapshot -> client/data/map/<region>/
node --test "test/**/*.test.ts"                   # unit + end-to-end tests on fixtures
```

## Flow
1. **fetch.ts** queries Overpass for `building=*` ways, building multipolygons and `highway=*` ways in the region's bbox.
   The response is stored as `raw/<region>.osm.json.gz` and **committed**, so builds are reproducible offline.
2. **build.ts** (pure logic in `src/pipeline.ts`): resolve multipolygons → project to local metres (`src/geo.ts`) →
   drop tiny/out-of-bbox footprints → Douglas–Peucker simplify (0.3 m) → fix winding → classify (`src/classify.ts`) →
   resolve heights → assign to 250 m chunks by centroid → cut roads at chunk lines → write binary chunks (`chunks/<i>_<j>.bin`, format in `src/binary.ts`) + `manifest.json`.
   It prints stats and exits non-zero if a data budget (`src/budgets.ts`) is exceeded.

## Conventions
- Coordinates: metres, x = east, z = south (Godot −Z is north), origin at lat 41.0082 / lon 28.9784.
- Rings are open; outer rings have a positive shoelace area over (x, z), holes negative.
- Building ids are OSM ids (`w123`, `r456`, `r456_1` for a multipolygon's 2nd outer). They are **map ids, not property ids**.
- Chunk files carry geometry and descriptive tags only. Never add prices, owners or other game state.
- `test/fixtures/geo_projection.json` is shared with the Godot client's projection tests; regenerate both sides together.
- `test/fixtures/chunk_v2.bin` (+ `chunk_v2.json`, the same chunk as JSON) is shared with the client's `BinaryChunkReader` tests. After a format change, regenerate the `.bin` from the `.json` with `encodeChunk` and update both readers.

## Licence
Map data © OpenStreetMap contributors, ODbL. The manifest carries the attribution string the client must display.
