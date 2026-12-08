# D16 Leg 2a — keyhole holes, KAS override, hooks and criteria analysis

**Date:** 2026-12-08 · **Status:** analysis complete; **Checkpoint 2 pending (human approves the
criteria variant + final region count)** · **No authoritative asset was written in this leg**:
`assets/world_regions_subnational.json` is still the 893-region dataset and the smoke test still
loads it.

**Inputs:** [D16 leg-1 survey](b1-d16-leg1-survey.md), [ROADMAP](../ROADMAP.md) D16 + Checkpoint 1,
[data sourcing §4B/§10](b1-data-sourcing.md), [region merge analysis](b1-region-merge-analysis.md).
**Artifacts:** [parse_ne_admin1.py](../new-game-project/parse_ne_admin1.py),
[diag_ne_admin1_keyhole.gd](../new-game-project/tools/diag_ne_admin1_keyhole.gd),
[analyze_region_merge.gd](../new-game-project/tools/analyze_region_merge.gd),
[generate_world_stats.py](../new-game-project/generate_world_stats.py).
**Provisional data (gitignored):** `new-game-project/assets/data_sources/provisional/` —
`ne_admin1_regions.json` (keyhole, 4,590 regions), `ne_admin1_keyhole_report.json` (probe sidecar),
`hooks_candidate/` (world_stats, coverage, region hooks), `_scratch_keyhole_all.json` (diagnostic
keyhole-every-hole variant).

**Leg 2a-bis addendum (2026-12-08):** the per-country city-quota sweep requested at the
Checkpoint 2 interim review is in [b1-d16-leg2a-quota.md](b1-d16-leg2a-quota.md). Its
recommendation (N=3 at A8 → 1,086, with the band-compliant A12/N=2 → 881 fallback) supersedes
§4.4/§5 for the final Checkpoint 2 decision; the numbers below remain the leg-2a 884-variant
evidence base.

---

## 0. Bottom line for Checkpoint 2

1. **Keyhole holes work.** 110 mapped inner rings: **44 keyholed** (≥ 0.01 deg²) across 41 features,
   **66 sub-pixel holes dropped** into the host fill (55 features, 3 overlap), **0 bridge
   failures**, 0 area-conservation failures, 0 hole-point exclusion failures. The Godot probe over
   the keyhole output: 8,510 rings, **21 direct triangulation failures (0.25%)** — exactly the leg-1
   baseline list (20 tiny islands + DNK Sermersooq), **0 keyhole-ring failures**, and **44/44
   keyholed enclaves excluded in both the lon/lat and the 2D pixel path**. The two known bridge
   failures are repaired: **BEL-4 Flemish Brabant** in the default output, **MOZ-4 Niassa** proven
   with the diagnostic keyhole-every-hole run (its holes are 0.0065/0.0097 deg², below the locked
   0.01 threshold, so they are dropped by policy in the default output).
2. **KAS is named "Siachen Glacier"** (parser override constant); all other names are NE's.
3. **Hooks generated for the candidate set** (scratch dir, authoritative hooks untouched): 4,590
   regions, 4,571 with positive population; 7,332 cities → 7,312 contained, 19 nearest-fallback,
   1 unassigned; **1,021 regions pass H1c at 250k**, 619 at 500k, 346 at 1M, 227 at 1.5M, 181 at 2M.
4. **Criteria: the literal V11 set does not transfer.** With K5 = “≥ 4 same-country neighbours”
   (tuned on 938 macro-regions) the candidate set stays at **3,755 regions** (A5/H1c250k) because
   **2,493 regions are “hubs”** at admin-1 granularity. Raising K5 alone produces a false optimum
   (Malta 68→67 regions while France 121→8) — rejected.
5. **Recommended variant (band-compliant):** **K1 largest + K2 capital + K3 area ≥ 8 deg² + K6
   sole land border + H1c ≥ 1,500,000, K5 disabled, isolated speck (< 0.01 deg²) absorption into the
   country's largest region → 884 regions.** Distribution: 31 countries at 1 region (vs 93 today),
   67 at 2, 49 at 3–4, 31 at 5–7, 12 at 8–12, 11 at 13+; max 48 (USA), 3 countries over 22
   (USA 48, RUS 39, CHN 31). **EXPECTED gate for leg 2b: 884.**
