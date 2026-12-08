# D16 Leg 2d — value-normalized region granularity refinement

**Date:** 2026-12-08 · **Status:** COMPLETE — the authoritative dataset is now **1,009 regions**
(1,086 → 1,009), with 77 contiguous, value-normalized merges, overseas/exclave tags and a clean
save migration. Game code is untouched. This completes the region-granularity refinement decided
after leg 2c; B2 (units) can proceed.

**Inputs:** ROADMAP §0 "Region granularity refinement decided" + the leg 2c outcome,
[research](../docs/research/region_granularity_research.md), [leg 2b report](b1-d16-leg2b.md).
**Base:** the authoritative leg-2b/2c 1,086-region dataset at commit `1bff698` (unchanged since
`2b5578f`). The merge pass is a post-pass over that base; no candidate regeneration was needed.

---

## 0. Bottom line

| Metric | Before | After | Delta |
|---|---:|---:|---:|
| Regions | **1,086** | **1,009** | **−77 (−7.1%)** |
| Polygon points | **898,987** | **887,305** | **−11,682 (−1.3%)** |
| Rings | **5,476** | **5,341** | **−135 (−2.5%)** |
| GBR | 20 | **19** | −1 (London metro) |
| FRA | 21 | **19** | −2 (Rhône absorbs Bouches-du-Rhône + Alpes-Maritimes) |
| RUS | 39 | **39** | unchanged |
| SVN | 3 | **3** | unchanged |
| USA | 46 | **46** | unchanged |

- **No per-country count cap was used.** Regions merge only when they are both under the country's
  size target and under its value floor (or are a tiny/extreme-size metro outlier), subject to
  contiguity, compactness, vertex/area caps and keyhole protection.
- **UK spot-check:** `GBR-88 Camden` merged into `GBR-104 Westminster` → **one Greater London metro**
  (67 points, 0.0034 deg²); the 10 detached overseas territories (Falklands, Cayman, BVI, Saint
  Helena, Tristan, South Georgia, Middle Caicos, Anguilla/East End, Montserrat/Saint Anthony,
  Bermuda/Saint George) are tagged `exclave` + `overseas` + `logistics_penalty = 0.35` and remain
  geographically separate. Orkney/Shetland/Hebrides/Isle of Man stay as near-shore island regions
  (gap < 10°), not tagged overseas.
- **France:** the two smallest metropolitan regions (Bouches-du-Rhône, Alpes-Maritimes) merged into
  `FRA-88 Rhône`; the 16 detached territories (French Guiana, Réunion, Antilles, Polynesia,
  Kerguelen, Mayotte, …) are tagged. Corsica stays separate (near-shore, not overseas).
- **Keyhole enclaves:** keyholed hosts are never merged or dissolved. The authoritative probe is back
  to **13/13 excluded in lon/lat and pixel**, 0 keyhole-ring triangulation failures and the same four
  known-class `SLIT_VERTEX_MISSING` rounding warnings as leg 2b.
- **Save migration:** `region_id_map.json` still has **4,752 entries, 0 missing targets**;
  `SAVEMIG_PASS failures=0`.

## 1. Importance score and floors

```
score = 1.0 * sqrt(population / 1e6)          # area-share population hook, compressed
      + 4.0 * sqrt(cos-corrected area deg²)   # size/value baseline
      + 3.0 * sqrt(urban_center_pop / 1e6)    # major urban centre (port proxy; no port dataset in B1)
      + 5.0 if country capital region
      + 2.0 if the country's only land contact with a neighbour
```

Named constants in [tools/regenerate_regions_v11.gd](../new-game-project/tools/regenerate_regions_v11.gd):

| Knob | Value | Meaning |
|---|---:|---|
| `VALUE_FLOOR_FRAC` | 0.60 | merge only below 60% of the country's median score |
| `SIZE_TARGET_FRAC` | 0.50 | ... AND below 50% of its target region area (`country area / current count`) |
| `TINY_REGION_AREA_DEG2` | 0.01 | borough-sized specks merge even when high-score (London) |
| `EXTREME_SIZE_FRAC` | 0.25 | extreme metro outliers in dense countries |
| `MAX_NORMALIZE_TARGET_AREA_DEG2` | 10.0 | outlier rule only when average region area is dense (protects RUS/USA/CAN/AUS) |
| `EXTREME_SIZE_URBAN_MIN` | 500,000 | outlier rule only for real metro centres |
| `METRO_KEEP_CENTER_MIN` | 2,000,000 | major metros (London/Paris/Manchester/Birmingham) are never merged away |
| `SMALL_COUNTRY_REGION_FLOOR` | 3 | countries with ≤3 regions are already normalized (SVN) |
| `CAPITAL_MERGE_MAX_AREA_DEG2` | 2.0 | a tiny capital may join only a small, stronger neighbour |
| `MERGE_MAX_POINTS` | 20,000 | vertex cap on a merged result |
| `MERGE_MAX_AREA_DEG2` | 60.0 | area cap on a merged result |
| `MERGE_MAX_COMPACT` | 6.0 | perimeter/sqrt(4π·area) compactness cap (no fractal blobs) |
| `EXCLAVE_MIN_GAP_DEG` / `EXCLAVE_LAND_GAP_DEG` | 10 / 25 | detached-component tagging thresholds |

Merge target = the adjacent same-country region with the highest score (ties by id); the target's
id/name is kept and all source candidate ids are remapped to it. Every merge is contiguous
(candidate-adjacency derived), never crosses water (no adjacency), and passes the compactness /
points / area guards. Keyhole hosts are excluded as both source and target.

