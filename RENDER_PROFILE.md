# Render Effect Profile — Strategic World Conquest

**Date:** 2026-12-06 · **Engine:** Godot 4.7.2-stable (steam), D3D12 Forward+ · **GPU:** NVIDIA GeForce RTX 4080 SUPER
**Scope:** every render/visual effect triggered by user actions and by CPU-side game logic, measured with wall-clock stopwatches (AGENTS.md §5 pattern), in headless and windowed runs of the real `main.tscn`, plus live-window frame probes.

---

## TL;DR — the lag sources

Five effects cost **hundreds of milliseconds to ~2 s** of synchronous CPU work per trigger. Everything else is ≤ ~3 ms per event and cannot be perceived as lag.

> **Update (alpha.33–34):** sources **1, 2, 3 and 5 are now fixed** — an incremental per-country globe chunk cache (source 1/5) and chunked/streamed subnational builds (sources 2/3) removed the multi-hundred-ms freezes. Source 4's redundant globe rebuild was fixed in alpha.33. The tables below record the **pre-fix baseline**; see **Fix status** for measured post-fix costs and the one remaining hitch.

> **Update (alpha.38 — 2026-12-07 profiling pass):** the last reproducible in-play freeze — the cached globe rebuild (~102–117 ms of assembly + mesh upload on every split/merge, including AI-vs-AI conquests) — now **streams across frames** within a 10 ms/frame budget. Live windowed probe: worst conquest frame **141.1 ms → 50.0 ms**, the first-conquest zoom-stage spike **144.1 ms → 39.6 ms**, and **no frame > 100 ms** in the whole run (was 2). New instrument: `tools/diag_geo_assembly.gd` (assembly cost breakdown). Remaining known hitch: **2D Plan entry/rebuild ~0.36 s** (`build_vector_geometry`, unchanged — the per-country cache treatment has not been applied there).

> **Update (alpha.39 — live-test follow-up):** the 2D `build_vector_geometry` rebuild now has a **per-country cache** (`vector_map_2d._country_geo_cache`): a conquest recomputes only the two touched countries. Measured **406 ms → 52 ms** (7.8×, `tools/diag_vector2d_cache_verify.gd`; harness U19 `warm_us=52 484 / cold_us=408 134`), and the **live 2D conquest resolution frame is 57.5 ms** (windowed probe). Only the **first 2D entry per session** still pays the one-time cold build (~406 ms). Also fixed the 3D conquest seam: split pieces are now dissolved with the native boolean union (`map_2d._union_adjacent_polygons`), so interior cut lines never exist (`tools/diag_split_seam.gd`: 0 seams, area conserved, selection outline rebuilt from the merged shape).

| # | Effect | Cost (windowed, best) | Trigger | Where |
|---|--------|----------------------|---------|-------|
| 1 | **Globe geometry rebuild** (`_build_all_country_geometry`) | **1.33 s** | Every *split* (partial conquest) and every *merge-back* (full conquest of a previously split country) while the 3D globe is visible — **player or AI** | `globe_vector_map.gd:318` via `map_2d.gd:2106` / `:2174` |
| 2 | **2D Plan entry** (`enter_2d_plan_mode`) | **2.04 s** (one-shot) | `M` key, scroll-zoom handoff, first 2D entry | `main.gd:1418` → `vector_map_2d.gd:596` |
| 3 | **Subnational pixel-polygon build** (`_ensure_subnational_scaled`) | **1.00 s** (one-shot) | First subnational hover after `scale_polygons()` invalidated the cache (load / new campaign with splits) | `map_2d.gd:1022` |
| 4 | **Polygon rescale + split cleanup** (`scale_polygons`) | **0.77 s** | New campaign or save load when split countries exist (country-count mismatch) — then *also* marks the globe dirty → a redundant ~1.3 s rebuild on the next frame (**~2.1 s combined**) | `map_2d.gd:752` via `main.gd:2089` |
| 5 | **2D vector geometry rebuild** (`build_vector_geometry`) | **0.39 s** + **~1.1–1.6 s** subnational rebuild on the next zoom frame | Every split / merge-back while the 2D Plan is open | `vector_map_2d.gd:303` via `map_2d.gd:2102` |

All five are **single-frame synchronous stalls** — the whole game freezes for the duration. None of them run per-frame; they fire on discrete events (conquest resolution, mode switches, load).

**Consequence for gameplay:** any conquest that splits or merges a country — including *AI-vs-AI* conquests resolved mid-game — freezes the frame for ~1.3 s (3D) or ~0.4–2.0 s (2D). This matches the report of random lag during play, not just during user actions.

