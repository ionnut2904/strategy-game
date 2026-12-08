# D16 Leg 2a-bis — per-country city-quota sweep

**Date:** 2026-12-08 · **Status:** analysis complete; **Checkpoint 2 (final) pending human approval of
N and the final count** · **No authoritative asset was written in this leg**: the 893-region
`assets/world_regions_subnational.json` remains live and the smoke test still loads it. No gated
regeneration (`WRITE=1`) was run.

**Inputs:** [leg-2a analysis](b1-d16-leg2a-analysis.md), [leg-1 survey](b1-d16-leg1-survey.md),
[data sourcing §4/§10](b1-data-sourcing.md), [ROADMAP](../ROADMAP.md) D16 + the Checkpoint 2
interim block.
**Artifacts (scratch, repo root, gitignored/untracked):** `d16_leg2a_quota_grid.csv` (per-country
counts, 15 variants), `d16_leg2a_quota_grid.txt` (Godot log), `d16_leg2a_quota_a8q3.csv` / `.txt`
(focused recommended variant), `d16_leg2a_quota_default.txt` (default regression run),
`d16_leg2a_quota.log` (smoke test), `d16_leg2a_quota_check.log` (static check).
**Candidate data (gitignored):** `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json`
(4,590 regions) and `hooks_candidate/region_features.json` (carries `urban_center_pop`).

---

## 0. Bottom line for Checkpoint 2

1. **Criterion implemented** in [tools/analyze_region_merge.gd](../new-game-project/tools/analyze_region_merge.gd)
   as an optional `--quota-top-n` / `--quota-top-ns` family. It replaces the global H1c population
   threshold with a per-country top-N urban-centre ranking; K1/K2/K3/K6 remain, K5 is off, and the
   isolated-speck absorb (< 0.01 deg²) is on. With no quota arguments the tool behaves exactly as
   before (verified: V0 = 893, V11c = 888, V12 = 889 on the authoritative dataset).
2. **A8 sweep totals:** N=2 **960**, N=3 **1,086**, N=4 **1,196**, N=5 **1,312**, N=6 **1,421**.
   The A5/A12 sensitivity spans 1,085–1,518 (A5) and 881–1,361 (A12). The only variant inside the
   old 750–900 band is **A12 / N=2 = 881**.
3. **Recommended: N=3 at A8 → 1,086 regions** (the EXPECTED gate for leg 2b: **1086**). It is the
   smallest N at the locked A8 floor that protects every named mid-size loss — **ROU 4** (884: 2),
   **THA 3** (884: 2), **NOR 5** (884: 3) — and keeps the small-country gains (14 countries at 1
   region vs 93 today; 15 at 2; 89 at 3–4). The price is a **band revision from 900 to ~1,100**
   (+20.7%), far below the rejected 1,449–1,526 policy-faithful endpoint.
4. **Band-compliant fallback:** **A12 / N=2 = 881** (inside 750–900; same decision-set counts as
   A8/N=2 = 960; but THA stays 2, NOR 4, and USA 34 / RUS 31 / IND 11 rather than 46 / 39 / 15).
   **Near-band middle:** A8 / N=2 = 960 (+6.7%; THA 2, NOR 4; large-country depth preserved).
   **Band-nearer N=3:** A12 / N=3 = 1,010 (+12.2%; identical decision-set counts to A8/N=3).
5. **No quota variant both protects Thailand/Norway and stays ≤900.** That is the central result:
   the quota does what it was asked to do, but the 750–900 ceiling cannot absorb the mid-size depth
   the human asked for. Checkpoint 2 must approve the count/band trade-off, not just N.
6. **Performance at 1,086:** 46 chunks of 24 regions (vs 38 at 893); vector ≈500 ms and pixel
   ≈1,086 ms total at the alpha.34 per-region rates, with the per-chunk budget unchanged
   (~11 ms vector / ~24 ms pixel, measured max 41/80 ms at 938). The 120 ms gate is per frame and is
   a leg-2b measurement, not a claim of this leg.

