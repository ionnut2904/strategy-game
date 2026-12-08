# D16 Leg 2b — gated regeneration, save migration and the 120 ms gate

**Date:** 2026-12-08 · **Status:** authoritative assets **regenerated to the locked reality-first
variant (1,086 regions)**; save migration + all functional probes **green**; the **120 ms
per-chunk gate FAILS on the pixel path** (max 305.8–317.8 ms, five chunks over budget) — the
human must decide **compress now vs accept** before B2. No game code was changed.

**Inputs:** [leg 2a analysis](b1-d16-leg2a-analysis.md), [leg 2a-bis quota](b1-d16-leg2a-quota.md)
(the implementation contract, §5), [leg 1 survey](b1-d16-leg1-survey.md), ROADMAP D16
"Checkpoint 2 — FINAL".
**Artifacts (repo root, untracked):** `d16_leg2b_regen_dryrun.txt`, `d16_leg2b_regen_write.txt`,
`d16_leg2b_smoke.log`, `d16_leg2b_econ.log`, `d16_leg2b_savemig.log`, `d16_leg2b_seam.log`,
`d16_leg2b_v2dcache.log`, `d16_leg2b_testcore.log`, `d16_leg2b_keyhole_auth.log` /
`d16_leg2b_keyhole_authoritative.txt`, `d16_leg2b_keyhole_cand.log` /
`d16_leg2b_keyhole_candidate.txt`, `d16_leg2b_chunk_budget{,2,3}.log`,
`d16_leg2b_diag_subnational_{chunk,scaled}_verify.log`, `d16_leg2b_render_profile.log`.

---

## 0. Bottom line

1. **Authoritative dataset is now 1,086 regions** — the locked
   `K1 largest + K2 capital + K3 area >= 8 deg^2 + K6 sole land border + per-country top-3
   urban_center_pop quota`, K5 off, isolated-speck absorb < 0.01 deg^2 as a **real** merge.
   Dry-run and the gated `WRITE=1 EXPECTED=1086` run produced the same count (`match=true`).
2. **The shape matches the Checkpoint 2 prediction exactly.** `kept=950` (largest 201, capital 160,
   area 243, sole border 51, quota 295), `auto_components=136`, `speck_absorbed=114`;
   distribution 14 / 15 / 89 / 54 / 18 / 11 (max 46 USA); decision set **ROU 4, THA 3, NOR 5,
   USA 46** (identical to `docs/b1-d16-leg2a-quota.md` §2.2–2.3).
3. **Regenerated files:** `world_regions_subnational.json` (1,086 regions, 5,476 rings, 898,987
   points, 38.4 MB), `region_id_map.json` (4,752 entries), and the four region-keyed hooks
   (`world_stats.json`, `coverage_report.json`, `region_populations.json`, `region_features.json`,
   all 1,086 regions, `COVERAGE|PASS`).
4. **Save migration green:** a pre-migration save whose building data uses a removed region id is
   remapped through `region_id_map.json` onto a live region (`AFG-2` in the probe); legacy
   `manpower`/`home_faction` defaults still apply. The map also crosswalks the 162 ids that only
   the previous 893 dataset had (`AUS-NSW`, `CAN-AB`, `ATA-*`, …).
5. **Functional probes green:** smoke test loads **1,086** subnational regions (201 countries,
   174 capitals, neighbour cache 201, no `SCRIPT ERROR`); B1 economy 0 failures; split/seam area
   ratio 1.0 with zero interior edges; 2D per-country cache warm == cold (cold 437 ms / warm 52 ms /
   conquest 55 ms); keyhole probe on the authoritative dataset has 0 keyhole-ring failures and all
   13 surviving keyholed enclaves excluded in both lon/lat and pixel paths.
6. **Performance gate FAILS on the pixel path.** Vector (2D-plan ribbon build) passes at **max
   93.6–105.2 ms per 24-region chunk** (15–26 ms headroom). Pixel (globe subnational build) has
   **five chunks above 120 ms, max 305.8–317.8 ms** (chunk 6, starting `BWA-1`). A single source
   region, **CAN-5 (38,303 points, 223 rings), costs 143.6 ms alone**, so this is not fixable by
   re-bucketing alone.
7. **Root cause is geometry, not count.** Natural Earth carries **3.21× the points** of the old
   dataset (898,987 vs 280,118; rings 5,476 vs 2,464) in 1.09× as many regions, so a fixed
   24-region chunk now averages 19.9k points (~63 ms pixel) instead of ~7.5k (~24 ms). The
   "per-chunk stays flat" arithmetic in leg 2a (§4) assumed the old per-region weight.
