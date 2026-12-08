# 2D Plan FPS Profiling Report — 2026-12-08

## Verdict

Steady-state 2D Plan is **GPU-bound on one monster mesh**, not draw calls, not game logic, not the
streaming build. The subnational borders mesh is **5,132,296 vertices / 2,566,148 triangles in a single
un-culled `MeshInstance2D`** (86% of all per-frame vertex volume), redrawn in full every frame at every
zoom. Second lever: the screen-space text overlay's `_draw()` costs **3–6 ms of CPU every frame while the
camera moves** (it scans all 1,086 regions per redraw). Also: **the game ships with a 60 fps cap + VSync
by default** — it cannot display >60 fps until the cap is raised (Settings → FPS dropdown;
`FPS_OPTIONS=[30,60,120,144,240,0]`, default index 1 = 60, first-launch also sets `Engine.max_fps=60` +
VSync in `ui/settings_panel.gd`).

Measured headlessly (Godot 4.7.2, exit 0 runs). No game code modified. Throwaway probe left untracked:
`tools/diag_2d_census_probe.gd`; logs `profile_render.log`, `profile_d16.log`, `profile_census*.log` at
repo root (untracked).

## 1. Measured headless numbers

### Mesh / draw-call census (201 countries, 1,086 subnational regions, 898,987 points, 174 capitals)

| Mesh (all `visible=true`, 1 surface each) | Verts | Tris |
|---|---|---|
| `CountryFillsMesh` | 172,108 | 165,674 |
| `CountryBordersMesh` | 688,432 | 344,216 |
| **`SubdivisionBordersMesh`** | **5,132,296** | **2,566,148** |
| **Total per frame** | **5,992,836** | **3,076,038** |

- Countries/borders **are fully batched** (one mesh each, per-country geometry cached in
  `_country_geo_cache`, 201 entries, 244 wrap copies). The historical ~22,400 draw calls are gone:
  steady-state draw calls ≈ **6–10** (3 batched meshes + 2 ocean ColorRects + graticule + highlight/
  combat nodes + overlay text). **Draw calls are not the problem.**
- Ribbon math: 898,987 source points → 1,283,074 ribbon quads → 5.13M verts (**5.7× expansion**: 4
  verts/segment, no vertex sharing, + wrap copies + ring closure). Sub-mesh = 86% of verts, 83% of tris.
- **No viewport culling anywhere on the meshes**: Godot 2D does not cull MeshInstance2D, and the meshes
  span the whole world (±180° + wrap copies). At typical zoom (~1.2) the viewport covers ~3% of world
  width → **~95%+ of the 5.1M verts are offscreen but still vertex-processed every frame**. Only the
  graticule and text are manually culled.

### Build / rebuild / streaming (stutter side — confirmed healthy)

- `diag_d16_chunk_budget.gd`: **PASS** both gates. Vector path (the 2D Plan one): 105 chunks, total
  1,028 ms, **avg 9.8 ms/frame, max 49.6 ms** (gate 120 ms). On the newer 1,086-region dataset: 104
  chunks, total 1.19–1.33 s, avg ~12.8 ms, max chunk 57–64 ms. Pixel path max 98.8 ms (that builder
  belongs to the disabled `map_2d` SubViewport — irrelevant to 2D Plan steady state).
- Enter 2D Plan: ~526–562 ms (cold country geometry); subnational build streams over ~1.3 s **after**
  entry — during that window each frame pays ~10–13 ms extra CPU (transient dip, not steady state).
- Conquest warm rebuild (per-country cache hit): **55.7 ms**; cold: 452 ms (8.1× cache speedup).
  On-change only, but a visible hitch per conquest in 2D.

### Game-logic tick — NOT a meaningful cost

- Small pipeline tick (no events): **best 0.13 ms / avg 0.41 ms**.
- Forced tick with growth+AI+ops events: 3.3 ms — fires only on growth/AI intervals, not every frame.
- Full `main._process` in 2D mode (fps label + tick + overlay guards): **0.14–0.22 ms**.
- → Game logic is ~0.1–0.4 ms/frame. **Rendering is the 16–20 ms, not logic.**

### Steady-state 2D CPU (post-build, isolated)

| Path | Cost | When it runs |
|---|---|---|
| `vector_map_2d._process` idle / panning | **3–7 µs** | every frame — trivial |
| Text overlay `_draw()` (troop labels OFF) | **2.8–4.6 ms** | every frame camera moves >1 px |
| Text overlay `_draw()` troops="3d" + all capitals | **4.9–6.1 ms** | same |
| Graticule `_draw_static_borders` | 0.5–2.6 ms | only when pan crosses cached rect / zoom threshold |
| Palette `_refresh_colors` | 0.18–0.29 ms | every frame only while combat flashes active |
| Hover sync (warm) / cold first hover | 2–41 µs / ~250 µs | on hover change |
| `_draw_highlights` hovered-sub fill | 166–339 µs / ~1 ms | on hover change |
| Hover pick (ocean worst / land) | 99–137 µs / 8–10 µs | per mouse-move beyond 1.5 px |
| Combat layer draw | ~20 µs | only with active ops |

The overlay `_draw()` scans **all 1,086 regions twice per redraw** (sub-name loop + building-icon loop
calling `GameState.get_region_buildings()` per region) plus 201 countries, even though typically <20
regions have buildings and only a handful are on screen.

## 2. Bottleneck diagnosis