---

## 1. Criterion and documented decisions

### 1.1 Keep set

A region is kept if **any** of:

| Rule | Meaning |
|---|---|
| **K1** | largest true area in its parent country |
| **K2** | holds the country capital (with the existing nearest-region fallback) |
| **K3** | true area ≥ the swept floor (A8 in this leg; A5/A12 sensitivity) |
| **K6** | sole land border of the country with a neighbour |
| **QUOTA** | its `urban_center_pop` ranks in the top **N** within its parent country |

**K5 (hub ≥ 4 same-country neighbours) is OFF** — the leg-2a finding that it keeps 2,493 of 4,590
admin-1 units and is anti-correlated with country size stands. The isolated-speck absorb
(< 0.01 deg², no urban centre ≥ 250k, not a capital, not a sole border → the country's largest
region) remains ON. The quota **replaces the global H1c threshold**; no global population threshold
is applied. `sites` is still a criterion but is inert in B1 (0 sites in the candidate hooks).

### 1.2 Quota semantics (documented decisions)

- **Ranking population:** the region's `urban_center_pop` from the candidate
  `region_features.json` (largest Natural Earth city assigned to the region), **not** the area-share
  `region_populations.json`. This is the D6/D8 signal: a real city, not area × density.
- **Capital counting:** the capital region is ranked like any other region. K2 keeps it
  independently. If the capital is inside the top N it consumes one of the N slots (the country gets
  at most N city-anchored regions); if it is outside the top N, K2 still keeps it, so that country
  can end with **N+1** regions (the top N plus the K2 capital). The quota is therefore data-driven
  (a low-population capital is not force-promoted above a large secondary city), while a capital is
  never dropped. At N=2, **15 of 197** eligible countries have their capital outside the top 2
  (13 at N=3, 10 at N=4, 7 at N=5, 5 at N=6).
- **Ties at the cutoff:** **deterministic**, broken by `(urban_center_pop desc, true area desc,
  region code asc)`. The quota is a hard top-N cap, not "keep all tied". The alternative
  (keep-all-tied) would make the count unstable across snapshots. The tie effect is negligible in
  this dataset: **1** region is excluded by the tie-break at N=2 and N=3 (one country each), **0** at
  N≥4; the `MERGE|QUOTA` log line reports it per variant.
- **`urban_center_pop = 0`:** **never quota-eligible** — an admin-1 unit with no real urban centre is
  not a city region and survives only through structural criteria (or the isolated-speck absorb).
  The candidate set has **2,779** positive-centre regions and **1,811** zero-centre regions (39.5%);
  **4** countries have no positive-centre region at all (ATA, KAS, NRU, VAT) and are purely
  structural. This is why the quota is not a hidden global threshold: a zero-centre region is never
  promoted just because its country has fewer than N positive centres.

### 1.3 Tool changes (optional, defaults unchanged)

[analyze_region_merge.gd](../new-game-project/tools/analyze_region_merge.gd) gained:

| Addition | Behaviour |
|---|---|
| `--quota-top-n=N` | single quota variant (K1+K2+K3(A)+K6+QUOTA, K5 off) |
| `--quota-top-ns=2,3,4,5,6` | quota sweep; A8 default floor (`QUOTA_AREA_FLOOR`), or `--area-floors=...` |
| `_compute_quota_ranks()` | per-country ranking of positive-centre regions; `MERGE|QUOTA_RANK` |
| `_quota_sweep_variants()` | `D16_A<floor>_Q<N>` family; quota replaces H1c |
| `_should_keep` quota branch | rank ≤ N; adds the `quota` reason count |
| `_quota_stats()` | capital-outside-quota and cutoff-tie diagnostics; `MERGE|QUOTA` per variant |

Defaults are unchanged: no quota arguments → the alpha.41 V0–V12 list and default paths. The
regression run on the authoritative 893 dataset reproduced the baseline exactly (V0 = 893,
V11c = 888, V12 = 889; `MERGE|QUOTA_RANK` is informational and does not change a criteria decision
unless a quota variant is selected). No game code was touched.

