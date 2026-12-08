# Region Dataset Defect Diagnosis — 2026-12-08

## Summary

The merge-leg (leg 2d, value-normalized region merge) produced 1,009 regions (uncommitted) but did
**not** fix the reported over-detail / under-detail problems. The root cause is **upstream of the
merge leg**: leg 2b's kept criteria collapsed the Natural Earth admin-1 detail into giant misnamed
blobs. The merge leg is merge-only by design and could not split blobs; its guardrails preserved the
London borough specks. The fix requires regenerating from the NE admin-1 source with corrected kept
criteria **plus** true value-equalization including blob splitting.

## What the merge-leg agent did

- **No commits since `84fb13c`** (alpha.48). All leg-2d work was uncommitted working-tree only
  (since stashed to `stash@{0}`, recoverable via `git stash pop`).
- CHANGELOG `2.0.0-alpha.49` claimed: 1,086 → **1,009 regions** (−77), GBR 20→19 ("two London
  boroughs merged into one Greater London metro"), FRA 21→19, RUS/SVN/USA unchanged, 51 exclave/
  overseas tags, `EXPECTED=1009` gate, `MERGE_ONLY=1` fast path over the preserved 1,086 base.
- The dataset **was regenerated but not committed**; the user's game session predated the write, so
  the screenshots they reported were the **pre-merge 1,086 rendering**.

## Dataset analysis (working tree vs `84fb13c` = 1,086 baseline)

| Country | 1,086 → 1,009 | largest region (deg²) | smallest (deg²) | note |
|---|---|---|---|---|
| SVN | 3 → 3 | Ljubljana 2.28 | 0.018 | **unchanged** — "too many" NOT in data |
| ROU | 4 → 3 | **Cluj 26.0** (blob = whole Romania) | 0.032 | merged Suceava into blob |
| TUR | 5 → 5 | **Konya 76.2** (blob = whole Turkey) | 0.42 | unchanged; blob predates leg |
| FRA | 21 → 19 | **Rhône 63.4** (blob = ~all metro France) | 0.006 | only Paris+Corsica draw borders |
| ESP | 7 → 6 | **Badajoz 50.8** (blob = whole Spain) | 0.31 | merged Seville into blob |
| GBR | 20 → 19 | **Highland 30.8** (blob ≈ whole UK) | 0.005 (Westminster) | Camden merged in; specks remain |
| RUS 39→39, USA 46→46, DEU 5→5 (Hesse 30.7 blob), POL 3→3, ITA 5→5 | | | | |

The reported "inversion" (Slovenia many, others few) is **not** in the regenerated dataset — Slovenia
is 3→3 (identical geometry); ROU/TUR/ESP/FRA were already "too few" in the 1,086 baseline. No
committed state ever had SVN>3 (the `pre-leg2b-893` tag has 1).

## Root cause (layered)

1. **PRIMARY — leg 2b's kept/auto criteria destroyed the admin-1 detail.** The provisional NE admin-1
   source (`new-game-project/assets/data_sources/provisional/ne_admin1_regions.json`) has **TUR=81,
   ESP=52, ROU=42, FRA=121, GBR=280** candidate features — full admin-1 detail. The 1,086/1,009
   datasets have only 5/6/3/19/19. Leg 2b's `K3 area ≥ 8 deg²` floor + "components with kept
   neighbours merge into the kept neighbour with the **longest shared border**"
   (`tools/regenerate_regions_v11.gd` header, `docs/b1-d16-leg2b.md` §2) collapsed every sub-8 deg²
   admin-1 unit into the single largest kept region, producing the giant **misnamed blobs**
   (Konya/Badajoz/Cluj/Rhône/Highland). That is exactly what makes Turkey/Spain/Romania/France look
   "mostly empty." **This predates the merge leg.**
2. **SECONDARY — leg 2d is merge-only by design**, so it cannot split blobs; it slightly *worsened*
   the under-count countries (ROU 4→3, ESP 7→6, FRA 21→19). Its guardrails made it structurally
   incapable of fixing the reported problems:
   - `MERGE_MAX_AREA_DEG2 := 60.0` — any target >60 deg² is rejected, so e.g. Paris (0.016 deg²,
     capital) can never be absorbed into the Rhône blob → the "uneven value density" the research
     targets survives.
   - `METRO_KEEP_CENTER_MIN := 2000000` — hooks show GBR-104 Westminster urban=8,567,000, GBR-241
     Birmingham 2.29M, GBR-235 Manchester 2.23M, FRA-83 Paris 9.9M → all protected from ever being
     merged away. The London "fix" only absorbed Camden into Westminster; the metro remains a
     **0.0054 deg² borough-scale speck** next to the Highland blob.
   - `SMALL_COUNTRY_REGION_FLOOR := 3` — Slovenia (3) is explicitly never reduced.
   - `TINY_REGION_AREA_DEG2 := 0.01` flags the boroughs as candidates, but the metro/capital/area-cap
     vetoes above keep them.
   - Leg 2d doc §5 admits: "**No split of legacy blobs**… This leg merges low-value/underweight
     regions; it does not split existing ones."
3. **Not a merge-direction bug, not primarily a tuning bug**: a **scope/parameter misapplication of
   the research over a defective base**. The merge direction is correct (candidates sort by score
   ascending, targets by score descending — lowest-value speck → highest-score neighbour,
   contiguous-only, keyhole-protected).

## Research application: half-applied, not misread

The research (`docs/research/region_granularity_research.md` §4(a)(2)-(3)) prescribes
**value-equalization** ("keep merging until every region… has a score within a tolerance band of the
country's median") **and** size normalization ("target region area ∝ country area / target count,
penalize extreme size variance" — the anti-blob AND anti-speck device). Leg 2d implemented only the
one-shot speck-merge half (0.60×median AND 0.50×target-area floors, one pass of threshold merges) and
explicitly deferred the size-normalization/blob-splitting half as a non-goal. It also interpreted
"metro boroughs merge into 1–3 Greater London metro regions" as "protected metros are never merged
away," which leaves borough-scale metros as protected specks when the base dataset's metro regions
were already borough-sized. So: research direction OK (no flat cap; count scales with size — RUS/USA
untouched, correct), but **misapplied in scope** — it was run as a post-pass over a defective base and
could not address the defect.

## UK status: not fixed

GBR=19: Camden→Westminster merged (0.0023+0.0031→0.0054 deg²), but Westminster (protected, 8.6M
urban), Manchester (2.23M), Birmingham (2.29M) remain borough-scale specks beside the 30.8 deg²
Highland blob; 10 overseas territories correctly tagged `exclave/overseas` + `logistics_penalty 0.35`.
There is **no "Greater London" region** despite the CHANGELOG claim. The dense borough cluster in the
screenshot is the pre-merge (1,086) state; the post-merge state still shows London/Birmingham/
Manchester specks.

## Correct fix direction (do NOT re-run leg 2d unchanged)

1. **Regenerate from the ~4,590-candidate NE admin-1 source with corrected kept criteria** — preserve
   admin-1 detail for TR/ES/RO/FRA/GBR instead of collapsing components into one longest-border
   target (drop/renormalize the `K3 area ≥ 8 deg²` floor + longest-shared-border collapse).
2. **Apply true value-equalization INCLUDING blob splitting / size normalization** (the deferred
   half): target region area ∝ country area / target count; penalize extreme size variance; **split
   blobs** so no single region dominates a country.
3. **Metro rule**: make London 1–3 coherent metro regions rather than protected borough specks —
   merge the borough-scale metro into coherent metros, not "protect and leave as speck."
4. Do **not** ship the 1,009 dataset as-is, and do **not** re-run leg 2d unchanged — it can only
   reduce counts further while the "mostly empty" countries stay broken. Stopgap (now applied): the
   working tree was stashed back to `84fb13c` (1,086) until the upstream fix lands.

## Recovery points

- `84fb13c` (HEAD, alpha.48): 1,086-region dataset — current clean baseline.
- `stash@{0}`: the superseded leg-2d merge-only work (1,009 dataset + `regenerate_regions_v11.gd`
  merge machinery + scoring) — recoverable via `git stash pop` if the merge/scoring code is useful
  as a starting point for the rework.
- Tag `pre-leg2b-893` (`72a1737`): the 893-region pre-leg-2b dataset (Slovenia=1) — a deeper
  recovery point if the leg-2b criteria themselves must be re-derived.