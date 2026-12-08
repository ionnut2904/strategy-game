# D16 Leg 1 — Natural Earth admin-1 acquisition, parser, crosswalk and geometry survey

**Date:** 2026-12-08 · **Status:** investigation complete; **no gameplay or authoritative
dataset change** · **Decision context:** ROADMAP D16 and the "B1 amendment — region source
upgrade" (required before B2) · **Next:** Leg 2 (hook re-run, criteria choice, gated
regeneration + save migration, performance gate) is **gated on human review of this report**.

Scope of this leg: acquire Natural Earth admin-1 data, build a reproducible parser, produce
the attribute/crosswalk/geometry surveys, and recommend a scale. The authoritative files
(`assets/world_regions_subnational.json`, `world_regions.json`, `world_adjacency.json`,
`region_populations.json`, `region_features.json`, `world_stats.json`) and all game code were
deliberately not modified.

---

## 1. Artifacts

| Artifact | Path | Status |
|---|---|---|
| Parser + `--check` | [`new-game-project/parse_ne_admin1.py`](../new-game-project/parse_ne_admin1.py) | new; no game wiring |
| Raw snapshots (1:50m pair committed) | [`assets/data_sources/raw/`](../new-game-project/assets/data_sources/raw) | 1:10m pair uncommitted/gitignored |
| Provenance manifest | [`raw/MANIFEST.json`](../new-game-project/assets/data_sources/raw/MANIFEST.json) | 4 Natural Earth entries appended |
| Attribution | [`assets/data_sources/CREDITS.md`](../new-game-project/assets/data_sources/CREDITS.md) | D16 provenance + SHA-256 |
| Provisional dataset | `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json` | **uncommitted, non-authoritative, 4,590 regions** |
| `.gitignore` | [`../.gitignore`](../.gitignore) | 1:10m snapshots + provisional output ignored |
| This report | `docs/b1-d16-leg1-survey.md` | new |

The 1:10m admin-1 file is 40.7 MB; the 1:10m admin-0 reference is 13.3 MB. Both are kept
uncommitted and recorded in `raw/MANIFEST.json` with exact URL, byte count, retrieval time
and SHA-256 (the committed-snapshot pattern is preserved for the small 1:50m pair — 2.3 MB
admin-1 + 3.1 MB admin-0 — which is enough to reproduce the comparison survey offline).
This follows the task's "too large to commit comfortably" option.

---

## 2. Data acquisition

Source: Natural Earth `nvkelso/natural-earth-vector`, `geojson/` folder (public domain).

| File | Bytes | SHA-256 (first 16) | Committed | Use |
|---|---:|---|---|---|
| `ne_10m_admin_1_states_provinces.geojson` | 40,726,851 | `22d0e3ad85eb3e27` | no (gitignored) | **primary D16 source** |
| `ne_50m_admin_1_states_provinces.geojson` | 2,325,694 | `69a0e06e640b2d50` | yes | comparison only |
| `ne_10m_admin_0_countries.geojson` | 13,287,234 | `239eec57ac17f100` | no (gitignored) | crosswalk/survey reference |
| `ne_50m_admin_0_countries.geojson` | 3,083,490 | `3e458fc036ad0a66` | yes | crosswalk comparison |

Exact URLs and full hashes: `new-game-project/assets/data_sources/raw/MANIFEST.json`.
License: public domain (`https://www.naturalearthdata.com/about/terms-of-use/`); attribution
recorded in `CREDITS.md`.

**Important scale finding:** the 1:50m admin-1 layer is **not global admin-1**. It contains
**294 features covering only 9 countries** (AUS, BRA, CAN, CHN, IDN, IND, RUS, USA, ZAF); the
other 192 project countries have no 1:50m admin-1 features at all. It is a cartographic
selection for large countries, not a complete layer. It therefore cannot be the D16 source;
its only value is comparison (and it is committed because it is small). The 1:10m file is the
only usable admin-1 source at either scale.

---

## 3. Attribute survey

### 3.1 Feature counts and structure

