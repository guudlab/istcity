# ISTCITY

A mobile-first online city simulation on the real map of Istanbul, built with Godot 4 and GDScript.

> **Status:** Phase 1 (technical proof of concept) in progress. Step 1.0, the project skeleton, is done. See `ROADMAP.md`.

## Documents
| File | What it is |
|---|---|
| [GDD.md](GDD.md) | Game design: vision, pillars, decisions, open questions |
| [TECHNICAL_ARCHITECTURE.md](TECHNICAL_ARCHITECTURE.md) | Architecture, scene hierarchy, scripts, data pipeline, risks, budgets |
| [ROADMAP.md](ROADMAP.md) | Phases and the step-by-step Phase 1 plan |
| [CLAUDE.md](CLAUDE.md) | Rules for AI agents working in this repo |

## Planned repository layout
```
client/              Godot 4 project
tools/osm-pipeline/  OpenStreetMap → map chunk converter (TypeScript, Node 24)
docs/                Additional design notes
```

## Requirements (Phase 1)
- Godot **4.8.x** (standard, not .NET) + Android export templates
- Node.js **24+** (runs the TypeScript pipeline directly)
- Android SDK / a test phone for device builds
- iOS builds need macOS + Xcode (not available yet)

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
The map data pipeline (`tools/osm-pipeline`) arrives in Phase 1 step 1.1.

## iPhone builds
Every PR and every push to `main` builds an unsigned `.ipa` on GitHub Actions. Download it from the **ios-latest** release (or the PR's build artifacts) and install with Sideloadly. See [docs/IOS_BUILDS.md](docs/IOS_BUILDS.md).

## Third-party code
- [GUT 9.7.1](https://github.com/bitwes/Gut) (MIT), vendored in `client/addons/gut`, dev/test only.

## Data and licence
Map data © OpenStreetMap contributors, available under the Open Database Licence (ODbL). Attribution is shown in-game.
