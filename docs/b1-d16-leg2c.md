# D16 Leg 2c — geometry-budget streaming and the 120 ms per-frame gate

**Date:** 2026-12-08 · **Status:** COMPLETE — both chunked subnational builders pass the 120 ms
per-frame gate with headroom; the Natural Earth dataset is unchanged and every functional probe is
green. The B1 amendment is complete; B2 (units) can begin.

**Inputs:** ROADMAP §0 "D16 leg 2b outcome + leg 2c decision", [leg 2b report](b1-d16-leg2b.md) §6,
AGENTS.md §5–§6. **Decision (human):** budget-cap only — no view-priority/frustum culling, no
dataset regeneration.

---

## 0. Bottom line

1. **Both builders now stream by a per-frame geometry budget, not a fixed region count.**
   `map_2d.gd` (`_sub_scaled_process_chunk`) and `vector_map_2d.gd` (`_sub_process_chunk`) consume
   whole source rings until `SUBNATIONAL_FRAME_POINT_BUDGET` (22,000 points), then yield; a heavy
   region resumes its remaining rings on the next frame. Whole-ring fitting keeps every frame at or
   under the budget (a lone ring heavier than the budget still runs alone so progress is
   guaranteed; the dataset's largest ring is 15,952 points).
2. **Gate PASSES on both paths, six consecutive runs:**
   - pixel (3D globe): **max 90.0–97.0 ms** per streamed frame (120 ms gate, **23–30 ms headroom**),
     43 frames, 2.90–3.02 s one-time;
   - vector (2D Plan): **max 45.4–60.0 ms** (60–75 ms headroom), 105 frames, 1.00–1.11 s.
3. **Tuning:** the suggested 25k budget produced a pixel max of 104.3 ms (under the gate but above
   the 80–97 ms target). 22k is the sweet spot: the heavy ATA-1 rings are fitted into ~22k-point
   frames (max frame 21,997 points) instead of stacking a second ring; total streaming wall time is
   essentially unchanged (2.9–3.0 s vs 2.87 s before), only redistributed across more frames.
4. **Cancellation and order are safe.** The real reset paths (`scale_polygons()`,
   `build_vector_geometry()`) clear the region/ring cursor and pending geometry; a rebuilt cache and
   border mesh are **byte-identical** (SHA-256 signature) to the first build on both paths.
5. **No scope drift:** no view-priority, no renderer rewrite, no dataset/criteria/region-count change,
   no `new-game-project-v1.0-backup/` change. The old chunk constants remain only as reported
   legacy values; the point budget is the limiter.

## 1. What changed

| File | Change |
|---|---|
| [scenes/map_2d.gd](../new-game-project/scenes/map_2d.gd) | Pixel streamer: point-budget loop, per-region ring cursor, ring-granular conversion helper, atomic region commit, cursor reset on start/cancel. `_build_subnational_scaled_region()` kept as a whole-region wrapper for the gate's heavy-region timing. |
| [scenes/vector_map_2d.gd](../new-game-project/scenes/vector_map_2d.gd) | Vector streamer: point-budget loop with two budgeted phases — ring Mercator conversion, then ring × wrap-offset ribbon emission — ring/ribbon cursors, atomic region commit, cursor reset on start/cancel. `_build_subnational_region()` kept as a whole-region wrapper. |
| [tools/diag_d16_chunk_budget.gd](../new-game-project/tools/diag_d16_chunk_budget.gd) | Reporting updated to the streamed model (budget, dataset points, actual per-frame rings/points); the 120 ms gate logic is unchanged. |
| [tools/diag_d16_stream_interrupt.gd](../new-game-project/tools/diag_d16_stream_interrupt.gd) | New read-only probe: cancel mid-stream through the real reset path, assert clean cursor/pending state, rebuild and compare SHA-256 signatures. |

Named constants: `SUBNATIONAL_FRAME_POINT_BUDGET = 22000` in both builders.
`SUBNATIONAL_SCALED_CHUNK` / `SUBNATIONAL_BUILD_CHUNK = 24` are retained and documented as legacy
values (tools still read them); they no longer bound a frame.

## 2. Streaming model

- **Pixel unit:** one source ring → meridian split → clean → pixel scale → simplify → bounds →
  pick arrays → border ribbon append. The ring is the atomic unit because cleanup/simplification is
  ring-scoped; a region's scaled arrays are accumulated in `_sub_scaled_pending_*` and committed to
  the pick dictionaries only when its last ring is done.
- **Vector units:** phase 1 = one source ring converted to Mercator (accumulating bounds, lon extent
  and ring list); phase 2 = one cached ring × one wrap offset appended as border ribbon triangles.
  Both phases share the same `frame_points` counter, so a frame can mix them but never exceeds the
  budget. Wrap offsets are computed once from the finished region, preserving the previous
  region-wide wrap semantics; ribbon emission order (`offset` major, ring minor) is unchanged.
- **Whole-ring fit:** before a ring, stop if `frame_points > 0 and frame_points + ring_points >
  budget`. This never overshoots except for a single ring larger than the budget (impossible in the
  current dataset; handled so a future dataset cannot deadlock). Frames average ~20.9k points,
  max 21,997; theoretical minimum frames = 41, actual 43 (ring granularity).
- **Atomic commit:** dictionaries are only written when a region finishes, so a cancelled build is
  indistinguishable from one that never started that region; region/ring order is unchanged, so a
  rebuild is byte-identical.
- **Diagnostic counters:** `_sub_scaled_last_frame_points/_rings` and
  `_sub_last_frame_points/_rings` are read by the gate probe for truthful per-frame reporting.

## 3. Gate and profile

`tools/diag_d16_chunk_budget.gd` (each call = one streamed frame, CPU wall time headless):

| CPU | Path | Frames | Total | Avg | **Max** | Gate | Headroom |
|---|---|---:|---:|---:|---:|---:|---:|
| run 1 | pixel | 43 | 2,922 ms | 68.0 ms | **95.9 ms** | 120 | 24.1 |
| run 2 | pixel | 43 | 2,904 ms | 67.5 ms | **90.0 ms** | 120 | 30.0 |
| run 3 | pixel | 43 | 2,946 ms | 68.5 ms | **95.6 ms** | 120 | 24.4 |
| run 4 | pixel | 43 | 2,989 ms | 69.5 ms | **97.0 ms** | 120 | 23.0 |
| **final** | **pixel** | **43** | **3,005 ms** | **69.9 ms** | **94.4 ms** | **120** | **25.6** |
| run 1 | vector | 105 | 1,033 ms | 9.9 ms | **54.4 ms** | 120 | 65.6 |
| run 2 | vector | 105 | 1,000 ms | 9.5 ms | **46.6 ms** | 120 | 73.4 |
| run 3 | vector | 105 | 1,023 ms | 9.7 ms | **51.8 ms** | 120 | 68.2 |
| **final** | **vector** | **105** | **1,107 ms** | **10.5 ms** | **60.0 ms** | **120** | **60.0** |

`tools/render_profile.gd` (final run):

- `U10` subnational streamed build + first pick: **43 frames / 3,060,553 µs**.
- `U15` streamed globe rebuild: 8 steps, worst step 41.5 ms.
- `U18` enter 2D plan: 453,724 µs (cold 2D geometry; the existing A3 cold-build exception path,
  unchanged). `U19` warm 55,526 µs / cold 439,337 µs (7.9×). `C08` building cache 2.5 ms avg.
- No `SCRIPT ERROR`.

Before/after note: the previous 46 fixed-region chunks totalled 2.87 s with a 305.8–317.8 ms pixel
spike. The streamed build totals 2.90–3.06 s (same CPU work) with no frame near the gate.

## 4. Regression suite

| Probe | Result |
|---|---|
| Smoke (`--quit-after 3`) | exit 0 · 201 countries · **1,086 subnational regions** · 174 capitals · no `SCRIPT ERROR` |
| `diag_split_seam.gd` | `SEAM_DONE` · area ratio **1.0** (28.127 → 28.127), 0 interior edges |
| `diag_vector2d_cache_verify.gd` | `V2DCACHE_PASS` · warm == cold byte-identical, one-country change == cold, prune ok |
| `diag_ne_admin1_keyhole.gd` (authoritative) | exit 0 · 0 keyhole-ring triangulation failures · **13/13** surviving keyholed enclaves excluded in lon/lat **and** pixel |
| `diag_b1_economy.gd` | `B1ECON_PASS failures=0` |
| `test_game_core.gd` | `TESTCORE_PASS failures=0` |
| `diag_b1_save_migration.gd` | `SAVEMIG_PASS failures=0` |
| `diag_subnational_scaled_verify.gd` | `SUBSCL_VERIFY_PASS` · 43 frames, all 1,086 caches + mesh |
| `diag_subnational_chunk_verify.gd` | `SUBVERIFY_PASS` · 105 frames, all 1,086 caches + mesh |
| `diag_subnational_process_verify.gd` | `SUBPROC_VERIFY_PASS` · completes in 43 real `_process` frames and re-pauses |
| `diag_d16_stream_interrupt.gd` (new) | `STREAMINT_PASS` · clean cancel, byte-identical pixel (43/43) and vector (105/105) rebuilds |

## 5. Reproduce

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'

& $g --headless --path new-game-project --quit-after 3
& $g --headless --path new-game-project -s res://tools/diag_d16_chunk_budget.gd
& $g --headless --path new-game-project -s res://tools/render_profile.gd
& $g --headless --path new-game-project -s res://tools/diag_d16_stream_interrupt.gd
```

## 6. Files changed / not changed

**Changed:** `scenes/map_2d.gd`, `scenes/vector_map_2d.gd`,
`tools/diag_d16_chunk_budget.gd`, new `tools/diag_d16_stream_interrupt.gd`, this report,
`CHANGELOG.md` (alpha.47), `ROADMAP.md` (leg 2c outcome), kanban card.

**Not changed:** `assets/world_regions_subnational.json` or any authoritative asset / criteria /
region count; no view-priority; no `new-game-project-v1.0-backup/` change.
