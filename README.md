# ISTCITY

A mobile-first online city simulation on the real map of Istanbul, built with Godot 4 and GDScript.

> **Status:** planning. Phase 1 (technical proof of concept) is designed but not implemented yet. See `ROADMAP.md`.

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

## Getting started (after Phase 1 step 1.0)
```
node tools/osm-pipeline/build.ts --region historical_peninsula_poc
godot --path client          # open in editor, run scenes/main.tscn
```

## Data and licence
Map data © OpenStreetMap contributors, available under the Open Database Licence (ODbL). Attribution is shown in-game.