6. **What this costs:** K5 is removed, the H1c threshold moves from 250k to 1.5M, and a new
   isolated-speck absorb rule is required in the regeneration tool (leg 2b). The
   **policy-faithful alternative** (keep the D16 wording, H1c ≥ 250k) lands at **1,449 regions**
   (A8) or **1,526** (A5) — 60–70% above the 750–900 band. The band and “every 250k city is its
   own region” cannot both hold: there are 1,021 admin-1 units with a ≥250k urban centre.
   **Checkpoint 2 must approve the trade-off**, not just the count.

---

## 1. Scope and what changed

| File | Change | Default behaviour |
|---|---|---|
| `parse_ne_admin1.py` | `--hole-mode keyhole` implemented (now the default; `drop` kept for leg-1 comparison), `--hole-min-area` diagnostic override, `--hole-report` probe sidecar, keyhole constants, visibility-tested bridge search, KAS name override, updated `--check` expectations | `python parse_ne_admin1.py --check` validates the keyhole output |
| `tools/diag_ne_admin1_keyhole.gd` | **new** read-only headless probe: direct lon/lat triangulation, pixel-path triangulation, hole-point exclusion, bridge-slit presence, baseline comparison | new tool, no game wiring |
| `generate_world_stats.py` | optional `--out-dir` (default `assets/` unchanged) so candidate hooks can be written to a scratch dir; `--regions`/`--countries` already existed | `python generate_world_stats.py` still writes the authoritative hooks |
| `tools/analyze_region_merge.gd` | optional `--regions/--countries/--adjacency/--capitals/--populations/--features/--out`, generalized `--area-floors`, `--h1c-thresholds`, `--hub-mins` (negative = K5 off), `--isolated-sliver-floor`/`--isolated-keep-center`; dynamic CSV header | no arguments = the alpha.41 V0–V12 variant list and default paths (numbers reflect the loaded dataset) |

No game code (`scenes/`, `state/`, `ui/`, `utils/`) and no authoritative asset was modified. The
leg-1 work was committed by the human as `7a2f5f1` (alpha.42); this leg's edits sit unstaged on top.

---

## 2. Keyhole implementation and probe

### 2.1 Parser policy (Checkpoint 1)

- **Threshold:** `HOLE_MIN_TRUE_AREA_DEG2 = 0.01` (true/cos-lat area). Holes ≥ threshold become a
  zero-width keyhole slit; holes below it are **dropped into the host fill** (documented fallback,
  §2.4). The parser still writes exactly one ring per source polygon, so the schema is unchanged.
- **Ring orientation:** a hole is reversed when it has the same winding as its outer ring, so the
  keyhole ring is a simple polygon in either NE winding (all 110 holes were already opposite-wound
  in this snapshot; the guard is for future data).
- **Bridge search:** for each hole (largest first), the classic max-longitude hole vertex is the
  first pin; candidate ring vertices are tried nearest-first and accepted only if the bridge segment
  crosses **no** ring edge, **no** hole edge and **no** not-yet-spliced hole edge (orientation
  predicates, `BRIDGE_EPS = 1e-12`). If the cheap pin set fails, a second phase tries more pins.
  This is what repairs the two leg-1 failures; the old nearest-point bridge crossed the hole’s own
  boundary.
- **Self-checks in the parser:** keyhole area must equal outer − Σ keyholed holes
  (`KEYHOLE_AREA_TOLERANCE = 1e-6`, relative), and a representative point of every keyholed hole
  must be outside the keyhole ring. Both are hard `--check` failures.
- **KAS override:** `NAME_OVERRIDES = {"KAS": "Siachen Glacier"}`; `KAS-1` is named
  **"Siachen Glacier"** (NE admin-1 called it “Kashmir”), geometry/centre unchanged.
- **`--check` expectations (snapshot gate):** regions 4,590; holes 110; hole features 93;
  keyholed 44; keyhole features 41; sub-pixel 66; bridge failures 0. A NE snapshot update that
  changes these numbers fails `--check` until the constants are deliberately updated.

### 2.2 Results

```text
NEADMIN1|SCALE|10m|features=4596|regions=4590|polygons=8510|rings=8510|hole_mode=keyhole|hole_min=0.0100
NEADMIN1|HOLES|holes=110|hole_features=93|keyholed=44|keyhole_features=41|subpixel_dropped=66|dropped=66|bridge_failures=0
NEADMIN1|KEYHOLE|area_checks_failed=0|hole_exclusion_failed=0|name_overrides=1
NEADMIN1|CHECK|OK|regions=4590|projects=201/201
```