8. **The N / area-floor knobs cannot fix this failure.** Lowering N or raising the area floor
   *reduces* the region count, so it *raises* points per 24-region chunk (e.g. A8/N=2 = 960 →
   ~22.3k/chunk) and leaves CAN-5 untouched (it is a source ring, identical in the candidate set:
   38,303 points). The gate needs a render-side per-frame geometry budget (and/or source
   decimation); see §6.5 for the measured options.

---

## 1. What was written

| File | New content | Previous |
|---|---|---|
| `assets/world_regions_subnational.json` | **1,086** regions, 5,476 rings, 898,987 points (38,357,094 B) | 893 regions, 2,464 rings, 280,118 points (11,757,008 B) |
| `assets/region_id_map.json` | **4,752** entries: 1,086 identity + 3,504 merged-away candidate ids + 162 previous-dataset-only ids | 938 entries |
| `assets/world_stats.json` | 201 countries / **1,086** regions (`COVERAGE|PASS`) | 893 regions |
| `assets/coverage_report.json` | 201 / 1,086, 1,082 with population, 546 H1c @250k | 893 |
| `assets/region_populations.json` | 1,086 keys | 893 |
| `assets/region_features.json` | 1,086 keys, `urban_center_pop` from the new set | 893 |

`region_id_map.json` semantics: every candidate (input) id maps to its output id (itself for a kept
region, the absorber otherwise); ids that only the **pre-swap 893 dataset** had are crosswalked by
old centre containment into the same country's output region, so an old save's building levels are
not silently dropped. (Old ids that also exist in the candidate set are already live ids and are
therefore not remapped by the game — the inherent limit of the flat-id save format; documented, not
a crash.)

## 2. Implementation contract → tool

[tools/regenerate_regions_v11.gd](../new-game-project/tools/regenerate_regions_v11.gd) was extended
(gated tool: dry-run by default, `WRITE=1` + `EXPECTED` gate; it refuses to write if the produced
count differs from `EXPECTED`):

- **Criteria:** K1 largest (raw shoelace area), K2 capital (nearest-region fallback), K3 corrected
  area ≥ `AREA_FLOOR_DEG2 = 8.0`, K6 sole land border, QUOTA `QUOTA_TOP_N = 3`, H2 sites (inert);
  **K5 removed**. No global population threshold (quota replaces H1c).
- **Quota semantics exactly as the contract:** rank each parent's regions with
  `urban_center_pop >= QUOTA_CENTER_MIN_POP` (zero-centre never eligible); ties break by
  `(center desc, corrected area desc, code asc)`; the capital is ranked like any other and kept
  independently by K2 (the N+1 case).
- **Real speck absorb:** isolated features below `SPECK_ABSORB_AREA_DEG2 = 0.01` with no supplied
  centre ≥ `SPECK_KEEP_CENTER_MIN = 250000`, not a capital, not a sole border and not otherwise
  kept have their **rings appended to the country's largest region** in the output geometry — not a
  simulated edge.
- **Candidate hooks are mandatory:** the tool reads
  `assets/data_sources/provisional/ne_admin1_regions.json` +
  `hooks_candidate/region_features.json` (+ populations) and fails loudly if the hook does not
  cover the candidate set ("must be the candidate hooks, not the 893-key authoritative file").
- **Output gate:** `DEFAULT_EXPECTED = 1086`; `WRITE=1 EXPECTED=1086` wrote only after
  `_validate_result` (parents, polygons, id-map completeness, count) passed.

## 3. Gated run (results)

```text
REGEN|LOAD|countries=201 regions=4590 previous_regions=893 area_floor=8.0 quota_top_n=3 speck_floor=0.01
REGEN|HOOK|features=4590|population=4590|positive_center_regions=2779|regions_with_sites=0
REGEN|CONTACT|sole_border_regions=107
REGEN|CAPITAL|contained=167 nearest_fallback=5
REGEN|QUOTA_RANK|positive_center_regions=2779|zero_center_regions=1811|countries_with_positive_center=197|countries=201
REGEN|SPECK|candidates=114
REGEN|RESULT|kept=950|auto_components=136|speck_absorbed=114|regions=1086
REGEN|REASONS|largest=201|capital=160|area=243|sole_border=51|quota=295|site=0
REGEN|DISTRIBUTION|le1=14|le2=15|le4=89|le7=54|le12=18|13plus=11|min=1|median=4|max=46|countries=201
REGEN|DECISION_SET|ROU=4|THA=3|NOR=5|USA=46
REGEN|CROSSWALK|previous_regions=893|previous_only=162|mapped=162|unmapped=0
REGEN|WRITE|regions=1086|...|expected=1086|match=true
REGEN|WROTE|res://assets/world_regions_subnational.json,res://assets/region_id_map.json
```

