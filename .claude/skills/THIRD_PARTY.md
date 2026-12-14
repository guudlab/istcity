# Third-party agent skills

The skill folders in `.claude/skills/` are copied unmodified from
[gamedev-skills/awesome-gamedev-agent-skills](https://github.com/gamedev-skills/awesome-gamedev-agent-skills)
at commit `88cd631ecabee53d1a5d0bdb3e05bfab095249a8` (13 Dec 2026).
Copyright 2026 Abhishek Barali and contributors, Apache License 2.0:
see `LICENSE-awesome-gamedev-agent-skills` and `NOTICE-awesome-gamedev-agent-skills`.

Claude Code loads them automatically for sessions opened in this repository.
They are reference material only. Where a skill disagrees with `CLAUDE.md`,
`TECHNICAL_ARCHITECTURE.md`, `ROADMAP.md` or `GDD.md`, the project docs win
(see the "Agent skills" section of `CLAUDE.md`).

| Skill | Why it is here |
|---|---|
| `godot-gdscript` | Typed GDScript, lifecycle, `await` pitfalls; headless compile check for every `.gd` |
| `godot-gdscript-headless-testing` | Headless runs and CI exit codes (we keep GUT as the runner) |
| `godot-nodes-scenes` | Scenes, instancing, autoloads; read-only `check_godot_project.py` for broken `res://` paths and uids |
| `godot-signals-groups` | Signals and event-bus patterns (`EventBus`) |
| `godot-resources` | Custom `Resource` data (chunk/config data) |
| `godot-3d-essentials` | Camera3D, lights, environment, renderer limits for the isometric 3D view |
| `godot-ui-control` | Control layout, themes, the info bottom sheet |
| `game-ui-ux` | Safe-area insets, screen stack, HUD from events |
| `godot-shaders` | Building/ground/highlight shaders |
| `godot-export` | CLI exports for the iOS/Android CI builds |
| `performance-optimization` | Frame-time measurement and budgets (architecture §11) |

Skipped from the same repo: the router (it routes across all 79 skills, most of
which are not installed), other engines (Unity, Unreal, web, Roblox, Ebitengine…),
genres (platformer, RPG, roguelike…), 2D movement, tilemaps, physics, C#,
`godot-multiplayer` (ENet peer hosting; our backend is an authoritative HTTP API,
architecture §9), `save-systems` (game state is server-side), `camera-systems` and
`input-systems` (follow cameras and gamepad rebinding; our camera is a touch map
camera), asset-generation and store-publishing workflows.

To update: copy the folders again from a newer commit, update the commit above,
and re-check them against `CLAUDE.md`.