Keyholed holes (44) by host: the significant enclaves are all covered — KAZ-3 Kyzylorda (0.5245),
RUS-36 Krasnodar Krai (0.6454), MNG-18 Töv (0.3223), MNG-15 Selenge (0.2930), AUS-7 New South Wales
(0.1899), UKR-13 Kyiv (0.1324), PAN-8 Darién (0.1076), DEU-15 Brandenburg (0.0717), HUN-18
Hajdú-Bihar (0.0609), plus 32 more (ETH-6 Oromia has 4, all others one). Full `NEADMIN1|KEYHOLED_HOLE`
rows are in `d16_leg2a_parser_check.txt` (repo root).

**Bridge repairs.**

| Case | Leg-1 symptom | This run | Evidence |
|---|---|---|---|
| BEL-4 Flemish Brabant (hole 0.0133 deg²) | nearest-point bridge self-intersects | keyholed in the **default** output; ring 158 → 184 points | probe `KNOWN_CASE BEL-4`: tri OK, coverage 1.000000, slit verified |
| MOZ-4 Niassa (holes 0.0065 / 0.0097 deg²) | nearest-point bridge self-intersects | **below the locked 0.01 threshold**, so dropped by policy in the default output; the diagnostic `--hole-min-area 0` run keyholes both, ring 593 → 624 points | probe `KNOWN_CASE MOZ-4`: tri OK, coverage 1.000000, 2 slits verified |

The diagnostic keyhole-every-hole run (`--hole-min-area 0`) keyholes **110/110 holes across 93
features with 0 bridge failures**, 0 area/exclusion failures — i.e. the bridge search is not
special-cased to those two units; it is the general algorithm.

### 2.3 Godot triangulation probe

`tools/diag_ne_admin1_keyhole.gd` (read-only, no autoloads). It reads the provisional JSON plus the
parser’s hole-report sidecar and mirrors the real 2D-plan pixel path (`to_pixel` → `clean_polygon`
0.001° → `clean_pixel_polygon` 0.2 px → `simplify_polyline` 0.15 px → triangulate, with the game’s
0.5 px skip). Reports: `d16_leg2a_keyhole_probe.txt`, `d16_leg2a_keyhole_all_probe.txt`,
`d16_leg2a_baseline_probe.txt` (repo root).

| Run | Rings | Direct triangulation | Coverage < 0.995 | Pixel path probed | Pixel empty/failed | Holes |
|---|---:|---:|---:|---:|---:|---|
| **Keyhole output (default)** | 8,510 | **21 fail (0.25%)** | 0 | 7,866 | 126 (1.6%) | 44/44 keyholed excluded lon/lat **and** pixel; 66/66 sub-pixel filled; 44/44 slits present; 0 keyhole-ring failures |
| Keyhole-all (diagnostic) | 8,510 | 21 fail (0.25%) | 0 | 7,866 | 126 (1.6%) | 110/110 keyholed excluded lon/lat; **108/110** excluded in the pixel path; 110/110 slits; 0 keyhole-ring failures |
| Authoritative 893 baseline | 2,464 | 18 fail (0.73%) | 0 | 2,457 | 57 (2.3%) | no holes in the schema |

- The 21 direct failures are the same leg-1 list: 20 islands < 0.002 deg² plus **DNK-8 Sermersooq**
  (4,534 points, 107.8 deg²). No keyhole host is among them.
- The two keyhole-all pixel-path misses are exactly the survey’s sub-pixel cases: **GBR-22 BMU
  Saint George’s** (0.000063 deg²) and **ITA-65 Rome/Vatican** (0.000001 deg²). Their slits are
  smaller than the 0.2 px cleanup, so the pixel path fills them; in the default policy they are in
  the dropped set anyway, so there is no inconsistency.
- The 126 pixel-path failures are unrelated to keyholes: none of the 41 keyholed hosts appears in
  the pixel-failure list. They are the same class as the baseline’s 57 (large/self-touching source
  rings); the game’s `offset_polygon` fallback is the existing safety net. Pixel-path coverage is a
  leg-2b `render_profile`/`TRIANGULATION_FAILED` concern, not a keyhole regression.

### 2.4 Sub-pixel fallback rule (documented)

Holes < 0.01 deg² are **dropped** (the host ring keeps its fill). Rationale: at 8192×4096 a
0.01 deg² hole is ≈2.3 px across; the 2D-plan cleanup removes vertices closer than 0.2 px and
simplifies at 0.15 px, so a slit for a smaller hole is erased and the keyhole would become a
filled ring anyway. Dropping is deterministic, keeps the schema one-ring-per-polygon, and avoids
sub-pixel slit artefacts. Picking caveat: with the hole dropped, the host polygon still contains
the enclave, so `map_2d.get_subnational_region_at_pixel`’s first-match scan can return the host
inside the enclave (the leg-1 caveat). This is invisible at render scale, and the enclave units in
question are all sub-pixel; leg 2b can add an explicit priority if desired (no game-code change was
allowed in this leg).

