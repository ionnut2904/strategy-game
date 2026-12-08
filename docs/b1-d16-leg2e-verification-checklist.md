# D16 Leg 2e candidate — independent verification checklist (pre-gated-write)

Grounded in `docs/b1-d16-leg2e-rework.md` (the agent's own results). This is the independent
pass/fail gate to run **before** approving the authoritative write (leg 2f). Candidate lives in
`d16_v12_candidate/` (1,980 regions). Use the usual Godot invocation (`$g --headless --path
new-game-project`). Anything in **[ ]** is a pass/fail item.

## A. Data integrity

- [ ] Candidate checker: `python new-game-project/tools/regenerate_regions_v12.py --check d16_v12_candidate/world_regions_subnational_v12_candidate.json` → 1,980 regions / 201 countries / 0 schema errors / 0 bad centers.
- [ ] Godot validator: `& $g --headless --path new-game-project -s res://tools/regenerate_regions_v12.gd -- --check` → PASS.
- [ ] Schema exact: every entry is `{id, name, parent_country, center_2d, polygons}` (+ optional `tags` / `logistics_penalty`); no unexpected fields; `center_2d` inside its own ring (0 outside).
- [ ] Population sum equals `world_stats.json` total (**8,151,314,661**); 0 country mismatches.
- [ ] Coverage: **201/201** countries present; ATA = 1 region; TUV absent; PSE = 2 regions; KAS named "Siachen Glacier".

## B. Blob-fix (the whole point of the rework)

- [ ] TUR / ESP / ROU / FRA / GBR (+ DEU / POL / ITA / SVN): largest-region share ≤ ~25% of country area (no blob). Spot-check the report table: TUR 21 regions / largest 7.2%, ESP 16 / 15.0%, ROU 13 / 13.8%, FRA 32 / 15.7%, GBR 45 / 21.4%.
- [ ] Atomic exceptions are source-unit sizes, **not** merge blobs: AUS Western Australia 32.9%, ARE Abu Dhabi 83.5%, KWT 69.8%, SUR 76.9%, ISR 65.7%, PSE West Bank 94.4%, ATA 100%.

## C. Geometry / keyhole / antimeridian

- [ ] Keyhole: **44/44** keyholed holes excluded (lon/lat **and** pixel path), 0 keyhole-ring triangulation failures, 44 slits intact — run `diag_ne_admin1_keyhole.gd` against the candidate path.
- [ ] **16 sub-pixel raw-ring failures** (inherited from source, largest 0.0020°²) — DECISION: retain/report (recommended) vs drop (would erase Monaco/Gibraltar/Macau). Confirm they are not keyhole rings.
- [ ] 0 new interior rings created by merge/metro; 0 bridge failures.

## D. Performance gate (A3 — the hard 120 ms invariant)

- [ ] `diag_d16_chunk_budget_candidate.gd` (with `D16_CANDIDATE` set) → vector max **< 120 ms** AND pixel max **< 120 ms**. (Agent reports vector 10.3 ms / pixel 7.1 ms — verify independently.)
- [ ] After the authoritative write, `diag_d16_chunk_budget.gd` (authoritative) still < 120 ms.

## E. Gameplay integration

- [ ] `diag_split_seam.gd` → SEAM_DONE (split 1→2 polys, merge 2→1, area ratio 1.0, 0 interior seam edges).
- [ ] `diag_vector2d_cache_verify.gd` → V2DCACHE_PASS.
- [ ] `diag_b1_economy.gd` → B1ECON_PASS.
- [ ] Smoke `--quit-after 120` → exit 0, `Loaded 201 countries / 1,980 regions / 174 capitals`, no SCRIPT ERROR.

## F. Save migration (GAP — must resolve before the write)

- [ ] Save map: 1,086/1,086 current IDs + 4,752/4,752 `region_id_map.json` entries mapped; 0 lost / 0 unmapped.
- [ ] **Blocker:** 951 candidate regions have **no old-overlap owner** (the candidate is finer than 1,086). The gated migration needs a reverse max-overlap / nearest fallback so every old region ID resolves — this is NOT implemented in the candidate map. Implement it in leg 2f.
- [ ] `diag_b1_save_migration.gd` (APPDATA redirected to a workspace dir) → SAVEMIG_PASS failures=0 — only meaningful after the reverse policy exists.

## G. Open decisions to settle before the gated write

- [ ] **Final count:** accept **1,980** (target sum 1,789; the +191 are disconnected islands / overseas / locked-keyhole hosts / atomic units that cannot legally merge). Recommend: accept.
- [ ] **Architecture:** Python/shapely generator + GDScript validator/entry. Recommend: approve (shapely 2.1.2 + stdlib, no new dependency).
- [ ] **Tags are metadata only:** 89 overseas / 141 exclave / 202 tiny-island / 10 hinterland / 25 metro; `logistics_penalty: 0.35` is not wired to economy yet. Confirm metadata-only for now.
- [ ] **Population hooks** are sum-correct but their within-country distribution is synthetic (e.g., Greenland regions ~1.5M each). Do not treat regional income/balance as realistic until the hooks improve.
- [ ] **Working-tree game-code changes are a deliberate crash fix (alpha.51), not part of the dataset rework:** `merge_back_split_countries()` erased a split child while active operations still referenced it, so the next rules tick read an erased `GameState.countries` key (crash at `operations_rule.gd:35`, `'TWN_ai_red'`). The fix adds `GameRules.remap_active_operation_country()` + `_dedupe_operation_sources()` (game_rules.gd), a remap call before the erase in map_2d.gd, and defensive guards in operations_rule.gd. Verify it (smoke + a split/merge-while-attacking scenario), then commit it **separately as alpha.51** — do not fold it into the rework write. Coordinate: the fix and the rework both touch split/merge, so test them together.

## Verdict

All of **A–F** pass **and** every **G** item decided → approve the leg-2f gated write.
Any failure or undecided blocker → stop and report; do not write.