---

## 2. Sweep results

### 2.1 Totals

The requested A8 grid (N = 2…6), with the quota's independent contribution and auto-island
components:

| N | Total | Quota-kept | Auto components | Median | Max | Max country |
|---:|---:|---:|---:|---:|---:|---|
| 2 | **960** | 166 | 139 | 3 | 46 | USA |
| 3 | **1,086** | 295 | 136 | 4 | 46 | USA |
| 4 | **1,196** | 410 | 131 | 5 | 46 | USA |
| 5 | **1,312** | 527 | 130 | 6 | 46 | USA |
| 6 | **1,421** | 638 | 128 | 7 | 46 | USA |

"Quota-kept" counts regions first kept by the quota rule; "auto" counts non-kept connected
components with no kept neighbour (islands that cannot merge across ocean — the ≈250-region hard
floor from leg 2a). Per-N structural reasons are the same set: largest 201, capital 160, area 243,
sole border 51 (A8).

Sensitivity floors (totals; the decision-relevant per-country counts are identical — see §2.2):

| Floor | N=2 | N=3 | N=4 | N=5 | N=6 |
|---|---:|---:|---:|---:|---:|
| A5 (5 deg²) | 1,085 | 1,201 | 1,305 | 1,413 | 1,518 |
| **A8 (8 deg²)** | **960** | **1,086** | **1,196** | **1,312** | **1,421** |
| A12 (12 deg²) | **881** | **1,010** | 1,126 | 1,246 | 1,361 |

The floors only change large-country structural keeps; raising the floor makes more regions
quota-kept (166 → 173 between A8 and A12 at N=2) but reduces the total.

### 2.2 Decision-relevant countries

Counts from the authoritative 893 dataset, the leg-2a 884 variant (A8 + H1c 1.5M), and the quota
sweep. The quota columns are identical across the swept floors for these countries: the floor does
not add a structural keep beyond K1/K2/K6/quota in this set.

| Country | Current 893 | 884 (H1c 1.5M) | Q2 | Q3 | Q4 | Q5 | Q6 |
|---|---:|---:|---:|---:|---:|---:|---:|
| **ROU** | 3 | 2 | 3 | 4 | 5 | 6 | 7 |
| **THA** | 7 | 2 | 2 | 3 | 4 | 5 | 6 |
| **BGR** | 2 | 2 | 3 | 4 | 4 | 5 | 6 |
| **PRT** | 2 | 4 | 5 | 6 | 6 | 7 | 8 |
| **SRB** | 1 | 3 | 4 | 5 | 6 | 7 | 8 |
| **LTU** | 1 | 1 | 2 | 3 | 4 | 5 | 5 |
| **LVA** | 1 | 2 | 3 | 4 | 5 | 6 | 6 |
| **EST** | 1 | 3 | 4 | 5 | 5 | 6 | 7 |
| **NOR** | 6 | 3 | 4 | 5 | 6 | 7 | 8 |

Readings:

- **N=2 already beats 884 for 7 of the 8 decision countries**: ROU 3, BGR 3, PRT 5, SRB 4, LTU 2,
  LVA 3, EST 4 (Thailand is the exception). It also lifts NOR to 4. **Thailand remains 2** — its
  top-2 cities (Bangkok 6.70M, then 397k) account for both regions, so only N≥3 adds the third city
  (389k).
- **N=3 lifts Thailand to 3 and the rest by another step** (ROU 4, THA 3, BGR 4, PRT 6, SRB 5,
  LTU 3, LVA 4, EST 5, NOR 5). This is the smallest N that addresses all three named losses
  (Romania, Thailand, Norway).
- **N=4 fully restores Norway (6)** and pushes the Baltics/Serbia to 4–6; N=5–6 keep climbing, but
  the total cost grows ~110–130 regions per step.
- The 884 column's small-country collapse (LTU 1, LVA 2, EST 3) is replaced by a per-country floor
  of 2–3 city regions — the intended small-country protection.