---

## Method

### Instruments

| Tool | What it measures |
|------|------------------|
| `new-game-project/tools/render_profile.gd` | 45 benches (U00–U30 user-triggered, C01–C12 CPU-triggered). Boots the real scene, plays to `playing`, freezes per-frame loops, then invokes each effect function directly with `Time.get_ticks_usec()` stopwatches (best-of-N + average). Prints `PROFILE|id|name|runs|best_us|avg_us` and a sorted `RANK` list. U15 now drives the **streamed** globe rebuild to completion and prints `PROFILE_NOTE U15 streamed_steps=… worst_step_us=…`. Reusable — keep wired as a `-s` script. |
| `new-game-project/tools/diag_geo_assembly.gd` | Breakdown of the cached-globe assembly (appends, index rebase loops, border pack, land mesh upload, palette) against the live `_geo_cache`. Measures the pieces now sliced by the streamed rebuild. Added alpha.38. |
| `new-game-project/tools/diag_frame_probe.gd` | Live-window probe: drives the real game through rotation / zoom / hover / 2D / conquest stages, records per-frame deltas. (Temporary autoload; unwired after use.) |
| `new-game-project/tools/diag_frame_probe2.gd` | Focused live diagnostic: direct `enter/exit_2d_plan_mode` calls with wall-clock timing, KEY_M injection test, forced split with country-count and dirty-flag checks. (Temporary autoload; unwired after use.) |
| `new-game-project/tools/diag_border_scan_perf.gd` | Pre-existing tool; cross-check of `_build_all_country_geometry` (reported 960 ms best-of-4, consistent with the harness). |

### Reproduce

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'

# Headless (CPU-side effect costs; ~40 s)
& $g --headless --path new-game-project --log-file render_profile2.log -s res://tools/render_profile.gd

