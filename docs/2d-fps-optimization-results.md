# 2D Plan FPS Optimization — Results (2026-12-08)

**Outcome: steady-state 2D Plan now runs at the 144 fps present cap (6.94 ms/frame) on the test
machine, up from 74 fps (13.46 ms), with the 60 fps cap / VSync defaults left untouched as an open
decision.** The primary fix is viewport chunk-culling of the batched border meshes; the secondary
fix is the text-overlay `_draw()` reduction. The measured GPU vertex volume for the subnational
layer drops by ~96–98% at country zoom.

Baseline commit `84fb13c` (alpha.48; HEAD was `6128b06`, docs only). All work is render-side in
`scenes/vector_map_2d.gd` (+ a revision counter in `state/game_state.gd`); the region dataset and
conquest mechanic are untouched. Nothing committed.

## 1. Live-game measurements

Method: the real game window driven by `tools/diag_2d_fps_live.gd` (temporary autoload, removed
from `project.godot` after use). The probe boots the real game flow, enters 2D Plan, waits for the
streamed region build, then freezes the game-logic/AI tick (same isolation as
`tools/render_profile.gd`) so conquest rebuilds do not pollute steady state. It records wall-clock
frame time with `Engine.max_fps=0` and VSync disabled **at runtime only**, and quits after six
stages. Per-frame raw data: `2d_fps_live_<tag>.csv`.
Environment: Godot 4.7.2-stable (Steam), D3D12 Forward+, NVIDIA RTX 4080 SUPER, window 1600×900
(1152×648 logical viewport, `window/stretch/mode=canvas_items`), display reported 60 Hz. The engine
reports a **144 fps present cap** for this window when uncapped (an empty Godot window also measures
144 fps), so 144 is the ceiling of this harness.

| Stage | Before (p50 / avg / p95 ms) | Before fps | After (p50 / avg / p95 ms) | After fps |
|---|---|---|---|---|
| country zoom, idle (1.3×) | 13.46 / 14.58* / 13.73 | 68.6* (p50 74.3) | **6.95 / 6.94 / 7.01** | **144.0** |
| country zoom, pan (1.3×) | 13.46 / 13.46 / 13.73 | 74.3 | **6.94 / 7.00 / 7.11** | **142.9** |
| world zoom, idle (0.06×) | 13.46 / 13.47 / 13.72 | 74.2 | **6.95 / 6.94 / 7.00** | **144.0** |
| world zoom, pan (0.06×) | 13.47 / 13.45 / 13.72 | 74.4 | **6.95 / 6.94 / 7.02** | **144.0** |
| dateline (179°E, 1.3×), idle | — | — | **6.94 / 6.94 / 7.01** | **144.0** |
| owned-region overlay, 0.12×, idle | — | — | **6.94 / 6.94 / 7.00** | **144.0** |

\* The before `country_idle` average includes a one-off probe warm-up stall (the probe's first
`surface_get_arrays()` over the 5.1M-vert mesh); p50/p95 are the steady-state figures. After the
probe warms its per-chunk vertex cache during boot, the same stage measures cleanly
(`2d_fps_live_after.txt`).

CPU vs GPU split (steady state, from the probe): `Performance.TIME_PROCESS` is
**0.007–0.028 ms** after the fix (0.007–0.024 ms before) while the frame is 6.94 ms, i.e. the frame
is GPU/present-bound, not CPU-bound. Draw calls are 115–136 (before: 113–119); primitives fall from
~3.09M to **0.21–0.32M**. The absolute draw-call count is dominated by per-string HUD/overlay
commands (`draw_string`), not by the border meshes; the profiler's “6–10” figure counted batched
meshes only.

## 2. Measured culling (headless census, `tools/diag_2d_census_probe.gd`)

The camera at country zoom enters over Afghanistan (1.2–1.3×), so only 2–4 chunks intersect the
view.

| Layer | Chunks (nodes) | Total verts | Visible verts at country zoom | Visible share |
|---|---|---|---|---|
| Subnational borders | 513 | 5,144,404 | 121,656 (idle) / 171,028 (census) | **2.4–3.3%** |
| Country borders | 205 | 691,964 | 33,760 (idle) / 53,348 (census) | **4.9–7.7%** |

At world zoom (0.06×) the subnational LOD gate hides the layer entirely (0 visible verts); the
country layer shows 19–22 chunks / 228–243k verts, which remains cheap.