| Metric | 1:10m | 1:50m |
|---|---:|---:|
| Features | **4,596** | **294** |
| `Polygon` / `MultiPolygon` features | 3,945 / 651 | — |
| Polygons (parts) | 8,535 | 856 |
| Rings | 8,646 | 858 |
| Features with inner rings (holes) | 94 | 2 |
| Inner rings (holes) | 111 | 2 |
| Named features (`name` or `name_en` non-empty) | 4,589 | 294 |
| Unnamed features | **7** | 0 |
| Rings with <4 positions (degenerate) | 0 | 0 |
| Features with consecutive duplicate vertices | 45 | 0 |
| Invalid features (Shapely `is_valid`) | 1 | 1 |
| Features whose total bbox spans >180° lon | 7 | 1 |
| `adm0_a3` codes | 251 | 9 |
| Median true area (cos-lat corrected) | 0.273 deg² | 8.196 deg² |
| Features <0.005 deg² | 534 (11.6%) | 2 |
| Features <0.01 deg² | 761 | 3 |
| Features <0.1 deg² | 1,614 | 9 |
| Features <1.0 deg² | 3,388 | 31 |

The 1:10m layer is far more granular than the current 893-region dataset (current median true
area 6.43 deg²): the median source unit is 0.273 deg² and 74% of features are below 1 deg².
That is expected — this is the raw admin-1 source, not the game's merged set. The population/
urban-centre min-size policy (D16, Leg 2) is what turns it into a playable count.

### 3.2 Per-country distribution (1:10m, source `adm0_a3`)

Top: **GBR 232, SVN 193, LVA 119, PHL 118, UGA 112, ITA 110, FRA 101, RUS 86, MKD 84,
TUR 81, AZE 78, THA 77, USA 51, DZA 48, JPN 47.**
Bottom: 25 codes have exactly 1 feature (ABW, ATC, BLM, CLP, CSI, CUW, CYM, CYN, ESB, FLK,
FRO, GGY, GIB, GUM, HMD, IMN, IOT, JEY, KAB, KAS, MAC, MAF, MCO, NFK, NIU, …), and several
tiny dependencies have 2–6.

The high counts are not errors: Slovenia uses 193 municipalities/communes; Latvia 119
novads; the UK 232 (counties/unitary authorities plus 14 dependencies); France 101 (regions
plus overseas dependencies); Azerbaijan 78 rayons. Leg 2's min-size policy is essential —
most of these are far below any reasonable play-size threshold.

### 3.3 Flag values