1. **Primary: GPU vertex/rasterization load of the whole-world meshes — dominated by
   `SubdivisionBordersMesh` (5.13M verts / 2.57M tris, no culling, all zooms).** 6M verts / 3.1M tris
   per frame is the only number in the 10-ms-plus class; all measured CPU paths sum to ~0.5 ms idle and
   ~4–8 ms while panning. The 16–20 ms frame is therefore mostly GPU. The 50–60 wobble = frames
   occasionally exceeding 16.6 ms, worse while panning (overlay CPU + graticule redraws stack on top).
2. **Secondary: overlay `_draw()` CPU (3–6 ms/frame during camera motion)** — makes pan/zoom frames
   strictly worse than idle frames.
3. **Not bottlenecks:** draw calls (~6–10, batching complete), game logic (0.1–0.4 ms), streaming build
   (gated, transient), main viewport MSAA (0 — the 4× MSAA applies only to the disabled `MapViewport`).
4. **Prerequisite: the 60 fps cap + VSync default** means the Monitor can never show >60 until the user
   picks 120/Unlimited (and disables VSync, or uses a ≥120 Hz display).

## 3. RANKED optimizations to reach ~10 ms/frame

| # | Change | Where | Expected impact | Effort | Risk |
|---|---|---|---|---|---|
| **0 (prereq)** | Raise FPS cap to 120/Unlimited + VSync off | Settings / `video_prefs.cfg` — no code change | Unlocks >60 display | Trivial | None |
| **1** | **Viewport chunk-culling** of the subnational borders mesh: split `_sub_borders_mesh_instance` into a grid of chunk MeshInstance2Ds (by Mercator bounds), toggle `visible` per frame vs the visible world rect. Ribbon segments are self-contained 4-vert quads → **seam-free splitting**. Fold `CountryBordersMesh` (688k verts) into the same pass. | `vector_map_2d.gd` | **Big win at country zoom**: ~85–95% of 5.1M verts culled → ~1.2–1.5M/frame. Likely the single biggest step to 100 fps | Medium | Medium (wrap-copy edges at ±180°, chunk bookkeeping on restream) |
| **2** | **Zoom-gated subnational borders (LOD-lite)**: hide the mesh below a zoom threshold (lines are screen-constant ~1.5 px + sub-pixel noise at world zoom); or build a simplified-geometry LOD mesh for world view | `vector_map_2d.gd` | **Big win at world zoom** (eliminates the 5.1M-vert mesh when zoomed out); zero effect at country zoom | Small | Visual/design decision |
| **3** | **Geometry reduction**: fix the region dataset (fewer/lighter regions) + optional point simplification of the 898,987-point dataset | Dataset pipeline (separate workstream) | **Proportional at all zooms**: sub-mesh verts ≈ 5.71 × points; halving points halves the mesh | Depends on rework | Gameplay (region identity) |
| **4** | **Overlay `_draw()` reduction**: dense set of regions-with-buildings instead of scanning all 1,086; spatial-grid bucket sub-region names by Mercator bounds; optionally raise the redraw threshold from 1 px to ~3 px | `vector_map_2d.gd` `_VectorPlanTextOverlay._draw` | **Medium CPU win while panning/zooming**: ~2–5 ms/frame off motion frames | Small–Medium | Low |
| **5** | D3D12 → OpenGL3 driver experiment (one-line `project.godot` change, diagnostic) | `project.godot` | Unknown — D3D12 2D path may carry overhead | Trivial | Retest everything |
| **6** | Warm conquest rebuild hitch (55.7 ms): cache unified index tables instead of per-index GDScript append loops | `vector_map_2d.gd` `_rebuild_vector_geometry` | Stutter lever only (on-change) | Medium | Low |
| **7** | Shorten the post-entry streaming window (~1.3 s): raise `SUBNATIONAL_FRAME_POINT_BUDGET` toward gate headroom or pre-build during the 3D→2D fade | `vector_map_2d.gd` const / `main.gd` | Transient dip only | Small | Gate re-validation |

**Budget math:** #1 at country zoom (~6M → ~1.3M verts) + #4 (−3–5 ms motion CPU) should land GPU at
~4–8 ms → 100+ fps; #2 covers world zoom; #3 helps everywhere and is the durable fix. #1+#2 together
cover all zoom levels.

## 4. What MUST be validated in the live game (headless can't render)

1. Real fps + Monitor CPU/GPU frame-time split at idle and while panning — confirms the GPU-bound
   diagnosis (expect GPU ≫ CPU).
2. FPS cap/VSync state — verify Settings show 60; raise to 120/Unlimited, VSync off, retest.
3. Draw-call count in Monitor — expect ~6–10 (confirms batching complete).
4. fps at world zoom vs country zoom — #1 helps only the latter; #2/#3 the former.
5. Overlay cost with troops="3d" in real rendering — glyph rasterization may differ from headless.
6. Driver experiment (D3D12 vs OpenGL3) + post-change stutter re-checks (conquest 55.7 ms warm rebuild;
   streaming window max chunk).

## 5. Caveats

- **Dataset churn mid-session:** the census numbers reflect the **current** 1,086-region dataset
  (898,987 points); `render_profile`/`d16` numbers were measured on the older 1,009-region set (costs
  scale gently, ~8%).
- Throwaway probe `tools/diag_2d_census_probe.gd` left untracked; logs at repo root untracked. Nothing
  committed, nothing pushed, no game code touched.