### 2.3 Distribution (A8 primary)

| Variant | 1 | 2 | 3–4 | 5–7 | 8–12 | 13+ | Max |
|---|---:|---:|---:|---:|---:|---:|---|
| Current 893 | 93 | 21 | 19 | 30 | 19 | 19 | 26 USA |
| 884 (leg 2a) | 31 | 67 | 49 | 31 | 12 | 11 | 48 USA |
| **A8 Q2 = 960** | 14 | 26 | 106 | 33 | 11 | 11 | 46 USA |
| **A8 Q3 = 1,086** | **14** | **15** | **89** | **54** | **18** | **11** | **46 USA** |
| A8 Q4 = 1,196 | 14 | 15 | 43 | 92 | 26 | 11 | 46 USA |
| A8 Q5 = 1,312 | 14 | 15 | 19 | 109 | 33 | 11 | 46 USA |
| A8 Q6 = 1,421 | 14 | 15 | 19 | 90 | 52 | 11 | 46 USA |

The quota changes the shape, not just the total: the 14 countries at 1 region are ATA, CYN, FSM,
GRD, KAS, KIR, KNA, MCO, MHL, NRU, SAH, SMR, SOL, VAT — microstates, island groups,
single-feature/contested territories, and the four no-positive-centre cases. They are
source-shape / zero-centre cases; the quota cannot create a second region where the source has one
connected component or no positive centre. The 884 variant
had **31** countries at 1 region (it also collapsed small countries whose cities were below the
1.5M global threshold); the quota reduces that to 14. At N=3 the 3–4 bucket holds 89 countries
and the 5–7 bucket 54 — the mid-size depth the human asked for. The 13+ bucket holds 11
countries; max is 46 (USA) rather than 48.

A12 sensitivity distribution (band-compliant / band-nearer variants):

| Variant | 1 | 2 | 3–4 | 5–7 | 8–12 | 13+ | Max |
|---|---:|---:|---:|---:|---:|---:|---|
| A12 Q2 = 881 | 14 | 26 | 120 | 23 | 10 | 8 | 34 USA |
| A12 Q3 = 1,010 | 14 | 15 | 91 | 60 | 13 | 8 | 34 USA |

A12 compresses the large-country tail (max 34) and adds mid-size countries to the 3–7 buckets; the
decision-set counts are unchanged.

### 2.4 Diagnostics

| N | Quota-kept | Eligible countries | Capital outside top N | Cutoff-tie excluded |
|---:|---:|---:|---:|---:|
| 2 | 166 | 197 | 15 | 1 (1 country) |
| 3 | 295 | 197 | 13 | 1 (1 country) |
| 4 | 410 | 197 | 10 | 0 |
| 5 | 527 | 197 | 7 | 0 |
| 6 | 638 | 197 | 5 | 0 |

- **197 of 201** countries have at least one positive-centre region; the 4 without (ATA, KAS, NRU,
  VAT) are structurally kept as before.
- The capital-outside count is the documented N+1 case, not an extra hidden criterion: K2 keeps the
  capital, the quota keeps the top N by city population. In many of those countries the capital is
  already kept by K1/K3/K6, so it is not an additional region; the effective count is ≤ N+1.
- Ties are effectively nonexistent at the cutoff in this snapshot (1 region at N=2/3, 0 later), so
  the deterministic tie-break decision has no practical count impact — it is there for stability on
  a future Natural Earth snapshot.

---

## 3. Recommendation and trade-offs

### 3.1 Recommended variant

**Criteria:** K1 largest + K2 capital + K3 area ≥ **8 deg²** + K6 sole land border + **per-country
top-3 urban-centre quota**, **K5 disabled**, isolated-speck absorb **< 0.01 deg²** → **1,086
regions** (variant `D16_A8_Q3`).

**EXPECTED gate for leg 2b: `EXPECTED=1086`.**

Why N=3 / A8:

1. **It is the smallest N that fixes all three named mid-size losses.** ROU 3→4, THA 7→3,
   NOR 6→5 (the 884 variant gave 2/2/3). N=2 fixes Romania and Norway partially but leaves Thailand
   at 2 — the exact case the human cited.
2. **Small countries are protected.** 14 countries at 1 region (vs 93 today), 15 at 2, 89 at 3–4;
   the 884 variant had 31 at 1 and 67 at 2. The remaining 1-region cases are the same
   microstate/island/single-feature/zero-centre set the quota cannot split (ATA, CYN, FSM, GRD,
   KAS, KIR, KNA, MCO, MHL, NRU, SAH, SMR, SOL, VAT).
3. **It keeps the A8 floor and large-country depth.** USA 46, RUS 39, CHN 28, IND 15, BRA 20,
   FRA 21, GBR 20, PHL 19, IDN 16 — close to the 884 variant, and better than the A12 alternative
   for USA/RUS/CHN/IND/MEX/KAZ. It follows the leg-2a structural recommendation rather than
   raising the area floor to buy back the band.
4. **The distribution is the healthiest of the near-band options:** 14 / 15 / 89 / 54 / 18 / 11,
   max 46. The 884 variant had 98 countries at ≤2 regions (31 at 1 + 67 at 2); this has 29 at ≤2 and
   143 at 3–7.

### 3.2 The band trade-off (must be approved, not just N)

The sweep found **no variant that protects Thailand/Norway and stays ≤900**:

| Variant | Count | vs 900 band | Decision-set effect | Large-country cost |
|---|---:|---:|---|---|
| 884 (leg 2a) | 884 | −1.8% | ROU 2, THA 2, NOR 3 | USA 48, RUS 39, CHN 31 |
| A12 N=2 | 881 | **−2.1% (compliant)** | ROU 3, THA 2, NOR 4; +1 each for the other decision countries | USA 34, RUS 31, IND 11 |
| A8 N=2 | 960 | +6.7% | ROU 3, THA 2, NOR 4; same decision set as A12 N=2 | USA 46, RUS 39, IND 15 |
| A12 N=3 | 1,010 | +12.2% | ROU 4, THA 3, NOR 5; all named cases protected | USA 34, RUS 31, IND 12 |
| **A8 N=3 (recommended)** | **1,086** | **+20.7%** | **ROU 4, THA 3, NOR 5** | **USA 46, RUS 39, IND 15** |
| 1,449–1,526 (policy-faithful) | 1,449–1,526 | +61–70% | full H1c 250k depth | rejected earlier |

The recommendation therefore asks Checkpoint 2 to **revise the band ceiling from 900 to ~1,100**
(+20.7%). This is 25–29% below the 1,449–1,526 policy-faithful range and is a deliberate D6/D8
choice: the quota keeps real settlement centres and does not use a higher area floor to buy the band
back.

**If the band is binding, choose A12 / N=2 = 881** (EXPECTED 881). It is the only band-compliant
variant in the sweep; it protects Romania and every other decision country except Thailand, at the
cost of the large-country tail (USA 34, RUS 31, IND 11). It is a strict improvement over 884 for
7 of the 8 decision countries, but it does **not** meet the Thailand/Norway motive.

**If the band can move by ~120 and large-country depth matters less, choose A12 / N=3 = 1,010**
(EXPECTED 1010): identical decision-set depth to A8/N=3 at +12.2% instead of +20.7%, with max 34
instead of 46.

### 3.3 What the quota does not fix

- **Thailand never reaches 7.** Even N=6 gives 6 (A8/A12); the current 7 are old macro-regions, not
  seven admin-1 city units. N=3 gives 3, the first meaningful depth step.
- **Some large countries remain below current depth** because the new source is admin-1, not
  area-merged macro-regions: at A8/N=3, IND 15 (current 23), MEX 8 (21), IDN 16 (20), BRA 20 (22);
  at A12/N=3 these are lower still. The quota is top-N by city, not a per-country area merge target.
