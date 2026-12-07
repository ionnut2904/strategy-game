# AGENTS.md — Strategic World Conquest

Guide for AI coding agents working in this workspace. Everything below was verified against the
code on 2026-12-06 (Godot 4.7.2-stable, Node 24.18.0, Python 3.12.10).

## 1. What this is

A 3D/2D hybrid world-conquest strategy game in **Godot 4.7 (GDScript)**. The player claims a country
on an interactive globe and expands by launching timed military operations against neighbours; three
AI factions compete. Goal: conquer all **201** countries.

- **Repo root:** `E:\Projects\idk-demo` — docs, changelog, palette tooling, git repo
  (`github.com/ionnut2904/strategy-game.git`).
- **Godot project root:** `E:\Projects\idk-demo\new-game-project` — *every* Godot command needs
  `--path new-game-project`. This is the single most common mistake.
- **Do not touch:** `new-game-project-v1.0-backup\` is a committed v1.0 snapshot (32 tracked files).
  It is a restore point, not a second working copy.
- **Forward plan:** `ROADMAP.md` at repo root is the authoritative roadmap (locked design
  decisions D1–D14, milestones). Read it before planning any feature work; it supersedes
  `game_plan.md` / `game_plan_v2.md`.

### Layout

```
new-game-project/
├── project.godot              main scene res://scenes/main.tscn; Jolt physics; D3D12
├── scenes/    main.gd (2.2k L, controller) · globe_vector_map.gd (3D vector globe)
│              vector_map_2d.gd (2D Plan) · map_2d.gd (viewport/palette source)
├── state/     game_state.gd · game_rules.gd · multiplayer_manager.gd
│   └── rules/ pipeline.gd + base_rule.gd + cooldown/entrenchment/operations/economy/ai_decision
├── ui/        hud.gd · bottom_hud.gd · settings_panel.gd · ui_theme.gd (design tokens)
│   └── theme/game_theme.tres (GENERATED — do not hand-edit)
├── utils/     camera_controller.gd · sound_manager.gd
├── tools/     headless SceneTree scripts (see §4)
├── assets/    world_regions.json (201) · world_regions_subnational.json (893 after B1)
│              world_adjacency.json · capital_cities.json (174) · source SVGs
│              world_stats.json (B1 generated) + data_sources/raw + CREDITS.md
│              region_populations/features.json (B1 hooks) · region_id_map.json
└── docs/      world_gen.md · rules_pipeline.md   (read before map/rules work)
```

**Autoloads** (use directly, never instantiate): `GameState`, `GameRules`, `SoundManager`,
`MultiplayerManager`.

**Game phases** (`GameState.current_phase`): `menu` → `starting_selection` →
`waiting_for_first_move` → `playing` → `game_over`.

## 2. Run and verify

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'

# Smoke test — boots the real scene headless. MUST exit 0 with no SCRIPT ERROR.
& $g --headless --path new-game-project --quit-after 3

# Play the game (opens a window; you cannot see it — use the capture tools in §4)
& $g --path new-game-project
```

Expected smoke-test output: `Loaded 201 countries`, `Loaded 893 subnational regions`,
`Loaded 174 capital cities`, `Neighbor cache loaded ... 201 entries`.

**Always add `--log-file <workspace path>`.** Godot otherwise writes to `user://logs/`, which the
sandbox denies, producing scary `ERROR: Failed to open log file` noise on stderr that is unrelated
to your change. `ERROR: Failed to read the root certificate store` is likewise benign.

## 3. Tool usage

