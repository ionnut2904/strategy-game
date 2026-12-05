# AGENTS.md — Strategic World Conquest (idk-demo)

This file instructs AI coding agents working in this workspace on everything they need to know about
the project, its game design, tools, architecture, and conventions.

---

## 🗂️ Workspace Layout

```
E:\Projects\idk-demo\
├── .agents\
│   ├── AGENTS.md          ← this file
│   └── mcp_config.json    ← MCP server registration (Godot MCP)
├── CHANGELOG.md           ← changelog tracking game modifications
└── new-game-project\      ← Godot 4 project root
    ├── project.godot
    ├── main.tscn           ← main scene
    ├── main.gd             ← game controller (3D globe, camera, combat, UI)
    ├── game_state.gd       ← autoload singleton (country data, factions, phases)
    ├── game_rules.gd       ← autoload singleton (cooldowns, growth, combat math)
    ├── map_2d.gd           ← 2D equirectangular map renderer (SubViewport)
    ├── map_2d.tscn
    ├── parse_svg.js        ← Node.js: SVG → world_regions.json
    ├── assets\
    │   ├── world_blank.svg         ← source SVG (Wikimedia equirectangular)
    │   └── world_regions.json      ← parsed country polygon data (generated)
    └── docs\
        ├── world_gen.md    ← full pipeline documentation (read this first!)
        └── rules_pipeline.md ← game rules calculation pipeline
```

---

## 📚 Reference Docs (Always Read First)

Before modifying any map/rendering/coordinate/rules logic, read these:

- **[world_gen.md](../new-game-project/docs/world_gen.md)** — Complete pipeline: SVG → JSON → 3D globe.
  Documents coordinate spaces, known bugs, UV conventions, and critical cautions.
- **[rules_pipeline.md](../new-game-project/docs/rules_pipeline.md)** — Game rules and combat calculation pipeline details.
- **[game_plan.md](../game_plan.md)** — High-level game design document: features, milestones, faction design, and roadmap.

---

## 🎮 Game Overview

**"Strategic World Conquest"** is a turn-based / real-time hybrid 3D strategy game built in Godot 4.
The player picks a starting country on an interactive 3D globe, then expands by attacking
neighboring countries. Three AI factions (Red Alliance, Green Republic, Yellow Empire) compete
simultaneously. The goal: conquer all 201 countries.

### Game Phases (stored in `GameState.current_phase`)

| Phase | Description |
|---|---|
| `"menu"` | Main menu is shown, globe is decorative |
| `"starting_selection"` | Player clicks any neutral country to claim it |
| `"waiting_for_first_move"` | Starting country claimed; player must make first attack |
| `"playing"` | Main game loop: troops grow every second, AI runs every second |
| `"game_over"` | Victory or defeat screen |

### Factions

| Key | Name | Color |
|---|---|---|
| `"neutral"` | Neutral | Dark Grey |
| `"player"` | Player Faction | Blue `#1a66e5` |
| `"ai_red"` | Red Alliance | Red `#e53333` |
| `"ai_green"` | Green Republic | Green `#33cc4d` |
| `"ai_yellow"` | Yellow Empire | Gold `#e6b21a` |

Faction data lives in `GameState.FACTIONS` (const dict).

### Combat Rules

- **Attack:** source sends 50% of its troops. If `attack_force > target.army_strength`, territory is captured with remaining troops.
- **Reinforce:** attacking a friendly territory adds troops instead.
- **Adjacency:** `are_neighbors()` in `main.gd` uses centroid distance `< 35°` (lon/lat degrees). Not pixel-perfect but functional.
- **AI turn:** runs every second. AI attacks if `army_strength > 15` and it is stronger than the target by more than 5.
- **Troop growth:** all non-neutral territories gain +1 troop per second.

---

## 🛠️ Tech Stack

| Layer | Technology |
|---|---|
| Game engine | **Godot 4.7** (Forward Plus renderer, D3D12 on Windows) |
| Physics | **Jolt Physics** (3D) |
| Scripting | **GDScript** (`.gd` files) |
| Data pipeline | **Node.js** (`parse_svg.js`) |
| Country data | **JSON** (`assets/world_regions.json`) |
| Map source | Wikimedia BlankMap equirectangular SVG |
| MCP tooling | `@coding-solo/godot-mcp` via `npx` |

---

## 🔧 MCP Tools (Godot MCP)

The Godot MCP server is registered in `.agents/mcp_config.json` and exposes tools to control the
Godot editor and running project. Use these tools to interact with Godot without manual steps:

| Tool | Purpose |
|---|---|
| `launch_editor` | Launch the Godot editor for this project |
| `run_project` | Start the game (play mode) |
| `stop_project` | Stop the running game |
| `get_debug_output` | Read Godot's stdout / error log |
| `create_scene` | Create a new `.tscn` scene file |
| `add_node` | Add a node to an open scene |
| `save_scene` | Save the current scene |
| `load_sprite` | Load a texture/sprite resource |
| `export_mesh_library` | Export a MeshLibrary resource |
| `get_uid` | Get the UID of a resource |
| `update_project_uids` | Refresh UID cache |
| `get_godot_version` | Check running Godot version |
| `list_projects` | List known Godot projects |
| `get_project_info` | Inspect project settings |

> **Workflow:** Always `launch_editor` first if the editor is not open, then `run_project` to test.
> Use `get_debug_output` to check for GDScript errors after any code change.

### Regenerating `world_regions.json`

```powershell
# Run from the new-game-project directory
node parse_svg.js
# Expected: "Processed 243 SVG groups → 201 unique countries."
```

Then reload in Godot — `GameState._ready()` picks it up automatically.

---

## 📐 Coordinate Systems (CRITICAL — Do Not Mix These Up)

