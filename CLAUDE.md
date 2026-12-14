# CLAUDE.md — working rules for AI agents on ISTCITY

Read `TECHNICAL_ARCHITECTURE.md`, `ROADMAP.md` and `GDD.md` before changing code. They are the source of truth; if code and docs disagree, fix one of them in the same change.

## Ground rules
- **Architecture first.** Do not implement a major feature until its section exists in `TECHNICAL_ARCHITECTURE.md` and Kaan has approved it.
- **Work incrementally** through `ROADMAP.md` steps. Each step: code + tests + doc update. Stop at the marked checkpoints and report.
- **No fake integrations.** Never pretend Supabase, PostGIS or the backend are connected. Document interfaces; add a mock only when a task explicitly calls for one, and name it `Mock*` / `*_mock.gd`.
- **Client is never authoritative** for money or ownership. No client-side writes of ownership/economy state, ever.
- **Map data ≠ game state.** Chunk files hold geometry and descriptive tags only. Renderers know buildings by `building_id`; ownership lives behind `PropertyService`.
- **Never load the whole city.** Everything goes through chunks.
- **Mobile budgets** (architecture §11) are requirements, not aspirations. Measure before and after rendering changes.
- **Minimal dependencies.** Client: GUT only (dev). Pipeline: zero npm deps. Ask before adding any.
- Keep "© OpenStreetMap contributors" attribution visible in every build.

## GDScript conventions
- Godot 4.8.x; static typing everywhere; `class_name` for reusable types.
- `snake_case` files, functions, variables; `PascalCase` classes and nodes; `UPPER_SNAKE` constants.
- One responsibility per script; prefer pure helper classes (`RefCounted`) for math so they are unit-testable without a scene tree.
- Cross-system communication via `EventBus` signals or injected references; no deep `get_node("../..")` paths.
- Doc comments (`##`) on every public class and function.
- No per-frame allocations in hot paths (`_process`, input handlers).

## Layout
```
client/            Godot project (src/, scenes/, data/, tests/, addons/gut)
scripts/           test runners (test-client.sh / .ps1)
.github/workflows/ CI: headless GUT on every push and PR
tools/osm-pipeline TypeScript OSM → chunk pipeline (node:test)
docs/              extra design notes
```

## Commands
```
# pipeline (run inside tools/osm-pipeline)
node --test "test/**/*.test.ts"
node fetch.ts --region historical_peninsula_poc   # needs Overpass access; commit raw/*.gz
node build.ts --region historical_peninsula_poc   # commit client/data/map output
# client tests (headless; config in client/.gutconfig.json)
GODOT=/path/to/godot scripts/test-client.sh                 # Linux/macOS/CI
$env:GODOT="...\Godot_v4.8-stable_win64_console.exe"; .\scripts\test-client.ps1   # Windows
scripts/test-client.sh -gselect=test_app_config            # run one test script
```
- Commit the `*.uid` files Godot generates next to scripts; never commit `client/.godot/`.
- `project.godot` is rewritten by the editor; edit settings in the editor or via a headless script, not by hand where avoidable.

## Testing
- Every new pure function gets unit tests. Integration tests for loading, streaming and selection.
- After a failure, re-run only the failing tests while fixing.