The full-scene primitive count per frame is now **~0.21–0.33M** (vs ~3.09M before), matching the
profiling diagnosis that 86% of the vertex volume was the un-culled subnational mesh.

## 3. What was implemented

All in `scenes/vector_map_2d.gd` unless noted:

1. **Viewport chunk-culling of both border layers.**
   - Subnational: 2,000 × 2,000-world-unit Mercator cells; country: 4,000 × 4,000.
   - Ribbon segments are self-contained 4-vert quads. Each segment is assigned to exactly one
     cell; segments crossing a cell boundary are **clipped at the grid line**, and the interior
     shader cap is zeroed (`COLOR.r=0.5` ⇒ `s_end=0`) so visible neighbours abut exactly — no gaps,
     no double-alpha overlap, no duplicated vertices beyond the split itself.
   - The streamed region build accumulates into per-chunk arrays (run-flushed locals) and finalizes
     one `ArrayMesh`/`MeshInstance2D` per non-empty chunk; country borders are partitioned once per
     country and cached in `_country_geo_cache`.
   - Each frame, chunks intersecting the padded visible world rect are shown and the rest hidden.
     The pass short-circuits when neither the view rect nor the zoom changed.
   - Wrap copies at ±36000 are ordinary geometry and are chunked/culled identically; the dateline
     stage above exercises the seam and the wrap-copy path.
2. **Zoom-gated full layer + owned/pinned low-zoom overlay (LOD-lite).** Below
   `SUBNATIONAL_MIN_VISIBLE_ZOOM = 0.5` the full 5.14M-vert chunk layer is hidden (screen-constant
   ~1.5 px lines become noise at world view). To keep buildable regions visible, a separate
   per-country region-border overlay shows only countries owned by the local faction at any zoom.
   A **Regions** HUD button (2D Plan only, default ON) controls the owned overlay; opening the
   Regional Construction Hub force-enables it (build mode); **Shift+left-click** pins/unpins a
   foreign country's regions in the zoomed-out view (session-only). The overlay is one cached
   `MeshInstance2D` per country (one draw), built lazily from the existing region caches; at
   0.12× it adds ~15k verts and remains at the 144 fps present cap. The 0.5 threshold itself is
   still the full-layer visual decision and can be retuned with one constant.
3. **Overlay `_draw()` reduction.**
   - Sub-region names are bucketed by label-centre chunk; the overlay walks only chunks intersecting
     the view (+ the two wrap copies) instead of all 1,086 regions.
   - A dense list of regions with facilities is rebuilt only when `GameState.buildings_revision`
     changes (new counter, bumped by `mark_buildings_dirty()`), instead of scanning all 1,086 regions
     and calling `get_region_buildings()` every redraw.
   - Redraw thresholds raised from 1 px / 0.001 zoom to 3 px / 0.2% relative zoom.
   - Measured headless overlay `_draw()`: **1.83–2.10 ms → 0.52–0.59 ms** (`render_profile` U25).
4. **FPS cap / VSync default: deliberately unchanged.** See §6.

## 4. Driver experiment (optional #4) — decisive

Same scene, same probe, D3D12 vs OpenGL3 (`--rendering-method gl_compatibility
--rendering-driver opengl3`):

| Renderer | Before chunk culling | After chunk culling |
|---|---|---|
| D3D12 Forward+ | 13.46 ms / 74 fps | **6.94 ms / 144 fps (cap)** |
| OpenGL3 Compatibility | 6.94 ms / 144 fps (cap) | not needed |

Isolating meshes on D3D12 before the fix: hiding the subnational mesh dropped 13.46 → **6.94 ms**
(144 fps) while country borders + fills alone stayed at 6.94 ms. So the D3D12 gap was the 5.1M-vert
subnational mesh, not a fixed D3D12 2D-path overhead; chunk culling closes it. **No renderer change
is recommended or included** — switching the project to gl_compatibility is a global 3D-visual
decision outside this workstream.

## 5. Verification (all green)