There are **four distinct coordinate spaces** in this project. Always know which one you're in:

| Space | X range | Y range | Y direction | Used in |
|---|---|---|---|---|
| **Geographic lon/lat** | −180 to +180 | −90 to +90 | +Y = North | JSON, `get_country_at()`, `get_lat_lon_from_point()`, `center_2d` |
| **Texture pixels** | 0 to 4096 | 0 to 2048 | +Y = South | `to_pixel()`, `draw_polygon()` in `map_2d.gd` |
| **Godot sphere UV** | 0.0 to 1.0 | 0.0 to 1.0 | +V = South | `SphereMesh` internal |
| **Godot 3D local** | −1 to +1 | −1 to +1 | +Y = Up | `to_local()`, raycasting in `main.gd` |

### Conversion Formulas

```gdscript
# Geographic → Texture pixels (map_2d.gd: to_pixel)
pixel_x = (lon + 180.0) * (4096.0 / 360.0)
pixel_y = (90.0 - lat)  * (2048.0 / 180.0)   # Y is flipped!

# Sphere hit point → lon/lat (main.gd: get_lat_lon_from_point)
lat = rad_to_deg(asin(clamp(p.y, -1.0, 1.0)))
lon = rad_to_deg(atan2(p.z, p.x))
```

### ⚠️ Known Pitfalls

- **Never** pass pixel coordinates to `get_country_at()` — it expects geographic degrees.
- **Never** add `uv1_scale = Vector3(1, -1, 1)` on the globe material. The `to_pixel()` Y-flip already handles orientation; doubling it breaks the map.
- **Never** re-add `Geometry2D.offset_polygon(poly, 0.0)` to clean polygons — it silently returns empty arrays for many valid country shapes.
- The default camera looks at +Z, which is 90°E (Indian Ocean). Rotate `GlobeMeshInstance` by **−90° Y** to start with Europe visible.

---

## 🏗️ Architecture & Key Scripts

### `game_state.gd` — Autoload Singleton

Loaded as `GameState` at startup. Owns all country data and game phase.

```gdscript
GameState.countries       # Dict: code (String) → { id, name, owner, army_strength, polygons, center_2d }
GameState.current_phase   # String: "menu" | "starting_selection" | "waiting_for_first_move" | "playing" | "game_over"
GameState.FACTIONS        # Const dict: faction_key → { name, color }
GameState.COUNTRY_NAMES   # Const dict: ISO3 code → full name (201 entries)
GameState.get_country_at(lon, lat)  # → ISO3 code or ""
GameState.calculate_centroid(polygons)  # → Vector2 (lon, lat)
```

### `main.gd` — Scene Root (Node3D)

Controls camera, globe interaction, UI state machine, and combat resolution.

Key methods:
- `_on_globe_input_event()` — raycasting → country hover/click
- `select_country(code)` — handles phase-aware click logic
- `launch_attack(source, target)` — resolves combat
- `claim_starting_country(code)` — sets up factions at game start
- `run_ai_turns()` — runs every second during `"playing"` phase
- `are_neighbors(code1, code2)` — centroid distance < 35° check
- `check_win_conditions()` — detects player victory/defeat

### `map_2d.gd` — Node2D (inside SubViewport)

Renders a 4096×2048 equirectangular texture that is then applied to the 3D sphere.

Key methods:
- `scale_polygons()` — converts geographic coords → pixel coords once on startup
- `to_pixel(pt)` — geographic lon/lat → texture pixel
- `set_hovered_country(code)` / `set_selected_country(code)` — trigger redraw
- `_draw()` — draws ocean background, country fills (faction-colored), and borders

### `parse_svg.js` — Node.js Script

Reads `assets/world_blank.svg` and writes `assets/world_regions.json`.
- Handles Inkscape's multiline `<g>` tags (regex uses `[^>]+` not `\s+class=`)
- Merges multiple groups per country (overseas territories, islands)
- Output: `{ "ISO3": { "id": "ISO3", "polygons": [[[lon, lat], ...], ...] } }`

---

## 🚦 Coding Conventions

- **GDScript style:** use tabs for indentation, `snake_case` for variables/functions, `PascalCase` for node names.
- **No magic numbers:** define constants for sizes/speeds (`MAP_WIDTH`, `SCALE_X`, etc.).
- **Preserve all comments and docstrings** unrelated to your changes.
- **After any `.gd` change:** use `get_debug_output` MCP tool to verify no errors.
- **After SVG changes:** re-run `node parse_svg.js` and reload the Godot project.
- **Autoload access:** use `GameState.xxx` directly — it is registered as an autoload in `project.godot`.
- **SubViewport texture:** the texture is applied as `albedo_texture` on a `StandardMaterial3D`. Do not change `texture_filter` away from `TEXTURE_FILTER_LINEAR_WITH_MIPMAPS`.
- **Physics engine:** Jolt Physics (3D). Do not switch to GodotPhysics3D without testing.
- **Changelog updates:** Every time you modify anything in the game codebase, you MUST document the change in the root [CHANGELOG.md](file:///E:/Projects/idk-demo/CHANGELOG.md).

---

## 🔗 Quick Links

- [AGENTS.md](.agents/AGENTS.md) — this file
- [game_plan.md](game_plan.md) — game design & roadmap
- [world_gen.md](new-game-project/docs/world_gen.md) — map pipeline documentation
- [main.gd](new-game-project/main.gd) — main game controller
- [game_state.gd](new-game-project/game_state.gd) — autoload singleton
- [map_2d.gd](new-game-project/map_2d.gd) — 2D map renderer
- [parse_svg.js](new-game-project/parse_svg.js) — SVG parser
- [project.godot](new-game-project/project.godot) — Godot project settings