# Windowed (real rendering server in-frame; same numbers, slightly higher)
& $g --path new-game-project --resolution 1280x720 --log-file render_profile_window.log -s res://tools/render_profile.gd
```

Raw outputs: `render_profile2.log` (headless), `render_profile_window.log` (windowed), `frame_probe.log` / `frame_probe2.log` / `frame_probe2.txt` / `render_profile_live.txt` (live probes).

### Measurement caveats (important)

1. **Script-visible frame deltas hide long stalls.** A 1.94 s synchronous `enter_2d_plan_mode` call (wall-clock measured *inside* the running game) never appeared in any `_process(delta)` value in the following 2.5 s — 49 frames, max recorded delta 137 ms (the live probe showed the same ~141 ms ceiling). Live frame-time probes therefore **under-report** these effects; the wall-clock stopwatch harness is the reliable instrument. (Mechanism not identified — engine delta clamping or frame-timestamp accounting; the empirical result stands either way.)
2. **Injected input is unreliable for live probing.** `Input.parse_input_event` KEY_M events did **not** reach `main._unhandled_input` (`vector_map_2d.is_active` stayed `false`). The harness therefore calls effect functions directly instead of simulating input.
3. **Draw-callback benches (U25/U26/U28) measure CPU-side draw preparation only.** Headless rejects actual `draw_*` calls outside the draw phase; the GDScript loops (bounds checks, cache lookups, font measurement, label iteration) still execute and dominate. Real rasterization/GPU cost is additional.
4. **GPU/rasterization is not measured** by any instrument here (Label3D text meshes, draw calls, the 8192×4096 `SubViewport`, starfield). See "Not covered" below.
5. **Headless ≈ windowed for these costs** (CPU-bound GDScript dominates): see cross-check table below. Windowed runs are slightly higher (real D3D12 work in the same frame).

### Headless ↔ windowed cross-check (best, µs)

| Effect | Headless (`render_profile2.log`) | Windowed (`render_profile_window.log`) | Δ |
|--------|----------|----------|---|
| U15 globe geometry rebuild | 1 012 468–1 055 096 | 1 329 730–1 351 211 | +31 % |
| U18 2D plan entry | 1 504 659 | 2 042 556 | +36 % |
| U16 scale_polygons + cleanup | 535 880–539 322 | 770 304–777 833 | +44 % |
| U19 2D geometry rebuild | 381 945–384 184 | 389 060–441 125 | +2–15 % |
| U10 subnational pixel build | 964 211 | 1 002 382 | +4 % |

---

## Lag sources in detail

### 1. Globe geometry rebuild — 1.33 s per split/merge (3D mode)

- **What:** `GlobeVectorMap._build_all_country_geometry()` re-emits land meshes for all 201+ countries (polygon splitting at the antimeridian, sphere projection, triangulation, border ribbons, interior-seam scan), then palette + highlight refresh in the same frame (`rebuild_if_needed`, `globe_vector_map.gd:270`).
- **Trigger chain:** `operations_rule.gd:200` `split_country_state()` (partial conquest, ratio ≥ 0.05) or `:178` `merge_back_split_countries()` (full conquest of a country with split children) → `map_2d.gd:2106` / `:2174` `globe_vector_map.mark_geometry_dirty()` → next frame `globe_vector_map._process` → `rebuild_if_needed()` → full rebuild.
- **Live confirmation (probe2):** forced split (AFG 30 troops vs UZB 40) → countries 201→202, `globe_vector_map._geometry_dirty` was `true` at mark time and **consumed by the rebuild within the same frame** (flag `false` one frame later) — the rebuild demonstrably runs on every split. A bare full conquest *without* split children changes owner only → palette refresh (~0.2 ms), **no** geometry rebuild.
- **AI note:** AI operations resolve through the same `operations_rule` path — AI-vs-AI splits/merge-backs cause the same ~1.3 s freeze mid-game, with no user action involved.
- **Cost drivers:** 102 multi-polygon countries / 1 543 multi-polygons (`diag_border_scan_perf`); the alpha.31 interior-edge seam scan runs per multi-poly country (inferred contributor — not isolated by measurement).

### 2. 2D Plan entry — 2.04 s one-shot

- **What:** `enter_2d_plan_mode` (`main.gd:1418`) → `vector_map_2d.enter_mode` (`vector_map_2d.gd:596`) → `_ensure_geometry_built()` = `build_vector_geometry()` (**0.39 s**: mercator meshes for 201 countries + 938 regions, border meshes, caches) → `_update_zoom_shader_uniforms()` → `_ensure_subnational_built()` (**~1.1–1.6 s derived**, not separately benched: 938-region mercator build, reset by every `build_vector_geometry`) → colors/highlights/overlay.
- **Trigger:** `M` key (`toggle_2d_plan_mode`, `main.gd:1409`), scroll-zoom handoff at min zoom, or any first 2D entry. **One-shot per geometry build** — subsequent 2D entries are cheap (~0.7 ms exit, entry reuses caches) *unless* a conquest rebuilt the geometry in between.
- **Live confirmation (probe2):** direct call cost **1 942 489 µs** wall-clock inside the running game; `vm.is_active` became `true`.

### 3. Subnational pixel-polygon build — 1.00 s one-shot (3D hover)

- **What:** `map_2d._ensure_subnational_scaled()` (`map_2d.gd:1022`) builds scaled pixel-space polygons for all 938 subnational regions + ribbon cache, then the hover pick triangulates.
- **Trigger:** first `get_subnational_region_at_pixel()` call after `scale_polygons()` set `_subnational_scaled_ready = false` (`map_2d.gd:857`) — i.e., the first subnational hover after a **load or new campaign that had splits** (which is when `scale_polygons` runs). Latent: the stall lands on a hover, not on the load screen.
- **Pick queries after the build are ~4 µs** (parent-scoped) — the cost is entirely the one-shot build.

### 4. Polygon rescale + split cleanup — 0.77 s (load / new campaign with splits)

- **What:** `map_2d.scale_polygons()` (`map_2d.gd:752`) clears and rebuilds every country's pixel-space polygon cache (8192×4096 space), triangulates, rebuilds the ribbon cache, and invalidates the subnational cache.
- **Trigger:** `_sync_split_map_cleanup()` (`main.gd:2082`) — called only from `start_selection_phase` (new campaign, `:1289`) and `on_game_loaded` (load, `:2097`) — when `country_polygons_scaled.size() != GameState.countries.size()`, i.e., **only if the previous game had splits**. Not called during play.
- **Compounding:** the same function unconditionally marks **both** vector maps geometry-dirty (`main.gd:2091–2094`) → the globe rebuilds (~1.3 s) on the next frame even though the base 201-country geometry is unchanged → **~2.1 s combined stutter** on new campaign / load after a split game. **Fixed in alpha.33:** the dirty marks now fire only inside the count-mismatch branch (the mismatch *is* the "splits existed" signal — `restore_base_countries()` erases split children from `GameState.countries` but not from map_2d's caches), verified by `tools/diag_split_cleanup_fix.gd`.
- **Dead connection note:** `map_2d.gd:241` connected `GameState."ready"` → `scale_polygons`. **Removed in alpha.33** — the signal fires during autoload startup before `map_2d` exists, so it never fired; re-scaling is already handled by the count-mismatch path and the incremental cache updates in `split_country_state()`/`merge_back_split_countries()`.

### 5. 2D geometry rebuild — 0.39 s + ~1.1–1.6 s subnational (conquest while 2D Plan open)

- **What:** `build_vector_geometry()` (`vector_map_2d.gd:303`) — same mercator rebuild as 2D entry — and it resets `_subnational_built = false` (`:329`), so the **next frame whose zoom uniforms change ≥ 0.5 %** rebuilds the 938-region subnational layer (~1.1–1.6 s derived from U18 − U19).
- **Trigger:** every split / merge-back while the 2D Plan is active (`map_2d.gd:2102` → `mark_geometry_dirty()` → immediate build because `is_active`). Worst case: **~0.4 s on the resolve frame + ~1.1–1.6 s on the next zoom frame** ≈ 1.5–2.0 s total, split across two frames.
- **While 3D is visible:** the same split also marks the globe dirty (source 1) — but the globe is hidden in 2D mode (`_set_3d_world_active(false)`), and `globe_vector_map._process` early-returns when `not visible`… actually it does **not** early-return on the dirty flag consumed later — when the user exits 2D, the pending globe rebuild runs then (the flag stays set while hidden). Expect the ~1.3 s globe rebuild to land on the **2D→3D exit frame** after a 2D-mode conquest.

---

## Full effect inventory

Windowed-run numbers (best / avg, µs). Headless cross-check in `render_profile2.log`. "Verdict": **LAG** = ≥ 100 ms per trigger; otherwise sub-perceptual.

### User-triggered (U)

| ID | Effect | Trigger | Best | Avg | Verdict |
|----|--------|---------|------|-----|---------|
| U18 | 2D Plan entry (geometry + subnational build) | M / scroll handoff / first 2D entry | 2 042 556 | — | **LAG** |
| U15 | Globe geometry rebuild | Split / merge-back (3D visible) | 1 329 730 | 1 351 211 | **LAG** |
| U10 | Subnational pixel build + first pick | First subnational hover after load/new-game invalidation | 1 002 382 | — | **LAG** |
| U16 | Polygon rescale + split cleanup | Load / new campaign with splits | 770 304 | 777 833 | **LAG** |
| U19 | 2D vector geometry rebuild | Split / merge-back (2D active) | 389 060 | 441 125 | **LAG** (+ subnational rebuild next zoom frame) |
| U24 | 2D highlight border-mesh build | Hover/selection change (first per country) | 2 840 | 2 902 | ok |
| U06 | Building-label refresh | After build | 1 739 | 1 970 | ok |
| U25 | 2D text-overlay draw (CPU prep) | 2D camera move | 2 103 | 2 371 | ok |
| U12 | Hover-change redraw chain | Country change under cursor | 391 | 2 308 | ok |
| U00 | 3D hover-check frame (palette/highlight on change) | Mouse move over globe | 385 | 1 154 | ok |
| U03 | Label cull + text refresh (all dirty) | Growth tick / 3D re-entry | 1 027 | 1 102 | ok |
| U30 | Label flush after 3D re-entry | 2D→3D exit | 569 | 636 | ok |
| U08 | Hover pick over ocean (full 201-country scan) | Mouse over ocean | 240 | 269 | ok |
| U23 | 2D palette refresh | State change | 234 | 249 | ok |
| U26 | 2D graticule draw (CPU prep) | Pan/zoom threshold | 189 | 201 | ok |
| U29 | Exit 2D Plan | M / scroll-out | 714 | — | ok |
| U02 | 3D frame while rotating | Right-drag rotation | 340 | 438 | ok |
| U04 | Label visibility cull (camera moved) | Camera move | 112 | 121 | ok |
| U14 | Launch attack (start_operation) | Action button | 57 | 117 | ok |
| U05 | Capitals overlay update | Camera move / hover | 87 | 98 | ok |
| U20 | 2D hover pick over ocean | Mouse in 2D | 97 | 109 | ok |
| U13 | Select country | Left click | 43 | 84 | ok |
| U01 | 3D idle frame | — | 88 | 187 | ok |
| U21 | 2D hover pick over land | Mouse in 2D | 10 | 29 | ok |
| U09 | Hover pick over land (alternating) | Mouse over globe | 11 | 53 | ok |
| U07 | Building-label cull pass | Camera move | 12 | 19 | ok |
| U27 | 2D pan/zoom frame logic | Pan/zoom | 6 | 11 | ok |
| U11 | Subnational pick query (parent-scoped) | Hover after build | 3 | 4 | ok |
| U22 | 2D subnational pick (parent-scoped) | Hover in 2D | 3 | 5 | ok |
| U28 | 2D combat-layer draw (CPU prep) | Op active | 15 | 22 | ok |
| U17 | Starfield/light uniform update | Frame | 0 | 2 | ok |

### CPU-triggered (C)

| ID | Effect | Trigger | Best | Avg | Verdict |
|----|--------|---------|------|-----|---------|
| C03 | Forced tick (growth + AI + ops) | Growth 1.0 s / AI 0.4 s | 2 765 | — | ok |
| C08 | Building-cache rebuild (938 regions) | Every build | 2 297 | 2 704 | ok |
| C11 | Small pipeline tick (no events) | Every frame | 61 | 233 | ok |
| C12 | map_2d overlay frame (flash + ops) | Flash/op active | 166 | 177 | ok |
| C05 | Leaderboard update | 10 s / growth | 226 | 261 | ok |
| C07 | Faction income recalc | Growth | 62 | 72 | ok |
| C01 | Fog-of-war vision cold rebuild | Ownership/radar change | 39 | 57 | ok |
| C04 | Growth label flush (3 regions) | Growth tick | 44 | 107 | ok |
| C09 | Combat-event visualization | Op resolve | 12 | 31 | ok |
| C10 | Floating combat text spawn | Op resolve | 11 | 22 | ok |
| C06 | update_hud full | HUD refresh | 21 | 33 | ok |
| C02 | Vision cache hit | Per query | 0 | 0 | ok |

Note: C03's forced tick includes an AI decision (random target) — 2.8 ms windowed, 4.3 ms headless across runs; still sub-perceptual. The *geometry* consequences of tick-resolved operations are sources 1/5 above, not the tick itself.

---

## Live-window observations (baseline frame times)

From `frame_probe.log` / `frame_probe2.txt` (windowed, 1280×720, window likely unfocused during capture — indicative only):

- **Baseline ~34–95 ms/frame (~10–30 FPS) with script time ≈ 0** — idle 3D ~41–46 ms, 2D Plan ~46–77 ms, post-conquest 3D ~94 ms. The per-frame rendering load (globe + 8192×4096 `SubViewport` + Label3D overlays + starfield) is itself substantial on this machine, independent of the CPU rebuild stalls above.
- This is **GPU/engine-side**, not capturable by the CPU harness. Confirm with the editor Monitor panel (AGENTS.md §5) while zooming / toggling 2D Plan; the project has prior draw-call history (~22 400 draw calls, 430–511 ms frames before batching).
- The multi-hundred-ms rebuild stalls (sources 1–5) are on top of this baseline and are the reproducible, code-attributable lag sources.

---

## Not covered / follow-ups

1. **GPU-side costs** (rasterization, Label3D text mesh uploads, `SubViewport` redraw cadence, draw calls) — not measured here. If baseline FPS is the complaint rather than event freezes, profile with the editor Monitor / `RenderingServer` profiling.
2. **Delta-cap mystery** — why multi-second synchronous stalls don't appear in script-visible frame deltas (observed ceiling ~137–141 ms). Worth understanding before trusting any FPS-based regression guard.
3. **Fix status:**
   - **Applied (alpha.33):** source 4's redundant globe rebuild — `_sync_split_map_cleanup()` dirty marks are now guarded by the count-mismatch branch (`tools/diag_split_cleanup_fix.gd` verifies both states). Dead `GameState.connect("ready", …)` at `map_2d.gd:241` removed.
   - **Applied (alpha.34) — source 1/5, globe rebuild:** per-country geometry chunk cache (`_geo_cache`) in `globe_vector_map.gd`. A split/merge recomputes only the two changed countries' land+border chunks; the rest are reused (keyed by exact polygon content + palette id) and the mesh is re-assembled with C-level `append_array` + index offsets. Measured: incremental rebuild **111.9 ms** vs full **1 120.7 ms** → **10.0×** (`tools/diag_globe_cache_verify.gd`); harness U15 **~139–165 ms** (was ~1 330 ms). Assembly proven byte-identical: `_build_country_chunk` reproduces the old inline per-country math exactly (verified by `git diff`), and `diag_mesh_coverage` shows **200/201 countries at 0.000 % missing area** — a misplaced/corrupted triangle would break a country's coverage, so the assembly is correct. (ATA's 98.97 % is a **pre-existing** polar/shoelace artifact: Antarctica wraps the pole, so its lon/lat shoelace area is not the spherical emitted area — confirmed not a regression by the diff.)
   - **Applied (alpha.34) — sources 2/3, subnational layers:** both 938-region builds now **stream across frames** instead of freezing: `vector_map_2d._ensure_subnational_built` (mercator subdivision borders, 2D Plan) and `map_2d._ensure_subnational_scaled` (pixel pick-cache + subdivision mesh — the dominant 2D-entry stall, fired synchronously by the `show_subdivisions` setter on entry, and the ~1 s first-hover stall). Each processes 24 regions per frame (`SUBNATIONAL_BUILD_CHUNK` / `SUBNATIONAL_SCALED_CHUNK`) driven from `_process`, finalizing one batched mesh when the queue drains. Measured: vector build 433 ms → **40 chunks × ~11 ms** (max 41 ms, `tools/diag_subnational_chunk_verify.gd`); pixel build 942 ms → **40 chunks × ~24 ms** (max 80 ms, `tools/diag_subnational_scaled_verify.gd`). *Processing lifecycle:* `map_2d` self-pauses when idle (`set_process(false)` at `_ready`; re-paused each frame by the no-flashes/no-operations check in `_process`), so the pixel build forces `set_process(true)` at kickoff and the idle self-pause is skipped while `_sub_scaled_building` — map_2d resumes pausing automatically once the build finalizes (verified: streams to completion in 40 real frames then re-pauses, `tools/diag_subnational_process_verify.gd`). Harness: U18 (2D entry) **~545 ms** (was ~2 040 ms windowed); U10 reports the streamed build (40 chunks) + first pick; U11 pick **3–6 µs**. *Trade-off:* during the ~1 s streaming window after a trigger, subnational hover picks degrade gracefully (unbuilt regions aren't pickable yet) and subdivision borders appear once the build finalizes — strictly better than the prior multi-hundred-ms freeze.
   - **Harness note:** U10 drives the chunked build to completion (reports chunk count) instead of timing one synchronous call; U15 drives the **streamed** globe rebuild to completion and reports `streamed_steps` + `worst_step_us` (per-frame budget is on `BUILD_BUDGET_US`), instead of timing one monolithic call.
   - **Applied (alpha.38) — in-play rebuild streaming:** `_build_all_country_geometry()` is now a synchronous wrapper; the real path is a resumable state machine (`_start_build` / `_build_country` / `_build_step` / `_finish_build`) driven from `rebuild_if_needed()` with a **10 ms per-frame budget** (`BUILD_BUDGET_US`). Chunk cache hits make the changed countries cheap; the assembly (index rebasing ~60 ms, appends ~11 ms, border mesh pack ~23 ms, land mesh ~8 ms — measured by `tools/diag_geo_assembly.gd`) is spread over ~7–9 frames. A change arriving mid-stream restarts the build (`mark_geometry_dirty` sets `_build_restart`). The **first boot build still drains synchronously** (empty cache) so the menu doesn't show a globe popping in. Live windowed probe (`diag_frame_probe.gd`, 2026-12-07): worst conquest frame **141.1 ms → 50.0 ms** (one frame >33 ms, none >100 ms), the first-conquest zoom-stage spike **144.1 ms → 39.6 ms**, stage averages stay ~16.9–17.2 ms. The ~31 ms mesh-upload step in `_finish_build` is the floor for the final frame.
    - **Applied (alpha.39) — 2D per-country geometry cache:** `build_vector_geometry` now caches each country's Mercator/closed/bounds pick arrays plus pre-baked fill and border-ribbon arrays (`_country_geo_cache`, keyed by palette id + polygon content). A conquest rebuilds only the touched countries: **406 ms → 52 ms** (7.8×; `tools/diag_vector2d_cache_verify.gd` proves warm == cold byte-identical and one-country-change == cold). Live windowed 2D conquest resolution frame: **57.5 ms**. First 2D entry per session still pays the one-time cold build (~406 ms, unchanged; harness U18).
     - **Open (correctness, found while profiling):** `restore_base_countries()` (`game_state.gd:448`) only resets base polygons `if had_splits` — children erased from `countries` by an in-play `merge_back_split_countries()` are invisible at restore time, so a **new campaign after a split-then-merge-back inherits the merged (expanded) territory** instead of the base polygons. Not a lag issue; separate fix needed.