**Data pipeline** (run from `new-game-project\`):

| Command | Produces |
|---|---|
| `python generate_world_stats.py` | `world_stats.json` + `coverage_report.json` + B1 hooks from committed raw snapshots |
| `python generate_world_stats.py --refresh` | re-downloads `assets/data_sources/raw/` (network), then builds |
| `python generate_world_stats.py --check` | validation only (no writes) |
| `node parse_svg.js` | `world_regions.json` — 201 countries from `world_blank.svg` |
| `node parse_svg_v2.js` | `world_regions_subnational.json` — real admin regions |
| `node generate_adjacency.js` | `world_adjacency.json` — neighbour graph |
| `node download_subdivisions.js` | re-fetches `world_subdivisions.svg` (network) |

The B1 region rework is a gated headless step (dry-run by default; `WRITE=1` writes
`world_regions_subnational.json` + `region_id_map.json`):
`tools/regenerate_regions_v11.gd`. Run `tools/analyze_region_merge.gd` with the hooks
first and review the count; the current adopted V11+H1c result is 893 regions.

**UI theme** — `ui/theme/game_theme.tres` is generated from the tokens in `ui/ui_theme.gd`.
Change the tokens, never the `.tres`:

```powershell
python theme_palette_gen.py          # repo root: rewrites token block, emits out_game_theme.tres
python verify_palette.py             # repo root: read-only consistency report (never writes)
& $g --headless --log-file out.log --path new-game-project -s res://tools/regen_theme.gd
```

`verify_palette.py` compares the generated token block against `ui_theme.gd` and the `.tres`. It
currently reports real drift (~20 token values, 4 extra tokens) — that is the tool telling you the
truth, not a broken tool. Don't "fix" it by editing the `.tres` by hand.

`.agents/mcp_config.json` registers a Godot MCP server. If its tools are exposed in your session,
prefer them for editor/scene work; the CLI commands above are the fallback and always work.

## 4. Debugging

**Headless probes** are the fastest feedback loop — no editor, ~1 s:

```powershell
& $g --headless --log-file out.log --path new-game-project -s res://tools/<name>.gd
```

| Tool | What it tells you |
|---|---|
| `theme_probe.gd` | Godot version, theme loads, StyleBox types |
| `diag_mesh_coverage.gd` | 3D land-mesh holes: emitted vs shoelace area per country (~1.4 s) |
| `diag_holes.gd` | triangulation coverage + vertex collisions → `diag_holes.txt` |
| `diag_globe_capture.gd` | renders the real globe to PNG (`CAP_TARGETS`, `CAP_OUT` env) |
| `diag_game_capture.gd` | captures the **live game** camera to PNG (temporary autoload — remove after) |
| `diag_diff.gd` | pixel-diffs two PNGs → red-marked image (`DIFF_OUT` env) |
| `diag_geo_assembly.gd` | breakdown of the cached-globe rebuild (appends, index rebase, mesh upload, palette) — the pieces the streamed rebuild slices |
| `diag_split_seam.gd` | split → merge-back seam check: merged polygon count, area conservation, interior-seam count, selection-outline rebuild |
| `diag_vector2d_cache_verify.gd` | 2D per-country geometry cache: warm == cold byte-identical, one-country change == cold, prune, cold-vs-conquest timing |
| `diag_b1_economy.gd` | B1 data coverage/sums, income inequality, manpower/mobilize, occupation, casualties, tick + recalc perf |
| `diag_b1_save_migration.gd` | Pre-V11 save: region-id remap + legacy manpower/home defaults (needs `APPDATA` redirected to a workspace dir) |
| `diag_pixels.gd` | prints RGB at coordinates: `-- A.png B.png x,y` — **use absolute paths** |
| `preview.gd` | renders a menu screen with the live theme (`PREVIEW_OUT` env) |

You cannot see the game window, so **capture a PNG and read it** rather than guessing.

**Static check gotcha:** `--check-only --script` returns exit 0 only for scripts that *don't*
reference autoloads. Any script touching `GameState`/`GameRules` fails with
`Identifier not found` — that is a false positive, not a real error. Use it on `tools/*.gd` and
`state/rules/*` base classes only; use the smoke test (§2) for everything else.

**Where runtime state lives** (clear these when a bug looks impossible):
`user://saves/slot_N.json`, `user://achievements.cfg`, `user://video_prefs.cfg`.

**Log markers to grep for:** `TRIANGULATION_FAILED`, `SCRIPT ERROR`, `PLAYER_ECONOMY_TICK`.

## 5. Profiling

Performance regressions are a known risk here — the 2D renderer previously hit ~22,400 draw calls
and 430–511 ms frames before batching. Before/after any render or map change:

1. **Measure with a stopwatch harness**, the way `tools/` scripts already do:
   ```gdscript
   var t0 = Time.get_ticks_msec()
   # ...work...
   print("ELAPSED=", Time.get_ticks_msec() - t0, " ms")
   ```
   `game_rules.gd` already times neighbour-cache building this way.
2. **Time the headless pipeline** (`diag_mesh_coverage.gd`, ~1.4 s baseline) — a jump means you
   changed geometry emission, not just visuals.
3. **Compare captures**: `diag_globe_capture.gd` before and after, then `diag_diff.gd` to prove the
   pixels changed *and* nothing else did.
4. **In the editor**, watch the Monitor panel (FPS, CPU/GPU frame time, draw calls, memory) while
   zooming and toggling **Borders** / **2D Plan** — those are the hot paths.

Hot spots to re-check: `globe_vector_map.gd` triangle emission and subdivision,
`vector_map_2d.gd` border/fill mesh rebuilds, and per-frame `_draw()` in `map_2d.gd`.

## 6. Conventions

- **Tabs** for indentation, `snake_case` functions/vars, `PascalCase` node names and `class_name`.
- **No magic numbers** — `game_rules.gd` keeps tuning constants at the top (`ATTACK_COOLDOWN`,
  `AI_DECISION_INTERVAL`, `MAX_TROOPS`, …). Change them there, not at call sites.
- **New game logic goes in `state/rules/`** as a `BaseRule` subclass registered in
  `pipeline.gd`, not in `main.gd`. Declare `get_dependencies()` so `RuleDataContext` stays correct.
- **Preserve unrelated comments.** These files are large and heavily annotated.
- **Log every change** in the root `CHANGELOG.md` under a new `## [2.0.0-alpha.N]` heading.
- **Sandbox note:** the `write`/`edit` tools work inside `new-game-project\`, but confined
  PowerShell `Set-Content` is denied in subdirectories (allowed at the repo root). Use the file
  tools, or expect a denial.

### Pitfalls that have already cost time

- **Coordinate spaces are not interchangeable.** Geographic lon/lat (±180/±90, +Y = north) is what
  `GameState.get_country_at()` expects — never feed it pixels. Texture pixels are
  `8192×4096` (`map_2d.gd`: `MAP_WIDTH`/`MAP_HEIGHT`, Y flipped via `90 - lat`).
- **`docs/world_gen.md` is stale** on texture size (says `4096×2048`) and predates the vector
  renderers. Trust the code; treat that doc as history.
- Do **not** add `Geometry2D.offset_polygon(poly, 0.0)` to "clean" polygons — it silently returns
  empty arrays and makes countries vanish.
- Do **not** add `uv1_scale = Vector3(1, -1, 1)` to the globe material; `to_pixel()` already flips Y.
- `main.gd` is 2,200 lines. Read the surrounding function before editing; don't rewrite wholesale.

## 7. Read first, when relevant

| Task | Read |
|---|---|
| Map, coords, globe, borders | `new-game-project/docs/world_gen.md` (+ §6 pitfalls) |
| Combat, economy, AI, cooldowns | `new-game-project/docs/rules_pipeline.md` |
| Design direction / roadmap | **`ROADMAP.md` (authoritative — locked decisions D1–D14, milestones A1–A3 / B1–B6)**; `game_plan.md` / `game_plan_v2.md` are historical context only |
| What changed recently | `CHANGELOG.md` (newest first) |
| Open tasks | `.devtool/features/*.md` (gitignored kanban cards) |