# D16 Leg 2g — raw admin-1 adoption (max detail, ~4,591 regions)

**Status: direction APPROVED by the human (2026-12-09).** Adopt the RAW Natural Earth
admin-1 region set as the authoritative subnational dataset — maximum detail, no
value-equalization and no merging. Optimization is explicitly deferred; finishing the map
is the priority.

**Supersedes** `docs/b1-d16-leg2f-prompt.md` (the 1,980-region candidate gated write) and
the blob-fix / candidate-count sections of `docs/b1-d16-leg2e-verification-checklist.md`.
Do NOT run leg 2f.

## Decision

- Target: **~4,591 regions** = 4,590 NE admin-1 atoms + the Baikonur lease as **KAZ-17**.
- Source: `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json`
  + `map-editor/data/baikonur_region.json` (the Region Studio correction).
- No merging, no value-equalization: every admin-1 atom ships as its own region.
- This is the exact map Region Studio renders (the human reviewed and approved it).

## Approach — reuse the leg-2e machinery, add a keep-all mode

`new-game-project/tools/regenerate_regions_v12.py` already does schema conversion,
keyhole-host locking, a tiny-feature floor (e.g. Vatican), hooks and save-migration.
Add a `--keep-all` (raw) mode that:

- SKIPS `merge_country()` / greedy value-equalization — emit every atom,
- KEEPS keyhole-host locking, schema conversion and the tiny-feature floor,
- ADDS KAZ-17 from `map-editor/data/baikonur_region.json`,
- keeps the dry-run default + `--check` (never writes authoritative without the gate).

## Hard gates (all must pass before commit)

- **A3 120 ms chunk budget** on the AUTHORITATIVE dataset: vector max < 120 ms AND pixel
  max < 120 ms. If it fails, STOP and report — do not ship a stalling dataset; the human
  decides optimize-vs-curate. (Expected to pass: the candidate measured 10.3 / 7.1 ms at
  1,980 regions, and the build is spread by the 22,000-point/frame streaming budget.)
- Smoke `--quit-after 120`: exit 0, `Loaded 201 countries / 4,591 subnational regions /
  174 capital cities`, no `SCRIPT ERROR`, no `TRIANGULATION_FAILED`.
- Save migration `SAVEMIG_PASS failures=0` — reverse max-overlap / nearest policy for
  regions with no old-overlap owner (raw 4,591 is finer than 1,086, so most need it).
- Hooks rebuild: `region_populations.json` + `region_features.json` for 4,591; the
  population sum stays consistent with `world_stats.json`.
- `world_adjacency.json` (country-level, 201) unchanged.
- Keyholes: lock the 44 hosts; **retain/report** the 16 sub-pixel raw-ring failures
  (dropping them would erase Monaco / Gibraltar / Macau).
- The alpha.51 split-child merge crash fix (`86dcf59`) is committed + verified — leave it
  alone, but test it together with this write (both touch split/merge).

## Steps

1. Add `--keep-all` mode to `regenerate_regions_v12.py` (+ the `.gd` wrapper passthrough).
2. Dry-run + validate (no writes): expect 4,591 regions / 201 countries / 0 schema errors /
   0 bad centers.
3. Gated write: authoritative `world_regions_subnational.json` (4,591), `region_id_map.json`,
   `region_populations.json`, `region_features.json`. Leave `world_adjacency.json` unchanged.
4. Run every gate above; stop + report on any failure.
5. CHANGELOG (next alpha) + ROADMAP D16: raw admin-1 adopted, count, gates, hashes.
6. Commit + push (with human permission). Report `docs/b1-d16-leg2g-write.md` with
   candidate/authoritative hashes + every gate result.

## Deferred (explicitly, per the human)

- Performance optimization beyond the 120 ms gate (FPS tuning, culling, LOD) — only if a
  gate or the live FPS actually regresses.
- Reducing the region count for manageability — raw detail wins for now.