- **The 14 countries at 1 region** are microstates, island groups, single-feature/contested
  territories and the four zero-centre cases (ATA, CYN, FSM, GRD, KAS, KIR, KNA, MCO, MHL, NRU,
  SAH, SMR, SOL, VAT); the quota cannot create a second region where the source has one connected
  component or no positive centre. This is the same hard floor as leg 2a.
- **Zeros:** 1,811 regions have `urban_center_pop = 0` and are structural-only; 4 countries have no
  positive centre. This is documented and intended, not a coverage failure (the leg-2a hook review
  covers the PLW/TWN city-seed artefacts separately).

---

## 4. Performance expectation at 1,086

The 120 ms invariant is a **per-frame chunk** budget, not a total. `SUBNATIONAL_BUILD_CHUNK = 24`
and `SUBNATIONAL_SCALED_CHUNK = 24` (vector_map_2d.gd:24, map_2d.gd:86). The alpha.34 measurements
at **938 regions** were 433 ms vector (40 chunks, ~11 ms each, max 41 ms) and 942 ms pixel (40
chunks, ~24 ms each, max 80 ms), i.e. ≈0.46 ms/region vector and ≈1.0 ms/region pixel.

| Count | Chunks (24/frame) | Vector total (≈0.46 ms/region) | Pixel total (≈1.0 ms/region) | Per-chunk |
|---|---:|---:|---:|---|
| 893 (current) | 38 | ≈411 ms | ≈896 ms | unchanged → 120 ms gate safe |
| 960 (A8/N=2) | 40 | ≈442 ms | ≈960 ms | unchanged |
| 1,010 (A12/N=3) | 43 | ≈465 ms | ≈1,010 ms | unchanged |
| **1,086 (recommended)** | **46** | **≈500 ms** | **≈1,086 ms** | **unchanged → 120 ms gate safe by arithmetic** |
| 1,449 (policy-faithful) | 61 | ≈667 ms | ≈1,449 ms | unchanged; window +60% |

- The chunk count rises 38 → 46 (+21%), so the streaming window grows by 8 frames; the per-chunk
  region count is still 24, and the measured per-chunk maxima (41/80 ms at 938) leave ~40 ms of
  headroom under the 120 ms gate. The recommended count is 21.6% above today and 25–29% below the
  rejected 1,449–1,526 range.
- Region-count-linear secondary costs (pick fallback scans, C08 building cache, AI region iteration,
  save size) scale ~1.22× vs today; still well below the 1,449 alternative (1.62×).
- **Caveat:** the per-region rates are averages from the 938 macro-region dataset. The quota's
  top-city regions absorb more neighbours, so their ring complexity can be higher; leg 2b must run
  `render_profile` at 1,086 and prove the 120 ms per-chunk gate. This leg makes no hard 120 ms claim.

---

## 5. Leg-2b implementation contract (only after Checkpoint 2 approval)

1. **Criteria:** K1 + K2 + K3(A8) + K6 + per-country top-3 `urban_center_pop` quota; K5 removed;
   quota replaces H1c; isolated-speck absorb < 0.01 deg² into the country's largest region.
2. **Quota details:** rank only positive-centre regions per parent, deterministic tie-break
   `(urban_center_pop desc, true area desc, region code asc)`, zero-centre regions never eligible,
   capital ranked like any other (K2 independent).
