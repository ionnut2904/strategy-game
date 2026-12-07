# B1 — Region Merge Criteria Analysis (Decision D6)

**Date:** 2026-12-07 · **Status:** analysis report; **regeneration executed in alpha.41 — see §10**
**Tool:** `new-game-project/tools/analyze_region_merge.gd` (new, read-only headless SceneTree script)
**Raw evidence:** `b1_merge_analysis.log` (repo root; contains the full 201-country × 13-variant CSV)
**Decision context:** ROADMAP.md locked decision **D6** ("small" = interchangeable for *play*, not a raw
area threshold; region count decided **after** this report) and **Milestone B1** exit ("region report
reviewed"). Population (D7) and resource-endowment (D8) data are pending from the parallel research
task, so every criterion below is computable from **existing** data except two clearly-marked hooks.

---

## 1. Current provisional thresholds (verified in code, not design)

| Stage | Value | Source |
|---|---|---|
| SVG speck discard | **0.005 deg²** | `parse_svg_v2.js:223` (`AREA_THRESHOLD`). Note: the task brief said 0.2 deg²; the code actually discards < 0.005 deg² unless it is the country's only polygon. |
| Merge floor | **3.5 deg²** (true, cos-lat corrected) | `consolidate_subdivisions.gd:18` (`MIN_TRUE_AREA`) |
| Soft cap on merged blob | 12.0 deg² | `consolidate_subdivisions.gd:19` (`SOFT_MAX_MERGED_AREA`) |
| Per-country cap | 22 mergeable regions | `consolidate_subdivisions.gd:20` (`MAX_REGIONS_PER_COUNTRY`) — **not fully enforced**: 4 countries exceed it today (USA 26, RUS 25, CHN 23, IND 23) because unmergeable exceptions bypass the cap |
| Tiny-island attach | 0.85 deg², ≤ 8–14 deg distance | `consolidate_subdivisions.gd:21-22` |

D6 is explicit that these are rendering conveniences. This report re-derives counts under
gameplay-driven criteria instead.

## 2. Candidate criteria (all computable today except the two hooks)

A region is **kept** if any criterion fires; every other region is merged into a touching
neighbouring region. All variants include the K1 floor so no country can end with zero regions.

| # | Criterion | Rule | Play justification (defensibility / strategic distinctness) |
|---|---|---|---|
| K1 | **Country core** | region is the country's largest | Every country needs ≥ 1 playable interior; the core anchors capital defense, recruiting, and tax base. |
| K2 | **Capital anchor** | region contains the country's capital point | Closest *existing* proxy for D7's "distinct population center" — 174 capitals in `capital_cities.json`. A region holding the capital is never interchangeable: it is the population/economy node B1 will hang manpower and tax income on. |
| K3 | **Area floor** | true area ≥ A deg² (swept 1→12) | Not a design criterion by itself (D6), but until population data lands it is the only computable proxy for "has room to be a distinct place". Swept to show what a pure-area rule does. |
| K4 | **Compactness** | perimeter/√(4π·area) ≤ 3.0 **and** area ≥ 1.5 deg² | Compact shapes read as distinct territories on the globe/2D map and are defensible blobs; elongated slivers (max aspect ratio today: 171) are corridor-like and interchangeable. Measured compactness p50 = 1.72, p90 = 2.86 — most regions are compact, so this is a weak *reducer* but a good *protector*. |
| K5 | **Strategic hub** | borders ≥ 4 distinct same-country regions | A junction region is where internal fronts meet and where B3 fluid-frontline combat concentrates; removing it collapses the country's internal movement graph. |
| K6 | **Sole border contact** | the country's *only* region land-touching some declared neighbour country | Removing it would erase the country's entire land border with that neighbour — the border stops being attackable/defendable as a distinct place. (Interpretation note: subnational regions belong to a single parent country, so the task's "removing it would merge two countries' only overlap" maps to this sole-land-contact form.) 196 regions qualify today. |
| H1 | **Population hook (PENDING, D7)** | `assets/region_populations.json` present → keep region with population ≥ 250 000 | The real D6 criterion: no distinct population center ⇒ interchangeable. Hook file absent today; criterion self-disables. When the research task lands, drop the file in and re-run — no code change needed. |
| H2 | **Resource/terrain-site hook (PENDING, D8)** | `assets/region_features.json` present → keep region with ≥ 1 site | Real oil/coal/iron/industry sites make small regions strategically distinct regardless of area. Same self-disabling hook pattern. |

## 3. Method

`analyze_region_merge.gd` reads the four existing assets read-only (`world_regions.json`,
`world_regions_subnational.json`, `world_adjacency.json`, `capital_cities.json`), computes per-region
true area (cos-lat-corrected shoelace, same convention as `consolidate_subdivisions.gd`),
compactness, bounding-box elongation, same-country adjacency (0.02° polygon inflation, 0.06° fallback
for degenerate spikes), region↔country land contact (declared neighbours from
`world_adjacency.json`), and capital containment (point-in-polygon). Merge simulation: non-kept
regions are absorbed into touching kept regions; a non-kept connected component with **no** kept
neighbour survives as one merged region (you cannot merge across ocean — 28–50 such overseas/island
components exist depending on variant). Runtime: 4.0 s total (metrics 0.4 s, adjacency+contacts 3.6 s).

**Dataset shape (measured):** 938 regions / 201 countries, 0 countries without regions. True area:
min 0.00, p10 2.08, median 6.43, max 967.97 deg². 131 regions are still < 3.5 deg² (unmergeable
leftovers of the consolidation pipeline); 321 are multi-polygon; 138 have zero same-country
neighbours (isolated island/overseas components). Regions per country: min 1, median 2, max 26.
Capital containment: of 167 valid capital points, 155 fall inside a region polygon; **12 miss**
(coastal rounding) — recommend a nearest-region fallback when the dataset is next regenerated,
otherwise K2 under-protects by up to 12 regions.

## 4. Threshold / criteria sweep results

"Collapses" = countries whose region count falls from ≥ 4 today to ≤ 2 (loss of internal strategic
depth). Every variant carries the K1 floor. `auto` = overseas components that survived on their own.

| # | Criteria | Total | Min | Med | Max | =1 | =2 | <3 | auto | Collapses |
|---|---|---|---|---|---|---|---|---|---|---|
| V0 | keep all (baseline sanity) | **938** | 1 | 2 | 26 | 91 | 18 | 109 | 0 | 0 |
| V1 | K1 + area ≥ 1 | 932 | 1 | 2 | 26 | 92 | 17 | 109 | 19 | 0 |
| V2 | K1 + area ≥ 2 | 929 | 1 | 2 | 26 | 92 | 17 | 109 | 29 | 0 |
| V3 | K1 + area ≥ 3.5 (current threshold re-derived) | 909 | 1 | 2 | 26 | 99 | 14 | 113 | 34 | 1 |
| V4 | K1 + area ≥ 5 | 757 | 1 | 1 | 26 | 106 | 14 | 120 | 36 | 2 |
| V5 | K1 + area ≥ 8 | 498 | 1 | 1 | 26 | 145 | 14 | 159 | 44 | **35** |
| V6 | K1 + area ≥ 12 (soft cap) | 413 | 1 | 1 | 26 | 156 | 19 | 175 | 48 | **51** |
| V7 | K1 only (largest per country) | 251 | 1 | 1 | 9 | 179 | 13 | 192 | 50 | **68** |
| V8 | K1+K2 + area ≥ 3.5 | 915 | 1 | 2 | 26 | 95 | 17 | 112 | 34 | 1 |
| V9 | K1+K2 + compact ≤ 3.0 & ≥ 1.5 deg² | 901 | 1 | 2 | 25 | 93 | 16 | 109 | 33 | 0 |
| V10 | K1+K2+K3(3.5)+K5(≥4)+K6 | **922** | 1 | 2 | 26 | 94 | 17 | 111 | 27 | 0 |
| V11 | K1+K2+K3(5)+K5(≥4)+K6 | **854** | 1 | 2 | 26 | 96 | 19 | 115 | 28 | **0** |
| V12 | K1+K2+K3(8)+K5(≥4)+K6 | **741** | 1 | 2 | 26 | 100 | 25 | 125 | 31 | 7 |

Why each rule fired (regions kept by first matching rule):

| Variant | K1 largest | K2 capital | K3 area | K5 hub | K6 sole-border | auto | = total |
|---|---|---|---|---|---|---|---|
| V10 | 201 | 76 | 604 | 4 | 10 | 27 | 922 |
| V11 | 201 | 76 | 467 | 56 | 26 | 28 | 854 |
| V12 | 201 | 76 | 238 | 140 | 55 | 31 | 741 |

Note how the gameplay criteria do real work as the area floor rises: at V12, 140 hub regions and 55
sole-border regions that an area-only rule would have dissolved are rescued by K5/K6.

## 5. Collapse analysis

- **Pure area rules collapse mid-size countries.** V5 (area ≥ 8): COL 16→2, NGA 14→1, PER 14→2,
  TZA 13→1, TUR 11→1, AFG/KEN/MAR/MDG/SOM 9–10→1 (35 collapses). V6: 51. V7 (largest only): 68 —
  every multi-region country loses its interior. This is exactly the D6 failure mode: area alone
  calls administratively real places "interchangeable".
- **V12 (area ≥ 8 + gameplay protections) still collapses 7:** SWE 6→1, COG 5→2, TKM 5→2,
  VNM 5→2, YEM 5→2, FIN 4→2, POL 4→2. Sweden's regions are elongated N–S macro-regions that fail
  the ≥ 8 deg² floor and the hub test — SWE→1 is a clear playability regression.
- **V11 (area ≥ 5 + protections): zero collapses** of ≥ 4-region countries. Borderline drops are six
  3-region countries: GUY 3→2, KHM 3→2, SEN 3→2, UGA 3→2, URY 3→2, **SYR 3→1** (flag for review —
  likely one of the 12 capital-containment misses or a sub-5 deg² capital region).
- V10 (area ≥ 3.5 + protections) is nearly a no-op: 922 vs 938 — the current dataset is already
  close to the area ≥ 3.5 fixed point (only 131 regions are below 3.5 deg², and most of those are
  either a country's largest or isolated components). Re-deriving the *current* threshold removes
  just 29 regions (V3 = 909).

## 6. Current 938 vs candidates

Country-count distribution (number of countries in each bucket):

| Bucket | Current | V10 | V11 | V12 |
|---|---|---|---|---|
| ≤ 2 regions | 109 | 111 | 115 | 125 |
| 3–4 | 21 | 20 | 23 | 23 |
| 5–7 | 26 | 26 | 29 | 25 |
| 8–12 | 22 | 21 | 16 | 15 |
| 13+ | 22 | 22 | 17 | 12 |

Large countries keep their internal structure under V11: USA 26→26, RUS 25→25, CHN 23→23,
IND 23→21, BRA 22→22, ARG 21→20, IDN 21→17, MEX 21→16, KAZ 14→14, PER 14→14, TUR 11→11.
Mid-size trims are the intended effect: ESP 7→4, GBR 7→6, IRQ 6→4, SWE 6→4, ZWE 6→4, ITA 6→4.
The 84 regions V11 removes are exactly the D6 profile: not the country's core, no capital, not a
junction, not a sole border, and < 5 deg² — i.e. interchangeable-for-play candidates by every
proxy available today.

## 7. Rendering-performance implications (120 ms stall budget)

From RENDER_PROFILE.md (alpha.34 fix status) and the code:

- Both subnational layers already **stream across frames** at 24 regions/frame
  (`SUBNATIONAL_BUILD_CHUNK = 24`, `vector_map_2d.gd:24`; `SUBNATIONAL_SCALED_CHUNK = 24`,
  `map_2d.gd:86`). Measured at 938 regions: vector build 433 ms total → 40 chunks × ~11 ms
  (max 41 ms); pixel build 942 ms → 40 chunks × ~24 ms (max 80 ms).
- **The 120 ms guardrail bounds per-frame chunk cost, which is set by chunk size, not total
  region count** — any candidate count (251…938) keeps max chunk ≈ 41/80 ms < 120 ms. Reducing
  count shortens the *streaming window* linearly: at 854 regions → 36 chunks, ≈ 390 ms vector /
  ≈ 850 ms pixel total (≈ 0.46 and ≈ 1.0 ms per region measured at 938). The ~1 s post-trigger
  window during which subdivision picks degrade gracefully shrinks ~9%.
- Other costs linear in region count, all currently sub-perceptual: C08 building-cache rebuild
  2.3–2.7 ms @ 938 (→ ≈ 2.1–2.5 ms @ 854); parent-less pick fallback scans
  (`get_subnational_region_at_pixel` iterates all regions); Label3D facility labels (one per
  region with facilities); and going forward, B1 per-region population/economy ticks and B5 AI
  region iteration scale with the same count.
- **Honest caveat:** the dominant stalls are country-driven, not region-driven (incremental globe
  rebuild ≈ 139 ms; `build_vector_geometry` 0.39–0.57 s for 201 countries). Region count is a
  secondary, linear lever — so per D6 the merge decision should be made on gameplay grounds, with
  render headroom as a side benefit, not the other way round.

## 8. Recommendation

1. **Adopt the V11 criteria set** — K1 largest + K2 capital + K3 area ≥ 5 deg² + K5 hub ≥ 4 +
   K6 sole-border — as the B1 merge rule: **854 regions** today (−9.0% vs 938), zero collapses of
   ≥ 4-region countries, large countries' structure preserved, and every removed region fails all
   five gameplay tests. V10 (922) is the conservative fallback if the human prefers minimal change;
   V12 (741) is rejected for the SWE 6→1 class of regressions.
2. **Do not regenerate the dataset yet.** Per B1, the count is decided after this report *and* the
   D7/D8 data lands. When `region_populations.json` / `region_features.json` arrive, drop them into
   `assets/` and re-run the same script — the hooks fire automatically (keep if population ≥ 250 k
   or ≥ 1 site), and borderline sub-5 deg² regions with real population centers or resource sites
   will survive. Expect the final count to land roughly in the 750–900 band.
3. **Review items before any regeneration:** SYR 3→1 under V11; the 12 capital-containment misses
   (add a nearest-region fallback); the 131 sub-3.5 deg² leftovers and 4 countries over the 22
   region cap (dataset-hygiene, independent of criteria).
4. Process note: AGENTS.md §6 asks for a CHANGELOG entry per change — deliberately skipped here
   because this task forbids modifying existing files; the lead should add the entry when this
   analysis is accepted.

## 9. Reproduce

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
& $g --headless --log-file b1_merge_analysis.log --path new-game-project -s res://tools/analyze_region_merge.gd
# From repo root E:\Projects\idk-demo. Read-only; exit 0 in ~4 s.
# Grep the log: 'MERGE|VARIANT' (totals), 'MERGE|COLLAPSE_ROW' (collapses), 'MERGE|CSV|' (per-country table).
```

---

## 10. Hook re-run and regeneration (2026-12-07, alpha.41)

The pending D7/D8 hook files were generated by `generate_world_stats.py` and the read-only analysis
was re-run. The tool now has an additional `V11c_geo_a5_center` variant and a nearest-region
capital fallback.

### Hook state and comparable numbers

- `region_populations.json`: present for all 938 original regions.
- `region_features.json`: present; `sites` = 0 everywhere (H2 inert by design), `urban_center_pop`
  parsed for all regions.
- Capitals: **167 contained, 0 missed, 12 nearest-region fallbacks** — the "12 capital-containment
  misses" review item is resolved.
- The original V11 = **854** figure remains the no-hook baseline from the first report. With the
  hooks active, the same `V11_geo_a5` column now includes literal H1 and reports **928**; this is
  why both numbers appear below.

| Variant | Regions | Notes |
|---|---:|---|
| V11 (no hooks, original report) | 854 | baseline, zero collapses |
| V11 + literal H1 (pop ≥250k) | 928 | restores 73 of the 84 merges; nearly cancels V11 |
| **V11c + H1c (pop ≥250k AND urban center ≥250k)** | **893** | adopted; zero collapses; SYR stays 3 |

V11c reasons: largest 201, capital 78, area 466, hub 56, sole-border 25,
population-center 47 (site 0), auto-kept components 20. Per-country outcomes include USA 26,
RUS 25, CHN 23, IND 23, BRA 22, SYR 3, DEU 4, GBR 6, SWE 4. The four countries over the
provisional 22-region cap are reported and accepted as a D6 rendering convenience, not a design
rule.

### Regeneration

`tools/regenerate_regions_v11.gd` (dry-run by default; `WRITE=1`) applied V11c to the 938 regions:

- kept 873 + 20 no-kept components = **893 regions**, matching the analysis variant exactly;
- merge rule: component → kept neighbour with the longest shared border (tie: lowest code);
- no-kept components survive as one region (largest member keeps its id/name);
- geometry dissolved with `Geometry2D.merge_polygons` in scaled space;
- `assets/region_id_map.json` maps all 938 old ids to their 893 targets (save migration).
- GEO and ISL are the only 2→1 countries; SYR stays 3; no ≥4-region country collapsed.

**Artifacts:** `assets/world_regions_subnational.json` (893), `assets/region_id_map.json`,
`world_stats.json`/hooks regenerated against the final 893-region set.

Reproduce:

```powershell
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
# 1) hook re-run (read-only)
& $g --headless --log-file b1_merge_analysis_hooks.log --path new-game-project -s res://tools/analyze_region_merge.gd
# 2) dry-run regeneration, review, then write
& $g --headless --log-file b1_region_regen_dryrun.log --path new-game-project -s res://tools/regenerate_regions_v11.gd
$env:WRITE='1'; $env:EXPECTED='893'
& $g --headless --log-file b1_region_regen_write.log --path new-game-project -s res://tools/regenerate_regions_v11.gd
# 3) final data asset against the new regions
cd new-game-project; python generate_world_stats.py
```
