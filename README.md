# iCityLive

A mobile-first online city simulation on the real map of Istanbul, built with Godot 4 and GDScript.

> **Status:** Phase 1 (technical proof of concept) is feature-complete: real Sultanahmet buildings from OpenStreetMap in a portrait, isometric view; touch camera; tap to select; building info sheet; an on-device performance test. Waiting for iPhone performance numbers. See `ROADMAP.md` and `docs/KNOWN_ISSUES.md`.

## How to play the PoC
- **One finger:** drag the map. **Two fingers:** pinch to zoom, twist to rotate, drag up/down together to tilt.
- **Tap a building:** it turns gold and a sheet shows its name or address, type, floors, height and footprint. "Satın al" stays disabled until the game server exists. **Odakla** frames the building, **✕** closes.
- **Perf testi** (top right): a 30 s camera tour, then a result card against the performance budgets. **Kopyala** copies the numbers.
- Desktop: left/middle drag pans, right drag rotates and tilts, wheel zooms, WASD/QE/RF/+/- and Home.

## Documents
| File | What it is |
|---|---|
| [GDD.md](GDD.md) | Game design: vision, pillars, decisions, open questions |
| [TECHNICAL_ARCHITECTURE.md](TECHNICAL_ARCHITECTURE.md) | Architecture, scene hierarchy, scripts, data pipeline, risks, budgets |
| [ROADMAP.md](ROADMAP.md) | Phases and the step-by-step Phase 1 plan |
| [CLAUDE.md](CLAUDE.md) | Rules for AI agents working in this repo |
| [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) | Known issues and gaps at the end of Phase 1 |
| [docs/RENDERING_NOTES.md](docs/RENDERING_NOTES.md) | Colour tuning, off-screen renders, performance test |
| [docs/IOS_BUILDS.md](docs/IOS_BUILDS.md) | Installing the unsigned iPhone build |

## Repository layout
```
client/              Godot 4 project
tools/osm-pipeline/  OpenStreetMap → map chunk converter (TypeScript, Node 24)
docs/                Additional design notes
```

## Requirements (Phase 1)
- Godot **4.8.x** (standard, not .NET) + Android export templates
- Node.js **24+** (runs the TypeScript pipeline directly)
- Nothing else for iPhone testing: GitHub Actions builds the `.ipa` (see below)

## Getting started
1. Install Godot **4.8** (standard build) from https://godotengine.org/download.
2. Open `client/project.godot` in the editor and press Play (F5).
3. Run the tests headless:
   ```
   # Windows (PowerShell)
   $env:GODOT="C:\path\to\Godot_v4.8-stable_win64_console.exe"; .\scripts\test-client.ps1
   # Linux / macOS
   GODOT=/path/to/godot scripts/test-client.sh
   ```
4. Rebuild the map data (optional): `cd tools/osm-pipeline && node --test "test/**/*.test.ts" && node build.ts --region historical_peninsula_poc`. See `tools/osm-pipeline/README.md`.

## iPhone builds
Every PR and every push to `main` builds an unsigned `.ipa` on GitHub Actions. Download it from the **ios-latest** release (or the PR's build artifacts) and install with Sideloadly. See [docs/IOS_BUILDS.md](docs/IOS_BUILDS.md).

## Third-party code
- [GUT 9.7.1](https://github.com/bitwes/Gut) (MIT), vendored in `client/addons/gut`, dev/test only.

## Data and licence
Map data © OpenStreetMap contributors, available under the Open Database Licence (ODbL). Attribution is shown in-game.