3. **Absorb:** implement as a real merge in `regenerate_regions_v11.gd` (append the speck's rings to
   the country's largest region) — the analysis tool only simulates a virtual merge edge; the regen
   tool must not rely on that simulation for the output geometry.
4. **Hooks input:** the regen tool currently reads the authoritative 893-key
   `assets/region_features.json`. The gated run needs the 4,590-key candidate
   `hooks_candidate/region_features.json` (or a regenerated authoritative hook file for the new set)
   so the quota can rank the candidate regions; do not silently fall back to the 893-key file.
5. **Gate:** `EXPECTED=1086` (if the human approves N=3/A8); dry-run first, `WRITE=1` only after
   approval. Regenerate `region_id_map.json` against the new set; save-migration probe.
6. **Probes:** smoke test (new region count), `diag_b1_economy.gd`, `diag_b1_save_migration.gd`,
   `diag_split_seam.gd`, `diag_vector2d_cache_verify.gd`, keyhole triangulation probe, and
   `render_profile` at the 120 ms per-chunk gate. Regenerate the authoritative hooks for the new
   region set after the asset swap (they are keyed by region id).

---

## 6. Verification (this leg)

- `python parse_ne_admin1.py --check` (from `new-game-project/`) → **exit 0**,
  `NEADMIN1|CHECK|OK|regions=4590|projects=201/201`, keyhole 44/41/66/0, KAS override, snapshots
  verified.
- Default-tool regression (no quota args, authoritative 893): V0 = **893**, V11c = **888**,
  V12 = **889**, identical to the alpha.41 baseline; no SCRIPT ERROR.
- Quota grid: 15 variants, `MERGE|DONE`, CSV written; `MERGE|QUOTA_RANK` = 2,779 positive-centre /
  1,811 zero-centre / 197 countries. Per-variant totals in §2.1.
- Focused recommended-variant rerun (`--area-floors=8 --quota-top-ns=3`) → **1,086**,
  `quota=295`, `auto=136`, `capital_outside_quota=13`, `tie_excluded=1`; CSV written.
- Smoke test (`--headless --quit-after 3`, log `d16_leg2a_quota.log`) → **exit 0**,
  `Loaded 201 countries`, **`Loaded 893 subnational regions`**, `Loaded 174 capital cities`,
  neighbour cache 201, no `SCRIPT ERROR`; only the benign root-certificate-store error.
- Static check of the modified tool → exit 0.
- `git status` / `git diff --stat -- new-game-project/assets` → **no authoritative asset modified**.
  The only tracked changes are the analysis tool, `CHANGELOG.md` and the leg-2a doc addendum; the new
  quota report is untracked (like the other leg-2a analysis artifacts) and the kanban card is
  gitignored. The leg-2a uncommitted tooling and provisional data were left intact; nothing was
  committed.

## 7. Reproduce

```powershell
# From E:\Projects\idk-demo (Godot 4.7.2; always pass --log-file inside the workspace)
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'

# Primary quota grid (the run behind §2): A5/A8/A12 x N=2..6
& $g --headless --log-file E:\Projects\idk-demo\d16_leg2a_quota_grid.txt --path new-game-project `
  -s res://tools/analyze_region_merge.gd -- `
  --regions=res://assets/data_sources/provisional/ne_admin1_regions.json `
  --populations=res://assets/data_sources/provisional/hooks_candidate/region_populations.json `
  --features=res://assets/data_sources/provisional/hooks_candidate/region_features.json `
  --area-floors=5,8,12 --quota-top-ns=2,3,4,5,6 --isolated-sliver-floor=0.01 `
  --out=E:/Projects/idk-demo/d16_leg2a_quota_grid.csv

# Recommended variant alone (optional focused rerun)
& $g --headless --log-file E:\Projects\idk-demo\d16_leg2a_quota_a8q3.txt --path new-game-project `
  -s res://tools/analyze_region_merge.gd -- `
  --regions=res://assets/data_sources/provisional/ne_admin1_regions.json `
  --populations=res://assets/data_sources/provisional/hooks_candidate/region_populations.json `
  --features=res://assets/data_sources/provisional/hooks_candidate/region_features.json `
  --area-floors=8 --quota-top-ns=3 --isolated-sliver-floor=0.01 `
  --out=E:/Projects/idk-demo/d16_leg2a_quota_a8q3.csv

# Default regression (authoritative 893, unchanged defaults)
& $g --headless --log-file E:\Projects\idk-demo\d16_leg2a_quota_default.txt --path new-game-project `
  -s res://tools/analyze_region_merge.gd

# Parser + smoke test
cd new-game-project; python parse_ne_admin1.py --check
cd ..; & $g --headless --log-file E:\Projects\idk-demo\d16_leg2a_quota.log --path new-game-project --quit-after 3
```