**Exact sub-pixel fallback list (66 holes, 55 features; area in deg²):**

| Host region | Name | Dropped holes (deg²) |
|---|---|---|
| ARM-4 | Tavush | 0.002165, 0.000593 |
| AZE-3 | Gadabay | 0.002847 |
| AZE-6 | Goranboy | 0.000363 |
| AZE-13 | Yevlakh | 0.004150, 0.003077 |
| AZE-14 | Baku | 0.003245 |
| AZE-52 | Sheki | 0.003062 |
| AZE-62 | Khojali | 0.001848 |
| BWA-4 | Central | 0.004443, 0.002820 |
| BWA-7 | South-East | 0.001590 |
| BWA-9 | North-East | 0.007309 |
| CHE-20 | Vaud | 0.001387, 0.000510 |
| CHE-22 | Bern | 0.000053 |
| EGY-22 | Qena | 0.000997 |
| ESP-10 | Burgos | 0.001176 |
| ESP-29 | León | 0.001306 |
| ESP-50 | Biscay | 0.000813 |
| ESP-52 | Zaragoza | 0.001519, 0.000716 |
| ETH-6 | Oromia | 0.003728 |
| FRA-38 | Drôme | 0.009293 |
| FRA-84 | Pas-de-Calais | 0.001355 |
| FRA-86 | Pyrenees-Atlantics | 0.001734, 0.001728 |
| FRA-87 | Pyrénées-Orientales | 0.001064 |
| GBR-22 | Saint George (BMU) | 0.000063 |
| GBR-78 | Leicestershire | 0.005266 |
| GBR-83 | Derbyshire | 0.006147 |
| GBR-194 | Nottinghamshire | 0.006601 |
| HUN-6 | Zala | 0.008857 |
| HUN-12 | Tolna | 0.009736 |
| IND-8 | Andhra Pradesh | 0.003017 |
| ITA-9 | Rimini | 0.001252 |
| ITA-33 | Potenza | 0.000953 |
| ITA-42 | Avellino | 0.000975 |
| ITA-53 | Palermo | 0.002079 |
| ITA-60 | Agrigento | 0.000661 |
| ITA-65 | Rome (Vatican) | 0.000001 |
| ITA-71 | Pesaro and Urbino | 0.000887 |
| KGZ-2 | Chuy | 0.009018 |
| KGZ-5 | Batken | 0.009651, 0.004710 |
| LVA-4 | Rēzekne | 0.002983 |
| LVA-10 | Daugavpils | 0.007707 |
| MOZ-4 | Niassa | 0.009682, 0.006514 |
| MYS-10 | Selangor | 0.004236 |
| OMN-7 | Musandam | 0.000590 |
| PHL-41 | Pampanga | 0.005713 |
| PHL-42 | Benguet | 0.005442 |
| RUS-24 | Vologda | 0.001225, 0.001195 |
| RUS-29 | Moscow | 0.005367, 0.004383 |
| RUS-37 | Republic of Mordovia | 0.001567 |
| RUS-56 | Orenburg | 0.001630 |
| RUS-59 | Republic of Tatarstan | 0.000956 |
| RUS-63 | Tyumen | 0.001263, 0.000583 |
| SYR-11 | Rif Dimashq | 0.009391 |
| TTO-13 | Tunapuna-Piarco Regional Corporation | 0.000815 |
| TWN-13 | Chiayi | 0.006230 |
| UZB-10 | Namangan | 0.002464 |

---

## 3. Hook generation for the candidate set

`generate_world_stats.py` gained `--out-dir` (default `assets/` unchanged). The committed
`natural_earth_cities.csv` is used, so no network is needed; the city-seeded + area-share residual
logic is unchanged.

```powershell
cd new-game-project
python generate_world_stats.py --regions assets/data_sources/provisional/ne_admin1_regions.json `
  --out-dir assets/data_sources/provisional/hooks_candidate
