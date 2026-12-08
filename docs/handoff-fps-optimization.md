# Handoff: 2D Plan FPS Optimization (target: 100+ fps constantly)

**Goal:** raise steady-state 2D Plan from ~50–60 fps to **100+ fps constantly** (~10 ms/frame budget).
The profiling (`docs/2d-fps-profiling.md`) found the bottleneck; implement the ranked fixes below.

**Prerequisite (decide first):** the game caps at 60 fps + VSync by default (`ui/settings_panel.gd`
forces `Engine.max_fps=60` on first launch; the FPS dropdown default index = 60). Raise the cap to
120/Unlimited + VSync off so >60 fps can display. **Decision needed:** change the default in code, or
leave it for the user to set in Settings? (Confirm with the lead before changing the default.)

## Environment
- Repo `E:\Projects\idk-demo`; Godot project `new-game-project\` (every Godot command needs `--path new-game-project`).
- Godot: `E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`
- Probe: `& $g --headless --log-file E:\Projects\idk-demo\<n>.log --path new-game-project -s res://tools/<t>.gd`
- Baseline: `84fb13c` (alpha.48). Read `AGENTS.md` (conventions + pitfalls) + `docs/2d-fps-profiling.md` (the measurements + evidence).

## The bottleneck (from the profiling)
- **PRIMARY:** GPU vertex load of `SubdivisionBordersMesh` — 5,132,296 verts / 2,566,148 tris in ONE un-culled `MeshInstance2D` (86% of per-frame vertex volume), redrawn in full every frame at every zoom. Godot 2D doesn't cull it → ~95% of verts are vertex-processed while offscreen at typical zoom.
- **SECONDARY:** the text overlay's `_draw()` costs 3–6 ms of CPU every frame while the camera moves (it re-scans all 1,086 regions per redraw, though only a handful are on screen).
- **NOT** bottlenecks: draw calls (~6–10, batching complete), game logic (0.1–0.4 ms/frame), the streaming build (gated, transient).

## Task (in priority order)
1. **Viewport chunk-culling of the subnational borders mesh** (biggest win): split `_sub_borders_mesh_instance` into a grid of chunk `MeshInstance2D`s (by Mercator bounds); toggle `visible` per frame against the visible world rect. Ribbon segments are self-contained 4-vert quads → **seam-free splitting** (assign each ring's segments to chunks; duplicate straddling rings). Fold `CountryBordersMesh` (688k verts) into the same pass. Expected: ~85–95% of the 5.1M verts culled at country zoom → ~1.2–1.5M/frame.
2. **Zoom-gated subnational borders (LOD-lite):** hide the subnational mesh below a zoom threshold (lines are screen-constant ~1.5 px and become sub-pixel noise at world zoom); or build a simplified-geometry LOD mesh for world view. Big win at world zoom. *(Visual/design decision — confirm the threshold with the lead.)*
3. **Overlay `_draw()` reduction:** keep a dense set of regions-with-buildings instead of scanning all 1,086 per redraw; spatial-grid bucket sub-region names by Mercator bounds so only near-viewport regions are checked; optionally raise the overlay redraw threshold from 1 px to ~3 px. Wins 2–5 ms on motion frames.
4. **(Optional diagnostic) D3D12 → OpenGL3 driver experiment** (one-line `project.godot` change) — test whether the D3D12 2D path carries overhead.

## Guardrails
- Do **NOT** regress the 120 ms single-frame stall gate (leg 2c): re-run `diag_d16_chunk_budget.gd` + `render_profile.gd`; every frame < 120 ms. Chunk-culling must not break the dataset-revision restream (`diag_2d_sub_conquest_visible.gd` SUBCONQ_PASS) or the cache (`diag_vector2d_cache_verify.gd` V2DCACHE_PASS).
- Wrap-copy edges at ±180° + chunk bookkeeping on the dataset-revision restream are the risky parts — handle the dateline carefully.
- Preserve conventions (tabs, snake_case, no magic numbers, preserve comments). Read `vector_map_2d.gd` around each change.
- The region-count/geometry reduction (the region rework) is a **separate workstream** (another agent) — do **NOT** touch the dataset; your fixes are render-side (culling/LOD/overlay), not geometry.

## Verification
- Headless: `diag_d16_chunk_budget.gd` + `render_profile.gd` (< 120 ms/frame), `diag_2d_sub_conquest_visible.gd` (SUBCONQ_PASS), `diag_vector2d_cache_verify.gd` (V2DCACHE_PASS), `diag_split_seam.gd` (SEAM_DONE), smoke (`--quit-after 3`, exit 0).
- **LIVE GAME (the real test — headless can't render):** Monitor panel FPS + CPU/GPU frame-time split at idle **and** while panning, at world zoom **and** country zoom; draw-call count (expect ~6–10); confirm GPU ≫ CPU. Target 100+ fps.
- Report: before/after fps + frame-time at idle/pan/world-zoom/country-zoom, the vertex counts after culling, + any deviations.

## Deliverables
- The render-side optimizations (#1, #2, #4) in `vector_map_2d.gd` (+ the fps-cap default change if in scope).
- Report with the live-game fps results.
- **Do NOT commit/push** — the lead reviews + commits with permission.

## What NOT to do
- Do NOT touch the region dataset (separate workstream). Do NOT regress the 120 ms gate or the 2D visibility/cache/seam probes. Do NOT change the conquest mechanic.