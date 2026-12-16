# CLAUDE.md — working rules for AI agents on iCityLive

Read `TECHNICAL_ARCHITECTURE.md`, `ROADMAP.md` and `GDD.md` before changing code. They are the source of truth; if code and docs disagree, fix one of them in the same change.

## Ground rules
- **Architecture first.** Do not implement a major feature until its section exists in `TECHNICAL_ARCHITECTURE.md` and Kaan has approved it.
- **Work incrementally** through `ROADMAP.md` steps. Each step: code + tests + doc update. Stop at the marked checkpoints and report.
- **No fake integrations.** Never pretend Supabase, PostGIS or the backend are connected. Document interfaces; add a mock only when a task explicitly calls for one, and name it `Mock*` / `*_mock.gd`.
- **Client is never authoritative** for money or ownership. No client-side writes of ownership/economy state, ever.
- **Map data ≠ game state.** Chunk files hold geometry and descriptive tags only. Renderers know buildings by `building_id`; ownership lives behind `PropertyService`.
- **Never load the whole city.** Everything goes through chunks.
- **Mobile budgets** (architecture §11) are requirements, not aspirations. Measure before and after rendering changes.
- **Minimal dependencies.** Client: GUT only (dev). Pipeline: zero npm deps. Server: `postgres` only (approved by Kaan, PR 36). Ask before adding any.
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
.claude/skills/     third-party agent skills (see THIRD_PARTY.md)
tools/osm-pipeline TypeScript OSM → chunk pipeline (node:test)
server/            TypeScript API (Supabase Edge Function + Node entry, node:test), architecture §14
docs/              extra design notes
```

## Commands
```
# pipeline (run inside tools/osm-pipeline)
node --test "test/**/*.test.ts"
node fetch.ts --region historical_peninsula_poc   # needs Overpass access; commit raw/*.gz
node build.ts --region historical_peninsula_poc   # commit client/data/map output
node build.ts --region historical_peninsula --export-buildings   # + out/<id>.buildings.ndjson.gz for the server import (not committed)
# server (run inside server/)
node --test "test/**/*.test.ts"
SUPABASE_URL=https://<ref>.supabase.co node dev.ts   # local API on :8787
node economy_report.ts ../tools/osm-pipeline/out/historical_peninsula.buildings.ndjson.gz   # price/income distribution (§15)
DATABASE_URL=postgres://... node ledger_check.ts   # ledger health check (§15.4), exit 1 on a problem
# DB tests need a PostGIS: docker run -d -e POSTGRES_PASSWORD=pw -p 55432:5432 postgis/postgis:17-3.5
#   or without Docker (Ubuntu, as CI does): apt-get install postgresql-16 postgresql-16-postgis-3, start it, set a password
TEST_DATABASE_URL=postgres://postgres:pw@localhost:55432/postgres node --test "test/**/*.test.ts"
# client tests (headless; config in client/.gutconfig.json)
GODOT=/path/to/godot scripts/test-client.sh                 # Linux/macOS/CI
$env:GODOT="...\Godot_v4.8-stable_win64_console.exe"; .\scripts\test-client.ps1   # Windows
scripts/test-client.sh -gselect=test_app_config            # run one test script
```
- Commit the `*.uid` files Godot generates next to scripts; never commit `client/.godot/`.
- `project.godot` is rewritten by the editor; edit settings in the editor or via a headless script, not by hand where avoidable.

## Agent skills (`.claude/skills/`)
- Third-party Godot/game-dev skills live in `.claude/skills/` (source, licence and selection in `.claude/skills/THIRD_PARTY.md`). Use them for engine know-how and their checks, e.g. `python3 .claude/skills/godot-nodes-scenes/scripts/check_godot_project.py client` after moving or adding scenes/resources.
- **This file and the docs above win** over any skill. In particular: Godot **4.8.x** (skills say 4.7); tests use **GUT** via `scripts/test-client.sh` (do not add a hand-rolled runner); no new dependencies or addons; the client is never authoritative and there is no fake backend; the game is **portrait and touch-first** (ignore gamepad/desktop-resolution defaults); mobile budgets come from architecture §11.
- Do not add the upstream router, hooks, `settings.json` or other skill collections without Kaan's approval. Keep skill files unmodified so they can be updated from upstream.

## Testing
- Every new pure function gets unit tests. Integration tests for loading, streaming and selection.
- After a failure, re-run only the failing tests while fixing.