| Gate | Result |
|---|---|
| Smoke `--quit-after 20` | exit 0, data loads (`201 countries`, `1086 subnational regions`, `174 capitals`) |
| `diag_d16_chunk_budget.gd` | **CHUNKBUDGET_PASS** — vector 105 chunks, total 1.67 s, **max 81.2 ms** (gate 120); pixel max 100.1 ms |
| `diag_vector2d_cache_verify.gd` | **V2DCACHE_PASS** — cold 533 ms, warm 48 ms, conquest 44 ms; byte-identical warm/cold |
| `diag_2d_sub_conquest_visible.gd` | **SUBCONQ_PASS** — 32/32 checks (built+visible, conquest/merge preservation, mid-stream conquest, dataset-reload restream) |
| `diag_split_seam.gd` | **SEAM_DONE** |
| `diag_low_zoom_regions.gd` | **LOWZOOM_PASS** — 19/19: owned overlay at low zoom, foreign hidden, Regions toggle, Shift+click input pins, build-mode reveal, zoom-in restores full layer |
| `render_profile.gd` | PROFILE_DONE; U19 warm 49 ms; U25 overlay 0.52–0.59 ms |
| Live probe | 6/6 stages at 6.94 ms / 144 fps; no SCRIPT ERROR |

## 6. Open decisions / deviations

1. **FPS cap default remains an open decision and was not changed** (per the task instruction). In
   this environment `Engine.max_fps` was already 0, but **VSync was on**, so the game still displayed
   60 fps before the probe lifted VSync at runtime. The Settings first-launch behavior
   (`ui/settings_panel.gd`: 60 fps + VSync) and `FPS_OPTIONS` default are untouched.
2. **Full-layer LOD threshold 0.5** still decides when *all* countries' regions appear vs only the
   owned/pinned overlay. The overlay makes the world view useful either way; the threshold remains
   tunable (`SUBNATIONAL_MIN_VISIBLE_ZOOM`).
3. **Build-time cost moved slightly**: cold country build 533 ms (was 461 ms) and 2D entry
   ~570 ms (was ~480 ms) because country borders are partitioned during the build; warm conquest
   rebuild is 44 ms (was 55 ms). The 120 ms per-frame gate is unaffected (max 81.2 ms).
4. **Draw calls rose** 113–119 → 115–136 (visible chunks; the owned overlay adds one per shown
   country). This is the intended trade for culling 96%+ of vertices; the frame is present-capped,
   so it costs nothing measurable here.
5. **Country-border chunking** measured as free before the fix (688k verts fit in the present cap
   once the sub mesh was hidden), but it is included per the handoff; its cost is small and it
   helps weaker GPUs / high zoom.
6. **Low-zoom overlay memory** is one cached mesh per shown country. Early/mid-game this is small;
   a very late-game empire that owns most of the map duplicates a growing share of the 5.14M-vert
   layer. A full-layer fallback could replace the overlay once the owned set dominates; not needed
   at current scale.
7. **Probe instrumentation**: the live probe (`tools/diag_2d_fps_live.gd`) is committed as a dev
   tool, with no autoload line left in `project.godot`; the throwaway micro-benchmark scripts
   created during development could not be deleted (sandbox denies file deletion) and remain
   untracked.

## 7. Files changed

- `new-game-project/scenes/vector_map_2d.gd` — chunk grid + culling, LOD gate, owned/pinned
  low-zoom region overlay, overlay grid/dense set/thresholds, hover-fill LOD consistency.
- `new-game-project/state/game_state.gd` — `buildings_revision` counter (bumped in
  `mark_buildings_dirty()`).
- `new-game-project/ui/bottom_hud.gd` — 7th **Regions** slot (2D Plan only, default ON) wired to
  the low-zoom owned overlay.
- `new-game-project/tools/diag_vector2d_cache_verify.gd` — snapshots the chunked country border
  meshes instead of the removed single mesh.
- `new-game-project/tools/diag_2d_sub_conquest_visible.gd` — chunk signature/visibility assertions
  replacing single-mesh assertions.
- `new-game-project/tools/diag_2d_census_probe.gd` — chunk census (throwaway probe, updated).
- `new-game-project/tools/diag_low_zoom_regions.gd` — owned/pinned overlay regression probe (new).
- `new-game-project/tools/diag_2d_fps_live.gd` — live FPS probe (new dev tool; autoload removed).

## 8. Reproduce the live numbers

Add `Diag2DFpsLive="*res://tools/diag_2d_fps_live.gd"` under `[autoload]` in
`new-game-project/project.godot`, then:

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
cmd /c ('"' + $g + '" --path E:\Projects\idk-demo\new-game-project --disable-vsync --resolution 1600x900')
```

The probe writes `2d_fps_live_run.txt` / `.csv` + one PNG per stage at the repo root, then quits.
Remove the autoload line afterwards. The final measured artifacts are `2d_fps_live_after.txt` and
`2d_fps_live_final.txt` (untracked).