The 77 merges are dominated by 4→3 / 5→3 / 7→5 countries; the largest totals are UZB 6→3,
TCD 7→5 and DZA 9→7. Full per-country deltas are printed by the dry-run
(`REGEN|GRANULARITY_COUNTRY|…`).

## 2. Overseas / exclave tags

51 regions carry:

```json
"exclave": true,
"overseas": true,
"logistics_penalty": 0.35
```

Tags are data-only (the game loader ignores them today; B2 consumes them). Per country: FRA 16,
GBR 10, USA 7, DNK 5, NLD 4, NZL 4, plus AUS/ESP/PRT/IDN/NOR/etc. A detached component is tagged
when its polygon-level gap from the country's capital/main landmass is ≥10°; far land-bordered
exclaves (French Guiana, Kaliningrad-style cases) use the 25° rule. Near-shore islands (Tasmania,
Hainan, PEI, Corsica, Orkney, …) are deliberately **not** tagged.

## 3. Verification

| Probe | Result |
|---|---|
| Gated dry-run (EXPECTED=1009) | `regions=1009 … match=true`; 77 merges printed; exit 0 |
| Smoke (`--quit-after 3`) | exit 0 · 201 countries · **1,009 regions** · 174 capitals · no `SCRIPT ERROR` |
| `diag_b1_save_migration.gd` | `SAVEMIG_PASS failures=0` (removed region remapped, legacy defaults) |
| `diag_split_seam.gd` | `SEAM_DONE` · area ratio **1.0**, 0 interior edges |
| `diag_vector2d_cache_verify.gd` | `V2DCACHE_PASS` (warm == cold byte-identical) |
| `test_game_core.gd` | `TESTCORE_PASS failures=0` |
| `diag_b1_economy.gd` | `B1ECON_PASS failures=0` (region sums == country population) |
| `diag_ne_admin1_keyhole.gd` (authoritative) | **13/13** keyholed enclaves excluded in lon/lat and pixel; 0 keyhole-ring failures; same 4 known rounding warnings |
| `diag_subnational_scaled_verify.gd` | `SUBSCL_VERIFY_PASS` · 1,009 caches + mesh |
| `diag_subnational_chunk_verify.gd` | `SUBVERIFY_PASS` · 1,009 caches + mesh |
| `diag_subnational_process_verify.gd` | `SUBPROC_VERIFY_PASS` · completes in 43 real frames |

## 4. Reproduce

The fast post-pass reads the preserved 1,086 base (the leg-2b/2c commit) + its hooks/id map:

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
$base = 'E:\Projects\idk-demo\.leg2d_base'; New-Item -ItemType Directory -Force $base | Out-Null
cmd /c "git show 1bff698:new-game-project/assets/world_regions_subnational.json > $base\world_regions_subnational.json"
cmd /c "git show 1bff698:new-game-project/assets/region_features.json > $base\region_features.json"
cmd /c "git show 1bff698:new-game-project/assets/region_populations.json > $base\region_populations.json"
cmd /c "git show 1bff698:new-game-project/assets/region_id_map.json > $base\region_id_map.json"

$env:MERGE_ONLY='1'; $env:EXPECTED='1009'
$env:BASE_PATH="$base\world_regions_subnational.json"
$env:BASE_FEATURES_PATH="$base\region_features.json"
$env:BASE_POPULATION_PATH="$base\region_populations.json"
$env:BASE_ID_MAP_PATH="$base\region_id_map.json"
& $g --headless --path new-game-project -s res://tools/regenerate_regions_v11.gd          # dry-run
$env:WRITE='1'; & $g --headless --path new-game-project -s res://tools/regenerate_regions_v11.gd

# Rebuild the generated hooks/world_stats for the 1,009 regions
cd new-game-project; python generate_world_stats.py
```

The original candidate → kept/auto path remains available (default, no `MERGE_ONLY`) and takes
~4 min headless; it now also runs the same granularity pass after the kept/auto stage.

## 5. Caveats / non-goals

- **No split of legacy blobs.** The 1,086 base already contained giant component-merge blobs
  (`GBR-175 Highland`, `FRA-88 Rhône`). This leg merges low-value/underweight regions; it does not
  split existing ones. FRA's metropolitan count drops because the two small southern regions merge
  into Rhône (the only contiguous neighbours), so Rhône grows to ~43 deg².
- **GBR polygon reduction is small (−20 points).** The London over-detail was two tiny boroughs; the
  bulk of GBR's points is Highland/island geometry, not internal London borders. GBR's region count
  and London metro are the meaningful change.
- **No port/terrain dataset** was added (deferred). The urban-centre term doubles as the major-port
  proxy; `sole_border` covers land-border strategy.
- **No game code / gameplay changes.** Only data/pipeline tools and assets changed.
- The grade/score floors are re-runnable knobs (constants above); raising `VALUE_FLOOR_FRAC` reduces
  the count further but collapses small countries (0.75 already takes RUS 39→26).

## 6. Files changed

**Data assets (regenerated):** `world_regions_subnational.json` (1,009 regions),
`region_id_map.json` (4,752 entries), `world_stats.json`, `coverage_report.json`,
`region_populations.json`, `region_features.json`.

**Tools:** `tools/regenerate_regions_v11.gd` (granularity pass + `MERGE_ONLY` fast path + keyhole-host
protection + EXPECTED 1009); probe count constants updated in `diag_b1_economy.gd`,
`test_game_core.gd`, `render_profile.gd`, `diag_subnational_{chunk,scaled}_verify.gd`.

**Docs:** this report, `CHANGELOG.md` (alpha.49), `ROADMAP.md`, kanban card.