Dry-run `ELAPSED=255,035 ms`; gated write `ELAPSED=306,118 ms` (geometry dissolve dominates).
The write run then loads the new game state: `Loaded region id map with 4752 entries`,
`Loaded 1086 subnational regions`.

Post-write checks: all five asset files share the same 1,086 region keys; 201 countries sum to
1,086; id map targets are all live; no output region is empty or parentless. Four regions have zero
population (`ATA-1`, `KAS-1`, `PLW-13`, `TWN-21`) — the documented city-seed artefacts, unchanged in
kind from leg 2a.

## 4. Save migration

`tools/diag_b1_save_migration.gd` with `APPDATA=E:\Projects\idk-demo\.appdata` (headless):

```text
PASS  found a removed region that maps to a live region
PASS  save_game_to_slot(7)
PASS  save json parses
PASS  load_game_from_slot(7)
PASS  removed region building remapped to AFG-2
PASS  legacy manpower defaults to full pool
PASS  legacy home_faction defaults to current owner
SAVEMIG_PASS failures=0
```

The probe writes a pre-migration-style save (buildings on a removed id, no `manpower`/
`home_faction`), reloads it, and confirms both the id remap and the legacy defaults.

## 5. Probe suite (all functional probes green)

| Probe | Result |
|---|---|
| Smoke test (`--quit-after 3`) | exit 0 · `Loaded 201 countries` · **`Loaded 1086 subnational regions`** · `Loaded 174 capital cities` · `Neighbor cache loaded ... 201 entries` · no `SCRIPT ERROR` |
| `diag_b1_economy.gd` | `B1ECON_PASS failures=0` · 1,086 dataset + world_stats regions; region sums == country population; income/manpower/occupation/casualties/tick pass; `update_faction_incomes` 0.082 ms |
| `diag_b1_save_migration.gd` | `SAVEMIG_PASS failures=0` (above) |
| `diag_split_seam.gd` | `SEAM_DONE` · split→merge area ratio **1.0** (28.127 → 28.127), 0 exact/0 tolerant interior edges, selection outline equals fresh outline (956 verts) |
| `diag_vector2d_cache_verify.gd` | `V2DCACHE_PASS` · warm == cold byte-identical, one-country change == cold, prune ok; cold 437,377 µs / warm 52,388 µs / conquest 55,054 µs (7.9×) |
| `diag_ne_admin1_keyhole.gd` (authoritative) | 5,476 rings · 5,456 triangulate directly · **20 direct failures (0.37%)** = the known class (tiny islands + DNK-8) · 0 low coverage · pixel 4,939 probed / 109 empty (2.2%) · **0 keyhole-ring failures**, 13/13 surviving keyholed enclave points excluded in lon/lat **and** pixel, 21/23 sub-pixel holes filled by policy |
| `diag_ne_admin1_keyhole.gd` (candidate baseline) | 8,510 rings · 21 direct failures (0.25%) · 44/44 keyholed excluded, 44/44 slits exact — unchanged from leg 2a |
| `test_game_core.gd` | `TESTCORE_PASS failures=0` (1,086 regions, adjacency, lookup, combat gating, cooldowns, economy) |
| `diag_subnational_chunk_verify.gd` | `SUBVERIFY_PASS` · 46 chunks, max 101.6 ms, avg 23.4 ms |
| `diag_subnational_scaled_verify.gd` | `SUBSCL_VERIFY_FAIL` · 46 chunks, **max 322.5 ms**, avg 63.1 ms (the probe's 200 ms streaming cap) — corroborates the gate failure below |

Keyhole note: four `SLIT_VERTEX_MISSING` rows (`AUS-7`, `KAZ-6`, `MYS-10`, `TWN-10`) are not
geometry loss — the output JSON rounds coordinates to 1e-5 and the merged rings moved by ≤2e-5,
just past the probe's 1e-6 exact-vertex test. The enclave test points remain outside the ring in
all four cases (verified), so the enclaves are not filled.

## 6. Performance gate — **FAIL (pixel path)**

### 6.1 Method

`tools/diag_d16_chunk_budget.gd` (new, read-only) boots the real scene, drives both chunked
builders one chunk per call exactly as `_process` does (chunk size read from the game scripts,
`SUBNATIONAL_BUILD_CHUNK = SUBNATIONAL_SCALED_CHUNK = 24`), and records per-chunk CPU wall time.
Headless is CPU-side only (no GPU rasterization), the same measurement class as `render_profile`
and the alpha.34 baseline. 1,086 regions → 46 chunks.

### 6.2 Results (three runs; the last includes geometry weights)

| Path | Chunks | Total | Avg/chunk | **Max/chunk** | Gate | Verdict |
|---|---:|---:|---:|---:|---:|---|
| 3D globe pixel (`map_2d`) | 46 | 2,872.7 ms | 62.5 ms | **305.8 ms** | 120 ms | **FAIL** |
| 2D-plan vector (`vector_map_2d`) | 46 | 994.0 ms | 21.6 ms | **95.2 ms** | 120 ms | PASS (24.8 ms headroom) |

Run-to-run maxima: pixel 308.1 / 317.8 / 305.8 ms; vector 105.2 / 93.6 / 95.2 ms (the vector path
is close to the gate and should be watched in any follow-up).

Failing pixel chunks (latest run):

| Chunk | Starts at | ms | Rings | Points | Heaviest region |
|---:|---|---:|---:|---:|---|
| 6 | `BWA-1` | **305.8** | 445 | 80,935 | CAN-5 (38,303 pts) |
| 34 | `RUS-58` | **229.1** | 152 | 67,226 | RUS-78 (10,179 pts) |
| 1 | `ARG-15` | **158.1** | 320 | 42,300 | ATA-1 (23,634 pts) |
| 7 | `CHE-17` | **145.6** | 201 | 43,905 | CHL-3 (9,515 pts) |
| 33 | `QAT-1` | **132.5** | 122 | 39,030 | RUS-24 (7,832 pts) |
| 11 | `DEU-12` | 108.9 (114.4–122.8 in earlier runs) | 201 | 34,553 | DNK-8 (10,225 pts) |

Average chunk = 19,867 points. Measured pixel cost is ≈3.2–3.9 µs/point; 120 ms ≈ 31–37k points,
so a chunk is over budget when it carries two or more large countries' worth of detail.

### 6.3 Single-region proof (why re-bucketing is not enough)

| Region | Points | Pixel build alone |
|---|---:|---:|
| **CAN-5** | **38,303** | **143.6 ms** |
| ATA-1 | 23,634 | 97.4 ms |
| USA-70 | 19,222 | 69.9 ms |
| GBR-175 | 13,301 | 37.3 ms |
| NOR-9 | 10,316 | 36.9 ms |
| DNK-8 | 10,225 | 33.0 ms |
| RUS-78 | 10,179 | 36.7 ms |
| RUS-72 | 10,063 | 41.2 ms |
| CAN-9 | 9,658 | 36.6 ms |
| CHL-3 | 9,515 | 28.6 ms |

CAN-5 is `CAN-5` in the **candidate** set too (38,303 points) — the merge did not create it; it is
Natural Earth's Arctic detail. Output points/region: p50 287, p90 1,891, p99 9,151, max 38,303; only
two regions exceed 20k.

### 6.4 render_profile (same dataset)

- `U10` 3D subnational streamed build (46 chunks) + first pick: **2,881,184 µs** total.
- `U11` parent-scoped subnational pick: 2–4 µs.
- `U18` enter 2D plan (geometry + subnational build): 435,293 µs (the A3 cold-build exception path).
- `U19` 2D geometry: warm 54,268 µs / cold 436,662 µs (8.0×).
- `C08` building-cache rebuild (1,086 regions): 2.7 ms; `C03` forced tick: 4.7 ms.
- `U15` streamed globe rebuild: 8 steps, worst step 40 ms.

### 6.5 What would fix it (for the "optimize after" iteration)

Plain `N`/area-floor changes are the **wrong lever for this failure**: they change how many regions
carry the same source geometry. Lowering N (960 at N=2) or raising the floor (1,010 at A12/N=3)
reduces the count → *increases* points per 24-region chunk to 22.3k/24.7k (+13–24%) and leaves
CAN-5 (a source ring) untouched. Raising N (1,196 at N=4) spreads geometry to ~18k/chunk but still
cannot split a 38k-point region. Options in measured order:

1. **Geometry-budget streaming with ring-level continuation** (game code, `map_2d.gd`
   `_sub_scaled_process_chunk`): stop a frame after a points/rings budget (≈25–30k points ≈ 80–95 ms
   at the measured rate) and continue the *same* region's remaining rings next frame. Only this
   guarantees the invariant for any dataset; expected 32–38 frames (≈2.1–2.5 s, similar to the
   current 2.87 s) and no frame near 120 ms.
2. **Simplify/decimate the heavy source rings** (tooling/data): RDP ≈0.01–0.02° for rings above a
   point cap, and/or drop rings smaller than ~1 px at 8192×4096. Decimating CAN-5 from 38.3k to
   ≤20k (≈75 ms) and ATA-1 below 97 ms buys margin, shrinks the 38 MB asset, and complements (1);
   alone it does not cap a 24-region chunk that aggregates several big countries.
3. **Reduce the pixel chunk size** (24 → 8): fixes chunks 34/1/7/33 (~8–15k points each) but **not**
   CAN-5 (143.6 ms in a one-region chunk). Not sufficient alone.
4. **Accept** the one-time spike: the pixel stream is a one-time-per-session window, but it violates
   the A3 "no single-frame stall > 120 ms on any user-triggered path" invariant unless the human
   grants an exception (the existing cold-build exception covers only the 2D-Plan cold build).

Whichever path is chosen, re-run `tools/diag_d16_chunk_budget.gd` and
`tools/render_profile.gd` as the gate.

## 7. Files changed

- **Authoritative assets (written via the EXPECTED=1086 gate):**
  `world_regions_subnational.json`, `region_id_map.json`, `world_stats.json`,
  `coverage_report.json`, `region_populations.json`, `region_features.json`.
- **Tools:** `tools/regenerate_regions_v11.gd` (D16 criteria, candidate hooks, real speck merge,
  id crosswalk, write-failure exit); new `tools/diag_d16_chunk_budget.gd` (120 ms gate);
  `tools/diag_b1_economy.gd` and `tools/test_game_core.gd` expect 1,086; `tools/render_profile.gd`
  and the two `diag_subnational_*_verify.gd` labels updated to the new count.
- **Docs:** this file; `CHANGELOG.md` (alpha.45); kanban card
  `.devtool/features/d16-region-source-upgrade-2026-12-08.md`.
- **Not changed:** no game code (`scenes/`, `state/`, `ui/`, `utils/`), no
  `new-game-project-v1.0-backup/`, no ROADMAP edit. The old 893 dataset remains recoverable from git
  (`HEAD:new-game-project/assets/world_regions_subnational.json`).
- **Doc follow-up:** `AGENTS.md` still quotes the 893 smoke-test output and the V11/H1c result; it
  should be refreshed once the human decides the perf question (deliberately outside this leg's
  stated edit scope).

## 8. Reproduce

```powershell
# From E:\Projects\idk-demo (Godot 4.7.2; always pass --log-file inside the workspace)
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'

# 1) Dry-run (must print regions=1086|match=true), then the gated write
& $g --headless --log-file d16_leg2b_regen_dryrun.txt --path new-game-project -s res://tools/regenerate_regions_v11.gd
$env:WRITE='1'; $env:EXPECTED='1086'
& $g --headless --log-file d16_leg2b_regen_write.txt --path new-game-project -s res://tools/regenerate_regions_v11.gd

# 2) Regenerate the authoritative hooks for the new set (writes 4 files, COVERAGE|PASS)
cd new-game-project; python generate_world_stats.py; cd ..

# 3) Parser + smoke
cd new-game-project; python parse_ne_admin1.py --check; cd ..
& $g --headless --log-file d16_leg2b_smoke.log --path new-game-project --quit-after 3

# 4) Functional probes
& $g --headless --log-file d16_leg2b_econ.log --path new-game-project -s res://tools/diag_b1_economy.gd
$env:APPDATA='E:\Projects\idk-demo\.appdata'
& $g --headless --log-file d16_leg2b_savemig.log --path new-game-project -s res://tools/diag_b1_save_migration.gd
& $g --headless --log-file d16_leg2b_seam.log --path new-game-project -s res://tools/diag_split_seam.gd
& $g --headless --log-file d16_leg2b_v2dcache.log --path new-game-project -s res://tools/diag_vector2d_cache_verify.gd
& $g --headless --log-file d16_leg2b_testcore.log --path new-game-project -s res://tools/test_game_core.gd
& $g --headless --log-file d16_leg2b_keyhole_auth.log --path new-game-project -s res://tools/diag_ne_admin1_keyhole.gd -- `
  --regions=res://assets/world_regions_subnational.json `
  --holes=res://assets/data_sources/provisional/ne_admin1_keyhole_report.json --label=authoritative-1086

# 5) The 120 ms per-chunk gate (exit 1 while the pixel path is over budget)
& $g --headless --log-file d16_leg2b_chunk_budget.log --path new-game-project -s res://tools/diag_d16_chunk_budget.gd
& $g --headless --log-file d16_leg2b_render_profile.log --path new-game-project -s res://tools/render_profile.gd
```