**The 1:10m admin-1 GeoJSON has no `disputed` property at all** (the task's "disputed/type
flags" are an admin-0 concept). What it does carry:

- `featurecla`: one value, `Admin-1 states provinces` (1:50m: `Admin-1 scale rank`).
- `type` / `type_en` (English type labels; 10m): `Province` 1,107, `District` 474,
  `Region` 405, `(none)` 372, `State` 269, `County` 237, `Department` 202,
  `Commune|Municipality` 181, `Municipality` 175, `Prefecture` 108, `Governorate` 76,
  `Parish` 70, `Unitary Authority` 55, … (102 distinct English labels).
- `note`: 297 non-empty notes, including dispute/update context such as
  "part of Nagorno-Karabakh" (6), "Was reorganized from 26 districts into 13 regions." (13),
  "Expired 2015.11.27, requires updating." (19). The parser does not interpret these; the
  survey uses them only for naming the 7 unnamed features.
- `adm0_label` / `adm0_sr`: Natural Earth rank/scale metadata, not political status.
- 1:50m admin-1 also has no `disputed` property.

**Admin-0 `TYPE` flags** (1:10m admin-0, 258 features) are where status lives:
`Sovereign country` 185, `Dependency` 33, `Country` 19, `Indeterminate` 12, `Disputed` 5,
`Sovereignty` 2, `Lease` 2.
- `Disputed`: ISR (Israel), KOS (Kosovo), GIB (Gibraltar), IOT (British Indian Ocean
  Territory), FLK (Falkland Islands).
- `Indeterminate`: PSX (Palestine), SAH (Western Sahara), BRI, CNM (Cyprus UN buffer zone),
  KAS (Siachen Glacier), SPI (Southern Patagonian Ice Field), BRT (Bir Tawil), ATA
  (Antarctica), PGA (Spratly), BJN (Bajo Nuevo), SER (Serranilla), SCR (Scarborough Reef).
- `Lease`: USG (Guantanamo Bay), KAB (Baikonur).

### 3.4 How dependencies appear

Dependencies are **separate admin-0 units with their own `adm0_a3`, `TYPE`/`GEOUNIT`, and
`SOV_A3` pointing at the sovereign** (e.g. GRL→DN1, PRI→US1, NCL→FR1). They also appear as
separate admin-1 feature groups (the same `adm0_a3`). The project has no territory codes; its
201-country list merges dependencies into parents (the `TERRITORY_PARENTS` policy in
`parse_svg_v2.js`). D16 therefore maps them to the parent: **44 NE codes / 148 features** in
this dataset are dependency mappings. The largest effects: GBR 280 regions, FRA 121, USA 73,
AUS 17, DNK 9, NLD 4, NZL 14, CHN 22, FIN 15. This is inherited policy, not a new decision;
Leg 2 must decide whether overseas dependencies remain separate regions under the parent or
merge away under the min-size policy.

`admin-0` has 258 features vs 251 admin-1 codes: seven admin-0-only units have no admin-1
features (BJN, BRI, BRT, CNM, SCR, SER, SPI) and several delegate dependency codes
(e.g. BES, SJM, TKL) have no admin-1 features either.

### 3.5 Preserved special cases

| NE code | NE admin-0 name | Project code | Features | Note |
|---|---|---|---:|---|
| CYN | N. Cyprus | CYN | 1 | identity; contested status |
| KAS | Siachen Glacier | KAS | 1 | **admin-1 names it "Kashmir"; geometry/bbox/area match project KAS (Siachen)** |
| SOL | Somaliland | SOL | 1 | identity; contested status |
| SMR | San Marino | SMR | 9 | 9 municipalities |
| VAT | Vatican | VAT | 1 | one point-like polygon |
| KOS | Kosovo | KOS | 30 | 30 districts; contested status |
| PSX | Palestine | PSE | 2 | West Bank + Gaza Strip; **NE ADM0_A3 is PSX, ISO_A3 is PSE** |
| SAH | W. Sahara | SAH | 1 | identity; contested status |
| TWN | Taiwan | TWN | 21 | identity; contested status |

NE's special-case geometries are **disjoint** from their neighbours: CYP/CYN, SOM/SOL,
MAR/SAH, SRB/KOS, ISR/PSX, IND/PAK/CHN/KAS, ITA/SMR/VAT and ZAF/LSO all have zero polygon
overlap in admin-1 (unlike the current dataset, where ITA fully overlaps VAT and SMR and ZAF
fully contains LSO). This is a real geometry-quality gain from the new source.

---

## 4. Parser

[`parse_ne_admin1.py`](../new-game-project/parse_ne_admin1.py) is a stdlib-only Python script
at the Godot project root, matching the `parse_svg*.js` / `generate_world_stats.py` pattern.

```powershell
cd new-game-project
python parse_ne_admin1.py --check    # validate only; no writes
python parse_ne_admin1.py            # write the provisional JSON
python parse_ne_admin1.py --scale 50m --check   # expected to fail coverage (subset layer)
```

Output schema is exactly the current subnational schema: object keyed `"XXX-n"`, each entry
`{id, name, parent_country, center_2d, polygons}`; `polygons` is a list of `[lon, lat]` rings;
coordinates are geographic degrees, +Y north, 5 decimals, rings are **not closed**. There is
no `bounds`, `buildings`, `population` or other field in the source file — those are added by
`GameState`/the stats pipeline.

Behaviour:
- **Parent resolution:** identity for the 201; `PSX→PSE`, `SDS→SSD`; 44 dependency mappings;
  6 excluded codes (see §5.2). Any other code is a hard `--check` failure — never a silent drop.
- **Names:** `name_en` → `name` → `name_local`; the 7 unnamed features (minor islands) use
  NE's `note` (e.g. "ATA-99 (Antarctica minor island)").
- **IDs:** deterministic `XXX-n`, sorted by `adm1_code` within the parent. Stable for this
  snapshot; a future NE update can shift IDs, which is exactly what `region_id_map.json` is for.
- **centers:** area centroid of the largest ring; vertex mean for the single
  dateline-spanning Antarctic ring (its shoelace centroid would be the dateline, not the
  continent).
- **Holes:** the provisional output **drops inner rings** (`--hole-mode drop`). This is the
  conservative choice for a non-authoritative dataset; §6.1 evaluates the keyhole alternative
  and recommends it for Leg 2.
- **No game wiring:** no scene/state/UI file references this parser or the provisional file.
  The smoke test still loads the authoritative 893 regions.

`--check` validates: raw-file SHA-256 against `MANIFEST.json`; exact schema keys; `XXX-n`
ids; parent ∈ 201; every one of the 201 covered; no region outside the 201; lon/lat ranges;
ring size/duplicates; no unmapped admin-1 code; and prints counts/holes/coverage. It exits 0
only when all of that passes. On the 1:50m scale it fails with an explicit "subset layer"
error — that is the intended guard, not a bug.

**Provisional output:** `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json`
(gitignored, uncommitted, 60.2 MB pretty-printed, **4,590 regions**).

---

## 5. Crosswalk — NE admin-0 → the project's 201

### 5.1 Result

| Rule | NE codes | Features |
|---|---:|---:|
| Identity (`ADM0_A3` is a project code) | 199 | 4,430 |
| Alias (`PSX→PSE`, `SDS→SSD`) | 2 | 12 |
| Dependency → parent | 44 | 148 |
| Excluded (no project code) | 6 | 6 |
| Unmapped (hard error) | **0** | **0** |
| **Total admin-1 codes** | **251** | **4,596** |

**All 201 project countries map to ≥1 new region; every emitted region maps to exactly one
project code.** Mapped regions: **4,590** (4,596 − 6 excluded features). Project coverage:
201/201, none missing.

Top mapped counts: GBR 280, SVN 193, FRA 121, LVA 119, PHL 118, UGA 112, ITA 110, RUS 86,
MKD 84, TUR 81. Bottom: CYN/KAS/MCO/SAH/SOL/VAT 1 each, ATA/KIR/MHL/PSE 2 each.

### 5.2 Excluded units (human decision recorded, not silently dropped)

| NE code | Name | TYPE | Features | Why excluded / recommendation |
|---|---|---|---:|---|
| TUV | Tuvalu | Sovereign country | 1 | **Not in the project's 201-country list** (a real UN member missing from the original SVG list). Excluded here; adding it is a country-list change, not a D16 mapping. Human decision. |
| ESB | Dhekelia | Dependency (UK base) | 1 | Sovereign base area on Cyprus; no project code. Recommend exclude; mapping to GBR (sovereign) or CYP (location) is a political decision. |
| WSB | Akrotiri | Dependency (UK base) | 1 | Same as ESB. |
| USG | USNB Guantanamo Bay | Lease | 1 | Lease on Cuba; no project code. Recommend exclude; CUB vs USA is a political decision. |
| KAB | Baikonur | Lease | 1 | Leased to Russia, inside Kazakhstan; no project code. It is the enclave in the Qyzylorda hole. Recommend exclude; KAZ vs RUS is a political decision. |
| PGA | Spratly Islands | Indeterminate | 1 | Disputed, no project code. Recommend exclude. |

These are 6 of the 251 admin-1 codes; excluding them costs 6 source features and keeps the
"every region maps to exactly one of the 201" invariant. None of the 6 is needed to cover a
project country.

### 5.3 Ambiguities / sensitive mappings that need a human decision

1. **KAS display name.** NE admin-1 calls the unit **"Kashmir"**, but NE admin-0 and the
   project call it **"Siachen Glacier"**. Geometry, bbox (76.777–77.800 E, 35.110–35.648 N)
   and area (0.2071 vs project 0.2099 deg²) match the project's KAS. **Mapping is not in
   doubt** (identity); the question is the display name in the new dataset — use NE's
   admin-1 "Kashmir", admin-0's "Siachen Glacier", or a project override. Flagged.
2. **Palestine (`PSX→PSE`).** NE uses `ADM0_A3=PSX`, `ISO_A3=PSE`; the project has `PSE`.
   The two features are West Bank and Gaza Strip; geometry is disjoint from ISR (0 overlap).
   Recommend alias as implemented. Politically sensitive; flagged.
3. **CYN / SOL / SAH / KOS / TWN.** Identity mappings; all are contested-status units already
   present in the project's 201. No border or ownership decision is made by the parser; the
   data follows NE. Flagged for awareness, not for a mapping change.
4. **TUV (Tuvalu).** Real country absent from the 201. Excluding it means the new dataset has
   no Tuvalu regions; adding it changes the game's win condition (201 → 202) and is out of
   scope for D16. Recommend a separate country-list decision. Flagged.
5. **Dependency inflation.** 44 dependency codes are merged into parents (GBR 280, FRA 121,
   USA 73). This preserves the current project policy, but it means "regions per country" is
   not meaningful for those parents until Leg 2's min-size policy runs. Decide in Leg 2
   whether remote dependencies should be dropped rather than merged (they have no population
   centres and would mostly merge anyway).
6. **UK bases / Guantanamo / Baikonur / Spratly.** See §5.2. Recommend exclude; a human who
   wants them must choose an owner.

No mapping was silently decided: identity, alias, dependency and exclusion are all explicit
constants in the parser, and every excluded/sensitive case is listed above.

---

## 6. Geometry survey — the two real risks

### 6.1 Polygon holes (enclaves)

**Counts:** 1:10m source has **111 inner rings across 94 features**. In the mapped dataset
(excluding ESB Dhekelia) that is **110 holes across 93 features**. 1:50m has 2 (Krasnodar,
New South Wales) because it only covers 9 countries.

**Every hole is an enclave, not a lake.** A representative point of all 111 holes falls
inside another admin-1 feature. Examples (hole area in deg²):

| Host feature | Enclave inside the hole | Hole area |
|---|---|---:|
| RUS Krasnodar | Adygey | 0.9069 |
| KAZ Qyzylorda | KAB Baykonur lease | 0.7548 |
| MNG Töv | Ulaanbaatar | 0.4809 |
| MNG Selenge | Darhan-Uul | 0.4507 |
| AUS New South Wales | Australian Capital Territory | 0.2334 |
| UKR Kiev | Kiev City | 0.2077 |
| DEU Brandenburg | Berlin | 0.1177 |
| HUN Hajdú-Bihar | Debrecen | 0.0902 |
| ITA Roma | Vatican | ~0.000001 |

The project schema has **no hole representation**: each ring is independently filled and
triangulated (`Geometry2D.triangulate_polygon` in the globe/2D renderers). Adding an inner
ring as a separate polygon fills it; there is no winding/hole convention.

**Options and evidence:**

- **Drop holes (used by the provisional dataset).** Simple, no triangulation risk; the host
  region overlaps its enclave. This is consistent with the current dataset, which already
  has full ITA↔VAT, ITA↔SMR and ZAF↔LSO overlap. It is visibly harmless at world zoom, but
  it breaks subnational picking/selection inside the enclave: `map_2d.get_subnational_region_at_pixel`
  returns the first matching region, so Rome could win over Vatican depending on JSON order.
- **Keyhole rings (recommended for Leg 2).** Join outer and inner rings with a zero-width
  slit into one simple ring; `is_point_in_polygon` then correctly excludes the hole and the
  area is exact. A temporary Godot probe over all 94 hole hosts found:
  - 94/94 outer rings triangulate;
  - **92/94 multi-hole keyhole rings triangulate** (the exceptions are MOZ Niassa and BEL
    Flemish Brabant, where the nearest-point bridge self-intersects; a better bridge search
    fixes them);
  - 94/94 hole representative points are outside the keyhole and 94/94 host points are inside;
  - the 2D pixel path's `clean_pixel_polygon` (0.2 px) + `simplify_polyline` (0.15 px) is the
    weak spot: 91/94 triangulate and 92/94 preserve the hole, with ITA Roma (Vatican) and BMU
    St George's filling their tiny holes after cleanup. Those are sub-pixel enclaves; a
    Leg 2 fix is either a keyhole-aware cleanup or a drop/priority rule for the handful of
    tiny remnants.
- **Reverse-winding hole ring.** Not viable: the renderers fill every ring; winding is not
  read as a hole signal.

**Recommendation:** implement keyhole rings in Leg 2 for holes above a small size threshold
(≥0.01 deg², ~90% of holes), with a documented drop/priority fallback for sub-pixel enclaves;
keep the provisional dataset's drop behaviour until then. The 93 host regions affected are
listed by the parser stats. This is the only option that preserves exact admin-1 geometry
without changing the schema or game renderers.

### 6.2 Antimeridian

**NE representation:** NE splits at ±180 into MultiPolygon parts; it does **not** use
longitudes outside ±180 (verified: 0 out-of-range coordinates at either scale). At 1:10m,
7 features have a total bbox spanning >180° because their parts sit on both sides of the
dateline: **USA Alaska, RUS Chukchi, FJI Eastern, FJI Northern, KIR Kiribati, ATA Antarctica,
ATA unnamed minor island**. Only **one ring** literally spans the seam: the main **ATA
Antarctica** ring (bbox −180…180, latitude −90…−63.2); it is a polar ring, not a normal
dateline crossing. 1:50m has 1 such feature (RUS Chukchi), no such ring.

**Game handling already present:** `map_2d.split_polygon_at_meridian`, `vector_map_2d._split_at_meridian`
and `globe_vector_map._split_at_meridian` unroll and split rings by consecutive longitude
jumps; `map_2d.split_polygon_at_meridian` explicitly skips ATA (polar case);
`regenerate_regions_v11.gd::_dissolve` refuses to union any ring whose bbox spans >180° and
falls back to multi-polygon appends (lines 559–572). The parser therefore **keeps NE's split
parts as separate rings** and does not normalize longitudes or add 360° offsets. The only
special case is `center_2d` for the ATA ring (vertex mean instead of the dateline centroid).

**Recommendation:** no change needed for Leg 2; preserve NE's split representation, keep the
ATA polar special case, and verify the existing `_split_at_meridian`/`_dissolve` fallbacks
when the new adjacency/merge pipeline runs. Do not "fix" the dateline by merging parts.

### 6.3 Degenerate rings, slivers, self-intersections

- **Degenerate rings (<4 positions / <3 unique points): 0** at both scales. The parser still
  drops anything that becomes degenerate after rounding, and `--check` rejects <3-point rings.
- **Duplicate consecutive vertices: 45 features at 1:10m, 0 at 1:50m.** The parser removes
  them before writing (that is why the provisional 8,510 rings all pass the duplicate check).
- **Tiny slivers:** 534 features <0.005 deg² (the old speck threshold), 761 <0.01, 1,614
  <0.1, 3,388 <1.0 in the 1:10m source. These are overwhelmingly islands/atoll fragments;
  Leg 2's min-size policy and a local sliver floor must absorb them. 1:50m has only 2/3/9/31
  below those thresholds — but that is because it is a subset, not because it is cleaner.
- **Self-intersections:** one source feature fails Shapely validity at both scales:
  **BRA Goiás** (`ring self-intersection at −47.302482, −16.040054`). The parser does not
  silently "fix" it; the renderer's `offset_polygon` fallback is the existing safety net.
  (A Godot triangulation probe of the provisional output did not list Goiás, so the rounding/
  dedupe pass happened to make it triangulable; still worth a Leg 2 validity cleanup.)
- **Triangulation probe (provisional output, direct `Geometry2D.triangulate_polygon`, no
  renderer fallbacks): 21 of 8,510 rings fail (0.25%).** 20 of the 21 are tiny islands
  <0.002 deg²; the one large failure is **DNK Sermersooq** (107.8 deg², 4,534 points) — likely
  an ear-clipping limit/self-intersection, and a candidate for simplification in Leg 2.
  Baseline for comparison: the current 893-region dataset has 18 failures in 2,464 rings
  (0.73%), including much larger rings (Greenland NE 383.6 deg², Russia NW 151.8 deg²). The
  new source is therefore **not a triangulation regression**; Leg 2 should still grep
  `TRIANGULATION_FAILED` and simplify Sermersooq/small islands.

---

## 7. Scale recommendation

**Carry 1:10m into Leg 2. Do not use 1:50m.** The deciding fact is coverage, not aesthetics:

| | 1:10m | 1:50m |
|---|---|---|
| Features | 4,596 | 294 |
| Countries represented | 251 admin-1 codes | **9** |
| Project countries covered | **201/201** | 9/201 |
| Raw file size | 40.7 MB (uncommitted) | 2.3 MB (committed) |
| Holes / hole features | 111 / 94 | 2 / 2 |
| Median true area | 0.273 deg² | 8.196 deg² |
| Sliver density <0.005 deg² | 534 (11.6%) | 2 (subset, not comparable) |

1:50m admin-1 is a cartographic subset for nine large countries; it cannot satisfy "every
one of the 201 countries maps to ≥1 region". 10m is the only complete layer. Its sliver
density is high but that is exactly the input D16's population/urban-centre min-size policy
and D6/D15 criteria are designed to reduce; the provisional 4,590 regions are a source, not a
target count. The current 893-region dataset stays authoritative until Leg 2 regenerates.

**Open sizing question for Leg 2:** the 1:10m source is ~5× the current region count. The
min-size merge must remove roughly 80% of features to reach the 750–900 band. The H1c hook
(population ≥250k AND urban centre ≥250k) was tuned against 938 area-merged regions; it must
be re-tuned against real admin-1 sizes, where a unit can be a city district of 50 km² or a
Saharan province of 500,000 km². This is the main analytical risk of Leg 2.

---

## 8. What Leg 2 must decide (and what is deliberately left open)

1. **Hole policy:** implement keyhole rings (recommended) vs keep drop; fix the 2 lon/lat
   bridge failures and the 2–4 pixel-path tiny-hole cases.
2. **Dependency policy:** keep the 44 dependency mappings under parents (GBR 280, FRA 121,
   USA 73) or drop remote dependencies before the min-size merge.
3. **Min-size policy:** re-tune H1c against real admin-1 sizes; decide the urban-centre /
   population thresholds and the sliver floor; target the 750–900 band.
4. **Sensitive mappings:** confirm KAS display name, PSX→PSE alias, and the contested-status
   identities (CYN/SOL/SAH/KOS/TWN) — the parser does not decide these politically.
5. **Tuvalu:** keep excluded (201 stays 201) or add a 202nd country in a separate change.
6. **Region IDs/save migration:** ids are deterministic for this snapshot; regenerate
   `region_id_map.json` against the new set and run the save-migration probe.
7. **Per-country cap / performance:** USA/RUS/CHN/IND style counts will be much larger before
   merging; re-check the 120 ms streaming invariant after the gated regeneration.

---

## 9. Reproduce and verify

```powershell
# From E:\Projects\idk-demo\new-game-project
python parse_ne_admin1.py --check     # validates SHA-256 + schema + 201/201 coverage; no writes
python parse_ne_admin1.py             # writes the provisional JSON (gitignored)

# From repo root, the required smoke test (authoritative 893-region data unchanged)
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
& $g --headless --log-file E:\Projects\idk-demo\d16_leg1.log --path new-game-project --quit-after 3
```

**Verification results:**
- `parse_ne_admin1.py --check` → exit 0, `CHECK|OK|regions=4590|projects=201/201`, SHA-256
  verified for both 1:10m snapshots.
- Provisional Godot probe → 4,590 regions / 201 parents / 8,510 rings, 0 schema errors,
  0 out-of-range centers, 0 out-of-range coordinates, 21 direct-triangulation failures
  (0.25%; details §6.3), 1 antimeridian ring (ATA).
- Smoke test → exit 0, no `SCRIPT ERROR`, `Loaded 201 countries`, `Loaded 893 subnational
  regions`, `Loaded 174 capital cities`, neighbor cache 201 entries. The authoritative
  dataset is untouched.

---

## 10. Bottom line for the human

- **Data:** 1:10m admin-1 accepted as the D16 source (4,596 features, 251 admin-0 codes,
  4,590 regions after exclusions); 1:50m is a 294-feature/9-country subset, unusable as a
  global source. 1:10m snapshots are uncommitted/gitignored with URL + SHA-256; 1:50m pair
  committed.
- **Crosswalk:** 201/201 covered; 245 codes mapped (identity/alias/dependency), 6 excluded;
  the only true dataset gap is Tuvalu (not in the 201), plus the KAS name mismatch and the
  contested-status identities flagged above.
- **Holes:** 111 inner rings across 94 features, all enclaves. Drop is safe and used
  provisionally; **keyhole rings are the recommended Leg 2 handling** (92/94 proven, with
  two bridge repairs and a tiny-hole pixel-path caveat).
- **Antimeridian:** NE splits at ±180; 7 features have parts on both sides, only the ATA
  polar ring spans the seam. Keep as-is; the existing split/fallback code handles it.
- **Provisional dataset:** `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json`,
  **4,590 regions**, uncommitted/non-authoritative.