# → STATS|countries=201|regions=4590 ... COVERAGE|PASS
```

### 3.1 Region population distribution (area-share + city seed)

| Metric | Value |
|---|---:|
| Regions | 4,590 |
| Positive population | 4,571 (19 zero: ATA-1/2, KAS-1, PLW ×14, TWN-2) |
| p10 / p25 / p50 / p75 / p90 / p99 | 4,363 / 44,391 / **349,208** / 1,113,324 / 2,915,251 / 30,172,975 |
| Max | 192,727,860 (CHN-11 Xinjiang) |
| Mean | 1,775,886 |

Top regions are area-share artefacts, not settlements: Xinjiang 192.7M, Maharashtra 159.3M,
Rajasthan 143.5M, Inner Mongolia 134.3M, Tibet 127.2M, Uttar Pradesh 115.7M. This is the documented
Option-B caveat and is unchanged by D16; the H1c hook exists precisely because population alone is
not a population-centre signal. Smallest positive regions are islands/outposts (AUS-13 = 1,
NZL-9 = 4, USA-13 = 5).

### 3.2 Urban-centre coverage and H1c

| Threshold | Regions with population ≥ T | Regions with urban centre ≥ T | **H1c (both)** |
|---:|---:|---:|---:|
| 0 | 4,590 | 4,590 | 4,590 |
| 10k | 3,862 | 2,615 | 2,615 |
| 25k | 3,606 | 2,375 | 2,375 |
| 50k | 3,399 | 2,057 | 2,057 |
| 100k | 3,149 | 1,662 | 1,662 |
| 150k | 2,929 | 1,386 | 1,386 |
| 200k | 2,765 | 1,178 | 1,178 |
| **250k** | 2,596 | **1,021** | **1,021** |
| 300k | 2,443 | 907 | 907 |
| 400k | 2,159 | 720 | 720 |
| 500k | 1,937 | 619 | 619 |
| 750k | 1,523 | 465 | 465 |
| 1M | 1,246 | 346 | 346 |
| 1.5M | 859 | 227 | 227 |
| 2M | 671 | 181 | 181 |
| 5M | 265 | 52 | 52 |

- **1,811 regions have no assigned city**; 2,779 have at least one.
- City assignment: 7,332 cities → **7,312 contained**, 19 nearest-within-1° fallback,
  **1 unassigned**. Urban-centre coverage is not a data gap.
- Three countries trip the “city population exceeded country total” scaling: ATA (×0.0000),
  PLW (×0.9722), TWN (×0.9215); PLW (14) and TWN (2) also account for 16 of the 19 zero-population
  regions. These are pre-existing city-table artefacts, not D16 regressions; flag for the leg-2b
  coverage review.
- The H1c threshold is the binding knob: **every region with an urban centre ≥ 250k also clears the
  population condition**, so H1c counts equal the urban-centre counts in the table above.

---

## 4. Criteria analysis

### 4.1 Candidate dataset shape (before merging)

| Metric | Candidate (4,590) | Current 893 dataset |
|---|---:|---:|
| Regions | 4,590 | 893 |
| Median true area | 0.27 deg² | 6.43 deg² |
| Regions < 3.5 deg² | 4,009 | 131 |
| Multi-polygon regions | 648 | 321 |
| Same-country neighbours p50 / p75 / p90 / max | **4 / 6 / 8 / 51** | (macro-regions, few) |
| Regions with **zero** same-country neighbours | **253** (62 countries) | 138 |
| Countries over 22 source regions | 53 | 4 |
| Capitals contained / nearest fallback | 167 / 5 | 167 / 12 (alpha.41) |
| Sole-land-border regions | 107 | 196 |

The isolated-feature list is the structural surprise: 253 admin-1 features have no same-country
neighbour at all (islands/outposts). A non-kept component with no kept neighbour survives as one
merged region, so those islands put a **hard floor of ≈250 regions** under any criteria-only count.
By country: FRA 21, GBR 21, NZL 20, USA 18, MDV 17, BHS 13, PHL 11, AUS 9, SLB 8, IDN 6, NLD 6,
VUT 6, CPV 5, ESP 5, FIN 5, FSM 4, PLW 5, TON 5, … (full `MERGE|ISOLATED_DETAIL` row in the grid log).

### 4.2 Literal V11 structural set (K5 ≥ 4): does not transfer

Sweep: `K1 + K2 + K3(A) + K5(≥4) + K6 + H1c(T)` over the candidate set, no absorption. All counts
are far above the band:

| Variant | Regions | Kept by hub (K5) | auto components | Collapses* |
|---|---:|---:|---:|---:|
| A3.5, H1c 250k | 3,779 | 2,427 | 233 | 4 |
| A5, H1c 250k | 3,755 | 2,493 | 233 | 4 |
| A8, H1c 250k | 3,724 | 2,574 | 235 | 5 |
| A12, H1c 250k | 3,707 | 2,632 | 235 | 5 |
| A5, H1c off | 3,521 | 2,493 | 245 | 6 |

\* the tool’s legacy collapse metric: countries with ≥ 4 **source** regions ending at ≤ 2.

Why: 2,911 of 4,590 regions have ≥ 4 same-country neighbours. K5 was calibrated on 938
macro-regions where a 4-neighbour junction was rare; at admin-1 granularity it is the norm, so K5
keeps two-thirds of the source and the area/population criteria barely matter. Raising the hub
threshold “fixes” the count but creates a perverse selection: at A12/H12/H1c off (827–881 with
island absorption) **MLT 68→67, SVN 193→42, GBR 280→46 while FRA 121→8, ITA 110→3, TUR 81→3,
POL 16→1** — dense small-unit countries survive and large countries dissolve. Rejected.

### 4.3 K5 disabled + area floor + generalized H1c

Dropping K5 restores a coherent per-country profile (the tool accepts `--hub-mins=-1` = K5 off).
With the isolated-speck floor (S = 0.01 deg²) the main family is:

| Variant | Regions | Median | Max | ≤ 2 regions | H1c kept | auto |
|---|---:|---:|---:|---:|---:|---:|
| A5, H1c 250k | **1,526** | 4 | 77 | 69 | 612 | 125 |
| A8, H1c 250k | **1,449** | 4 | 74 | 70 | 667 | 127 |
| A5, H1c 1.5M | 1,004 | 3 | 52 | 95 | 73 | 142 |
| A8, H1c 1.5M | **884** | 3 | 48 | 98 | 85 | 144 |
| A8, H1c 2M | 861 | 2 | 48 | 101 | 62 | 144 |
| A5, H1c off | 933 | 2 | 50 | 102 | 0 | 144 |
| A8, H1c off | 802 | 2 | 46 | 108 | 0 | 147 |
| A12, H1c off | 716 | 2 | 33 | 110 | 0 | 147 |
| A8, H1c 1.5M, S = 0.1 | 829 | 2 | 45 | 103 | 85 | 89 |
| A8, H1c 1.5M, **no absorption** | 998 | 3 | 60 | 91 | 85 | 258 |

**Threshold sensitivity.**

- **H1c threshold:** the dominant driver of *city-region* count. 250k → 1,021 candidate regions;
  500k → 619; 1M → 346; 1.5M → 227; 2M → 181. Each step of the threshold moves the total by
  roughly 100–500 regions at A5–A8.
- **Area floor (K3):** A5 → 384 kept, A8 → 243, A12 → 151 (plus overlaps with K1/K2). It favours
  large-country provinces; lowering it to 5 raises the count by ~100 and gives mid-size countries
  more depth, but H1c 1.5M + A5 is already 1,004 (above band).
- **Isolated-speck floor:** 253 isolated features; absorbing those below S gives 114 (0.01 deg²),
  153 (0.05), 169 (0.1), 188 (0.25), 198 (0.5), 207 (1.0). 0.01 deg² ≈ 100 km² is the conservative
  choice and matches the old parser’s 0.005 deg² speck-discard convention. Do **not** use 0.5–1.0:
  it absorbs real islands (e.g. Crete is ≈0.83 deg²), which is a different policy.
- **K5:** at ≥ 4 it keeps 2,911 regions; ≥ 6 keeps 1,409; ≥ 8 keeps 604; ≥ 10 keeps 306; ≥ 12 keeps
  ~206. Its selection is anti-correlated with country size/area, so it is not a usable knob.

### 4.4 Recommended variant for Checkpoint 2

**Criteria:** `K1 largest` + `K2 capital` + `K3 area ≥ 8 deg²` + `K6 sole land border` +
`H1c ≥ 1,500,000 (population AND urban centre)` + **K5 disabled** + **isolated-speck absorb
(< 0.01 deg², no urban centre ≥ 250k, not a capital, not a sole border → country’s largest region)**.

**Result: 884 regions** (variant run `D16_A8_Hoff_H1c1500000`, S = 0.01). Kept by first rule:
largest 201, capital 160, area 243, sole border 51, H1c 85; auto-kept components 144; total 884.

Country distribution vs the authoritative 893:

| Bucket | Current 893 | Candidate 884 |
|---|---:|---:|
| 1 region | 93 | 31 |
| 2 regions | 21 | 67 |
| 3–4 | 19 | 49 |
| 5–7 | 30 | 31 |
| 8–12 | 19 | 12 |
| 13+ | 19 | 11 |
| Max | 26 | **48** |
| Countries over 22 | 4 (USA 26, RUS 25, CHN 23, IND 23) | 3 (USA 48, RUS 39, CHN 31) |

Extremes: USA 48, RUS 39, CHN 31, BRA 22, GBR 21, FRA 19, PHL 19, IND 18, IDN 16, ARG 14,
KAZ 14; 31 countries at 1 region. Gains vs current: USA 26→48, GBR 6→21, PHL 5→19, RUS 25→39,
BHS 1→12, SLB 1→10, CHN 23→31, CPV 1→8, TWN 1→8, FRA 13→19. Losses: ATA 14→1 (Antarctica
minor units), MEX 21→11, PER 14→4, COL 16→7, IRN 17→8, MNG 16→7, NGA 14→5, TCD 13→5,
AGO 12→5, ARG 21→14, TUR 11→5, THA 7→2.

**Zero-collapse check.** The legacy tool metric (≥ 4 source regions → ≤ 2) reports **86** — but
that metric was calibrated on 938 macro-regions; with 4,590 municipality-level units it fires on
countries that legitimately consolidate (LVA 119→2, SVN 193→2, MLT 68→1, THA 77→2). The stricter
check, “≥ 4 source regions → exactly 1”, flags 22 countries: AND, ARE, BHR, BLZ, BRB, CYP, DMA,
FSM, GRD, KNA, KOS, LCA, LIE, LTU, MLT, MUS, NRU, PAN, PLW, SMR, VCT, WSM. **All 22 already have
exactly 1 region in the authoritative 893 dataset** — no regression. They are microstates or small
island nations (MLT 68→1 is the largest by source count); the notable coarsenings of larger
countries are to 2 (THA 77→2, UGA 112→2, SVN 193→2, LVA 119→2, ROU 42→2, BFA 45→2, HUN 43→2,
CHE 26→2, MDA 40→2), which are the direct cost of the 8 deg² floor + 1.5M city threshold.

### 4.5 The alternative, and why the band is hard

**Policy-faithful alternative:** keep the D16 wording (“a region stays independent if it holds a
real urban centre or population above threshold”) with H1c ≥ 250k and K5 off:

| Option | Regions | Median | Max | ≤ 2 | Comment |
|---|---:|---:|---:|---:|---|
| A5, H1c 250k, speck 0.01 | **1,526** | 4 | 77 | 69 | best mid-size-country depth; ≈70% above the 900 ceiling |
| A8, H1c 250k, speck 0.01 | **1,449** | 4 | 74 | 70 | fewer huge provinces; ≈61% above the 900 ceiling |
| A8, H1c 1.5M, speck 0.01 | **884** | 3 | 48 | 98 | recommended; band-compliant |

The arithmetic is unavoidable: **1,021 admin-1 units contain a city ≥ 250k**, and the structural
criteria add more, so a 750–900 total requires either a much higher H1c threshold (1.5M here) or
abandoning the population-centre policy. The band was set before the real source was measured; the
human now chooses between band fidelity (884, city districts folded into provinces) and policy
fidelity (1,449–1,526, city districts independent, band revised). A third option for a later leg is
a **per-country urban-centre quota** (e.g. keep the top N cities per country) instead of a global
threshold — it would preserve mid-size-country depth better, but it is a new criterion and was not
swept here.

---

## 5. What Checkpoint 2 must approve

1. **Criteria variant:** K1 + K2 + K3(8) + K6 + H1c(1.5M), **K5 disabled**, isolated-speck absorb
   < 0.01 deg² → **884 regions** (the EXPECTED gate for leg 2b), **or** the policy-faithful
   1,449–1,526 alternative with the band revised.
2. **Leg-2b implementation deltas** (not in this leg’s scope): remove K5 from
   `tools/regenerate_regions_v11.gd`’s criteria; set the generalized H1c threshold; add the
   isolated-speck absorption rule (the analysis tool simulates it as a virtual merge edge — the
   regeneration tool must append the speck’s rings to the country’s largest region); regenerate
   `region_id_map.json` against the new set; then the save-migration + full probe suite + the
   120 ms `render_profile` gate.
3. **Data-quality follow-ups** for the leg-2b coverage review: PLW/TWN city-seed scaling, 19
   zero-population regions, ATA 14→1, and the 126 non-keyhole pixel-path triangulation failures
   (existing `offset_polygon` fallback).

---

## 6. Performance expectation (candidate count vs 893)

The 120 ms invariant is a **per-frame chunk** budget, not a total: `SUBNATIONAL_BUILD_CHUNK = 24`
and `SUBNATIONAL_SCALED_CHUNK = 24` (vector_map_2d.gd:24, map_2d.gd:86). The alpha.34 measurements
at **938 regions** were 433 ms vector (40 chunks, ~11 ms each, max 41 ms) and 942 ms pixel
(40 chunks, ~24 ms each, max 80 ms), i.e. ≈0.46 ms/region vector and ≈1.0 ms/region pixel.

| Candidate count | Chunks (24/frame) | Vector total (≈0.46 ms/region) | Pixel total (≈1.0 ms/region) | Per-chunk |
|---|---:|---:|---:|---|
| 938 (alpha.34 reference) | 40 | 433 ms measured | 942 ms measured | ~11 / ~24 ms, max 41 / 80 ms |
| 893 (current) | 38 | ≈411 ms | ≈896 ms | unchanged → 120 ms gate safe |
| **884 (recommended)** | **37** | **≈407 ms** | **≈884 ms** | **unchanged → 120 ms gate safe** |
| 1,449 (policy-faithful) | 61 | ≈667 ms | ≈1,449 ms | unchanged; streaming window +60% |
| 4,590 (source, not a candidate) | 192 | ≈2.1 s | ≈4.6 s | unchanged per chunk; window 5× |

Region-count-linear secondary costs (pick fallback scans, C08 building cache, AI region iteration,
save size) stay within ~1.6× of today at 1,449 and are essentially flat at 884. The dominant
country-driven stalls are unaffected. **Leg 2b must still run `render_profile`; this leg makes no
120 ms claim beyond the chunk arithmetic.**

---

## 7. Verification (this leg)

- `python parse_ne_admin1.py --check` → **exit 0**, `CHECK|OK|regions=4590|projects=201/201`,
  keyhole counts 44/41/66/0 and KAS override validated. (Run from `new-game-project/`.)
- Godot keyhole probe → 8,510 rings, 21 direct failures (0.25%, same list as leg 1), 0 keyhole-ring
  failures, 44/44 enclave points excluded in lon/lat and pixel paths, 44/44 slits verified.
- Keyhole-all diagnostic → 110/110 holes keyholed, 0 bridge failures, 108/110 pixel-path exclusion
  (the two known sub-pixel cases), MOZ-4 repaired.
- Candidate hooks → `COVERAGE|PASS`, 201 countries / 4,590 regions, Σ regions == Σ country
  population for every country (the generator’s validation).
- Smoke test (`--headless --quit-after 3`, log `d16_leg2a.log`) → **exit 0**, `Loaded 201 countries`,
  **`Loaded 893 subnational regions`**, `Loaded 174 capital cities`, neighbor cache 201, no
  `SCRIPT ERROR`; only the benign root-certificate-store error. The authoritative dataset is
  untouched (`git status` shows no `assets/` file).
- Leg-1 work is now committed (`7a2f5f1`); this leg’s changes are unstaged and were not committed.

## 8. Reproduce

```powershell
# From E:\Projects\idk-demo\new-game-project
python parse_ne_admin1.py --check                      # keyhole validation + expectations
python parse_ne_admin1.py                              # provisional keyhole JSON (gitignored)
python parse_ne_admin1.py --check --hole-min-area 0    # diagnostic: keyhole every hole
python generate_world_stats.py --regions assets/data_sources/provisional/ne_admin1_regions.json `
  --out-dir assets/data_sources/provisional/hooks_candidate

# From E:\Projects\idk-demo (Godot 4.7.2; always pass --log-file inside the workspace)
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
& $g --headless --log-file d16_leg2a_keyhole_probe.log --path new-game-project `
  -s res://tools/diag_ne_admin1_keyhole.gd -- --out=E:/Projects/idk-demo/d16_leg2a_keyhole_probe.txt
& $g --headless --log-file d16_leg2a_grid.log --path new-game-project `
  -s res://tools/analyze_region_merge.gd -- `
  --regions=res://assets/data_sources/provisional/ne_admin1_regions.json `
  --populations=res://assets/data_sources/provisional/hooks_candidate/region_populations.json `
  --features=res://assets/data_sources/provisional/hooks_candidate/region_features.json `
  --area-floors=5,8 --hub-mins=-1 --h1c-thresholds=250000,1500000,2000000 `
  --isolated-sliver-floor=0.01 --out=E:/Projects/idk-demo/d16_leg2a_checkpoint.csv

# Smoke test (authoritative 893 still live)
& $g --headless --log-file d16_leg2a.log --path new-game-project --quit-after 3
```
