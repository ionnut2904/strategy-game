# D16 Leg 2f — gated authoritative write (handoff prompt)

> Hand this to the leg-2e agent **after** the human approves the leg-2e Checkpoint (criteria,
> final count, tags, architecture). It performs the authoritative write + save migration + final
> gates. Source of truth for the candidate: `docs/b1-d16-leg2e-rework.md` + `d16_v12_candidate/`.

---

**D16 Leg 2f — gated authoritative write (activates the leg-2e candidate).**

Context: Leg 2e produced a CANDIDATE — 1,980 regions in `d16_v12_candidate/` (report:
`docs/b1-d16-leg2e-rework.md`). It passed its own checks and the 120 ms chunk gate. Nothing
authoritative has been written. This leg performs the GATED WRITE only after explicit human
approval of the leg-2e Checkpoint.

Hard rules:
- No authoritative write before explicit human approval.
- Every gate below must pass before the commit; stop and report on any failure.
- Do not silently commit unrelated working-tree changes (see step 9).

Preconditions — confirm with the human first:
1. Final count accepted — recommend **1,980** (target sum 1,789; the +191 are disconnected
   islands / overseas / locked-keyhole hosts / atomic units that cannot legally merge).
2. Architecture approved — Python/shapely generator (`tools/regenerate_regions_v12.py`) +
   GDScript validator/entry (`tools/regenerate_regions_v12.gd`); shapely 2.1.2 + stdlib, no new
   dependency.
3. The 16 sub-pixel raw-ring triangulation failures — **retain/report** (dropping them would erase
   Monaco/Gibraltar/Macau). They are source-inherited, not keyhole rings.
4. Save-migration reverse-ownership policy approved (step 2).

Steps:
1. **Dry-run + validate (no writes).** `python new-game-project/tools/regenerate_regions_v12.py --check d16_v12_candidate/world_regions_subnational_v12_candidate.json` and `& $g --headless --path new-game-project -s res://tools/regenerate_regions_v12.gd -- --check`. Expect 1,980 regions / 201 countries / 0 schema errors / 0 bad centers.
2. **Implement the save-migration reverse policy.** 951 candidate regions have no old-overlap owner (the candidate is finer than 1,086). Add a reverse max-overlap / nearest fallback so every old region ID resolves; extend `region_id_map_v12_candidate.json` (keep 1,086/1,086 + 4,752/4,752 mapped, 0 lost).
3. **STOP — Checkpoint.** Present the dry-run results, the reverse policy, and the gate plan to the human. Proceed to the write ONLY on explicit approval.
4. **Gated write.** Write authoritative `new-game-project/assets/world_regions_subnational.json` (1,980 regions), `region_id_map.json`, `region_populations.json`, `region_features.json`, and the region-adjacency file. Leave `world_adjacency.json` authoritative-unchanged unless separately approved. Use the generator's explicit write path (dry-run is the default).
5. **Perf gate (A3, hard).** `diag_d16_chunk_budget.gd` on the AUTHORITATIVE dataset → vector max **< 120 ms** AND pixel max **< 120 ms**. Stop if exceeded.
6. **Save migration.** `diag_b1_save_migration.gd` (APPDATA redirected to a workspace dir) → SAVEMIG_PASS failures=0.
7. **Gameplay integration.** `diag_split_seam.gd` SEAM_DONE; `diag_vector2d_cache_verify.gd` V2DCACHE_PASS; `diag_b1_economy.gd` B1ECON_PASS.
8. **Smoke.** `--quit-after 120` → exit 0, `Loaded 201 countries / 1,980 regions / 174 capitals`, no SCRIPT ERROR. Blob-fix spot-check: TUR/ESP/ROU/FRA/GBR largest share ≤ ~25%.
9. **Handle the working-tree game-code crash fix (alpha.51) separately.** `map_2d.gd` (+4), `game_rules.gd` (+52), `operations_rule.gd` (+15) are a deliberate crash fix — merge-back erased a split child while active operations referenced it (crash at `operations_rule.gd:35`, `'TWN_ai_red'`), fixed by `GameRules.remap_active_operation_country()` + `_dedupe_operation_sources()` + defensive guards. It is unrelated to the dataset rework: verify it (smoke + a split/merge-while-attacking scenario) and commit it separately as alpha.51. Do not fold it into this write, but do test it together with the rework since both touch split/merge.
10. **Hooks/stats.** If the write changes economy hooks, re-run the hook/stats rebuild so `world_stats.json` / coverage stay consistent.
11. **Docs.** CHANGELOG entry (next alpha) + ROADMAP D16 section: candidate → adopted, count, blob-fix, gates, hashes.
12. **Commit + push** (with human permission). Report `docs/b1-d16-leg2f-write.md` with candidate/authoritative hashes + every gate result.

Verification gates (all must pass before commit): coverage 201/201 · exact schema · blob-fix · keyhole 44/44 · chunk-budget < 120 ms (authoritative) · seam · cache · economy · save-mig · smoke.