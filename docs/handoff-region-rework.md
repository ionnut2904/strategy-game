# Handoff: Proper Region Dataset Rework (supersedes the merge-leg)

**Goal:** regenerate the subnational region dataset so no country is a single giant blob (Turkey/Spain/Romania/France/UK are currently "mostly empty" — collapsed into one misnamed region each) and no country has borough-scale specks (London). Clean, value-normalized regions; region count scales with country size.

**Do NOT re-run the old merge-leg (leg 2d)** — it is merge-only and cannot split blobs. This rework regenerates from source with corrected criteria + true value-equalization.

## Environment
- Repo `E:\Projects\idk-demo`; Godot project `new-game-project\` (every Godot command needs `--path new-game-project`).
- Godot: `E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`
- Probe: `& $g --headless --log-file E:\Projects\idk-demo\<n>.log --path new-game-project -s res://tools/<t>.gd`
- Baseline: `84fb13c` (alpha.48) = 1,086 regions. The superseded merge-leg work is stashed at `stash@{0}` (`git stash pop` to recover — its scoring/merge code is reusable, but merge-only scope is the wrong approach). Deeper recovery: tag `pre-leg2b-893` = the 893-region pre-leg-2b dataset.

## Read first
- `AGENTS.md` (repo root) — project conventions, run/verify commands, pitfalls.
- `docs/region-rework-diagnosis.md` — root cause + data tables + fix direction (**read this**).
- `docs/research/region_granularity_research.md` §4(a)(2)-(3) — value-equalization + size normalization.
- `docs/b1-d16-leg2b.md` §2, `docs/b1-d16-leg2d.md` — what failed + why.
- `new-game-project/tools/regenerate_regions_v11.gd` — the generator whose kept criteria are the defect (`area ≥ 8 deg²` floor + longest-shared-border collapse).

## Root cause (detail in the diagnosis)
The NE admin-1 source `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json` has full detail (TUR=81, ESP=52, ROU=42, FRA=121, GBR=280 features). Leg 2b collapsed every sub-8 deg² unit into the largest kept region → blobs (Konya = whole Turkey, Badajoz = whole Spain, Cluj = whole Romania, Rhône = metro France, Highland = whole UK). London's boroughs survived as protected specks beside the Highland blob.

## Task
Regenerate `world_regions_subnational.json` + companion hooks from the NE admin-1 source with:
1. **Corrected kept criteria** — preserve admin-1 detail (drop/renormalize the `area ≥ 8 deg²` floor + longest-border collapse); keep genuine admin-1 units as candidates; merge only what equalization actually needs.
2. **Value-equalization INCLUDING blob splitting** — score each region (population + area + strategic position); iterate until every region's score is within a tolerance band of its country's median AND region area is normalized (target area ∝ country area / count; penalize extreme variance). Merges specks **and splits blobs** so no region dominates a country.
3. **Metro rule** — London (and other dense metros) become 1–3 coherent metro regions, not protected specks.
4. **Overseas territories** — keep tagged `exclave/overseas` + logistics penalty, geographically separate.

## Guardrails
- **NO flat per-country cap** (count scales with size: RUS 39 / USA 46 / CAN 11 / SVN 3 is the right shape — the problem is uneven value density, not total count).
- Contiguous only; never across significant water; compactness-capped; don't lump distant islands.
- Regions are the administrative/visual layer — do **NOT** touch the conquest mechanic (fluid fronts; `map_2d.split_country_state()` carves `{target}_{attacker}` countries).
- Do **NOT** regress the 120 ms stall gate (leg 2c): re-run `diag_d16_chunk_budget.gd` + `render_profile.gd`; every frame < 120 ms (`SUBNATIONAL_FRAME_POINT_BUDGET = 22000`).
- Save migration: region ids change → `region_id_map.json` must remap existing saves; run `diag_b1_save_migration.gd`.
- **Timebox** this data leg — yield a clean dataset without endless tuning.

## Verification (all green)
- Smoke (`--quit-after 3`) exits 0, no SCRIPT ERROR, prints `Loaded N subnational regions`.
- `analyze_region_merge.gd` (count + distribution), `diag_d16_chunk_budget.gd` + `render_profile.gd` (< 120 ms/frame), `diag_b1_save_migration.gd`, `diag_2d_sub_conquest_visible.gd` (SUBCONQ_PASS), `diag_vector2d_cache_verify.gd` (V2DCACHE_PASS), `diag_split_seam.gd` (SEAM_DONE).
- Spot-check: TUR/ESP/ROU/FRA/GBR each get multiple coherent regions (not one blob); London = 1–3 coherent metros (not specks beside a blob); SVN stays ~3; RUS/USA stay ~39/46. Report per-country counts + largest/smallest region deg² before/after for TUR/ESP/ROU/FRA/GBR.

## Deliverables
- Regenerated dataset + hooks (`world_regions_subnational.json`, `region_id_map.json`, `region_populations.json`, `region_features.json`, `world_stats.json`, `coverage_report.json`).
- Updated generator with the corrected criteria + value-equalization + blob splitting.
- Report: per-country counts (before/after), largest/smallest deg², verification results, deviations.
- **Do NOT commit/push** — the lead reviews + commits with permission.

## What NOT to do
- Do NOT re-run leg 2d unchanged; do NOT ship blobs or borough specks; do NOT add a flat cap; do NOT change the conquest mechanic or the leg-2c streaming budget.