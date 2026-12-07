# B1 Data Sourcing Report — Modern Population & Resource Endowments

Date: 2026-12-07 · Status: research report; **implemented in alpha.41 — see §10** ·
Scope: Milestone B1 (ROADMAP.md) — population per country/region (~2020s, D7/D9) and
oil/coal/iron/industry endowments per country/region (D8).

Conventions followed: pipeline is a reproducible script emitting JSON into
`new-game-project/assets/`, same pattern as `parse_svg.js` / `parse_svg_v2.js`.
Join keys verified against the current assets:

- `assets/world_regions.json` — 201 entries, keyed by ISO-3 (`"AFG": {id, polygons, ...}`), polygons in geographic lon/lat.
- `assets/world_regions_subnational.json` — 938 entries, keyed `"XXX-n"` (e.g. `"AFG-1"`), fields: `center_2d`, `id`, `name`, `parent_country` (ISO-3), `polygons`. **These are area-merged consolidations, not real admin-1 units.** Their geometry descends from `download_subdivisions.js`, which pulls `raphaellepuschitz/SVG-World-Map` (`world-states-provinces.svg`) from GitHub — a third-party SVG of unknown license (see licensing risks §7).

---

## 1. Recommended stack (one line per field)

| Field | Primary source | Why |
|---|---|---|
| Country population (~2020s) | **Our World in Data mirror of UN WPP** (CC BY 4.0) with **World Bank API `SP.POP.TOTL`** (CC BY 4.0) as cross-check | Both key natively on ISO-3; OWID/WPP gives true mid-year 2020s estimates; WB is the easiest scripted feed |
| Subnational population | **Area-share approximation** normalized to country totals (Option B, §4) | 938 regions are consolidations; exact admin-1 aggregation needs GIS work we shouldn't do before the D6 region rework decides the region count |
| Oil (production / reserves) | **OWID oil datasets** (Energy Institute / BP / OPEC-derived, CC BY 4.0) | Clean ISO-3 join, redistributable; Energy Institute Stat Review is the source of record but its terms need verification before redistribution |
| Coal + iron ore (production / reserves) | **USGS Mineral Commodity Summaries** (annual, Jan) | Single source for both commodities, production *and* reserves by country, ~200 countries, US-government material generally public domain |
| Industrial capacity proxy | **World Bank `NY.GDP.MFCT.CD`** (manufacturing value added, constant 2015 US$) | Direct ISO-3 join via API, CC BY 4.0, universally comparable |

---

## 2. Per-field dataset evaluation

### 2a. Country-level population (modern, ~2020s)

| Candidate | URL | Coverage | License / redistribution | Format | Join key | Cadence | Scripting ease |
|---|---|---|---|---|---|---|---|
| **UN WPP 2024 (recommended via OWID)** | https://population.un.org/wpp/ · mirror: https://ourworldindata.org/grapher/population (GitHub: https://github.com/owid/owid-datasets) | All UN member states + territories, 1950–2100 (2024 revision: estimates to 2024, projections after) | UN terms require attribution; **use the OWID mirror (CC BY 4.0)** to make in-game redistribution unambiguous | CSV / XLSX | ISO-3 alpha present in WPP CSVs; OWID CSV keyed by ISO-3 code | WPP revised biennially; OWID auto-refreshes from it | Easy: plain CSV, one row per country-year |
| **World Bank API `SP.POP.TOTL`** | https://data.worldbank.org/indicator/SP.POP.TOTL · API: `https://api.worldbank.org/v2/country/all/indicator/SP.POP.TOTL?format=json` | ~200 economies, annual, lags 1–2 years (latest ≈ 2023/24) | World Bank Data Catalog terms: **CC BY 4.0** (verify current text before shipping) | JSON API (also CSV) | **Native ISO-3** (plus special aggregate codes like `IBT`, `WLD` to filter out) | Annual, refresh ~Sep–Oct | Easiest: one HTTP GET, no parsing beyond JSON |
| Natural Earth population | https://naturalearth.org | Global, static estimates | Public domain | Shapefile/GeoJSON | ISO-3 native | Occasional releases | Easy but **stale/rough — not suitable as primary** |
| National statistical offices | many | Best-in-class per country | Varied, mostly attribution | Varied | Varied | Varied | Poor: 201 different formats |

**Pick:** OWID/WPP mirror for the authoritative ~2020s mid-year counts; World Bank API as automated cross-check and for indicators where WPP has no coverage. Note WB lacks some of our 201 entities (e.g. Kosovo, Western Sahara, Palestinian territories are coded specially or absent) — see §8 risks; the SVG-derived 201 list must be reconciled against source coverage once.

### 2b. Subnational / admin-1 population

| Candidate | URL | Coverage | License | Format | Join key | Cadence | Ease |
|---|---|---|---|---|---|---|---|
| **WorldPop constrained/unconstrained counts** | https://www.worldpop.org/ · https://hub.worldpop.org | Global 100 m raster, 2000–2020 (annual) | **CC BY 4.0** (verify hub terms) | GeoTIFF | Spatial (needs zonal stats vs polygons) | Every few years | Medium: needs Python GeoTools (rasterio/geopandas) |
| **GHSL (EU JRC) R2023** | https://ghsl.jrc.ec.europa.eu/ (now human-settlement.emergency.copernicus.eu) | Global gridded population + built-up, 1975–2030 | CC BY 4.0 (registration) | GeoTIFF/CSV | Spatial | Annual-ish | Medium |
| Natural Earth admin-1 boundaries | https://naturalearth.org | ~2,700 admin-1 units, attribute-rich | **Public domain** | Shapefile/GeoJSON | `adm0_id` → admin-0 → ISO-3 | Occasional | Easy geometry, **no population attribute** |
| GADM | https://gadm.org | Finest admin boundaries | **NOT commercial-friendly; research use only, redistribution restricted** | Shapefile/GeoJSON | GID_0 = ISO | — | **Avoid — licensing trap** |
| Eurostat NUTS 3 | https://ec.europa.eu/eurostat | Europe only | Re-use policy, attribution | CSV/GeoJSON | NUTS codes → ISO-3 | Annual | Europe-only; partial patchwork |

**Pick:** none as a direct drop-in — our regions aren't real admin-1 units, so see §4. WorldPop is the right *upgrade path* dataset; Natural Earth admin-1 is the right *boundary* dataset for that path (public domain, no GADM risk).

### 2c. Resource endowments — oil

| Candidate | URL | Coverage | License | Format | Join key | Cadence | Ease |
|---|---|---|---|---|---|---|---|
| **OWID oil production / proven reserves** (derived from Energy Institute, BP, OPEC, company reports) | https://ourworldindata.org/grapher/oil-production-by-country · https://ourworldindata.org/grapher/proven-oil-reserves | ~100+ producers, annual to ≈2022–23 | **CC BY 4.0** | CSV (grapher download) | ISO-3 native | Follows upstream sources | Easy CSV |
| Energy Institute Statistical Review of World Energy | https://www.energyinst.org/statistical-review | Source of record; oil/coal/gas/electricity, ~130 countries | **Terms unverified — likely restricts commercial redistribution; check before use** | XLSX | Country names → crosswalk | Annual (Jul) | Medium |
| OPEC Annual Statistical Bulletin | https://www.opec.org | OPEC members only | Restrictive, member-oriented | PDF/XLSX | Country names | Annual | Partial coverage only |
| CIA World Factbook (proven reserves) | https://www.cia.gov/the-world-factbook/ | Broad | **US public domain — safe** | HTML/scraped | Country names | Stale (mostly 2010s data) | Poor: scraping |

**Pick:** OWID oil datasets (CC BY 4.0, ISO-3 native). Fall back to CIA Factbook (public domain) for countries OWID lacks. Avoid IEA/EI-derived feeds unless terms are confirmed in writing.

### 2d. Resource endowments — coal & iron ore

| Candidate | URL | Coverage | License | Format | Join key | Cadence | Ease |
|---|---|---|---|---|---|---|---|
| **USGS Mineral Commodity Summaries** | https://www.usgs.gov/centers/national-minerals-information-center/mineral-commodity-summaries | Coal + iron ore: world mine production by country **and** reserves by country, ~200 countries, annual (Jan) | US-government work — generally public domain; **check each table for third-party-sourced rows** | XLSX (and PDF) | Country names → crosswalk | Annual, January | Medium: XLSX parsing + name crosswalk |
| IEA coal statistics | https://www.iea.org/data-and-statistics | Excellent | **IEA terms prohibit commercial redistribution without permission — avoid** | Varied | Country names | Annual | Medium but licensing-blocked |
| OWID coal/iron mirrors | https://ourworldindata.org/ | Subset of upstream | CC BY 4.0 | CSV | ISO-3 | Follows upstream | Easy but thinner than USGS |

**Pick:** USGS MCS as the single source for coal and iron ore (production + reserves in one workbook). Maintain a static `country_name_to_iso3.json` crosswalk (UN M49 standard names cover ~99% of USGS rows).

### 2e. Industrial-capacity proxy

| Candidate | URL | Coverage | License | Format | Join key | Cadence | Ease |
|---|---|---|---|---|---|---|---|
| **World Bank `NY.GDP.MFCT.CD`** (manufacturing value added, constant 2015 US$) | https://data.worldbank.org/indicator/NY.GDP.MFCT.CD | ~180 economies, annual, lags ~1–2 yrs | CC BY 4.0 | JSON/CSV API | **Native ISO-3** | Annual | Easiest |
| World Bank `NY.GDP.MFCT.ZS` (% of GDP) | same family | Same | CC BY 4.0 | JSON/CSV | Native ISO-3 | Annual | Easiest — useful as a secondary normalization |
| UNIDO INDSTAT / CIPIND | https://stats.unido.org | Manufacturing VA by country | UNIDO portal terms — verify | CSV/Excel | M49 → ISO-3 | Annual | Medium |

**Pick:** WB `NY.GDP.MFCT.CD` as the industry-level number; optionally also store `NY.GDP.MFCT.ZS` so the game can derive "industry intensity" independently of country size.

---

## 3. Join strategy

1. **Country level (trivial):** OWID/WPP CSV and World Bank API both key on ISO-3 alpha → direct dictionary lookup into `world_regions.json` keys (verified: file is keyed by ISO-3).
2. **Name-keyed sources (USGS, EI, CIA):** one static, human-reviewed `assets/data_sources/country_name_to_iso3.json` mapping UN M49 / common English names → our 201 ISO-3 codes. The script fails loudly on unmapped rows (never silently drops a country).
3. **Coverage gaps:** our 201 list comes from an SVG map and may include entities no statistical source covers (Kosovo, Western Sahara, Northern Cyprus, Somaliland, etc.). Pipeline emits a `coverage_report.json` listing every ISO-3 with missing fields; missing fields get an explicit `null` + manual-override table (committed, reviewed) rather than invented numbers.
4. **Reproducibility:** commit raw source snapshots (CSV/XLSX) under `assets/data_sources/raw/` so regeneration is offline and deterministic; the script writes `meta.generated_at`, `meta.reference_year`, and per-source version strings into the output.
5. **Implementation shape:** one Python script (e.g. `new-game-project/generate_world_stats.py`) — `requests` for WB API, `openpyxl`/`pandas` for USGS XLSX, plain CSV for OWID. (A Node version is possible for the API parts to match `parse_svg.js`, but XLSX handling tips it to Python; both are fine per AGENTS.md.)

---

## 4. The subnational join problem (honest assessment)

Our 938 regions are **area-merged consolidations** — they do not correspond to any real admin-1 unit, and their geometry comes from a third-party SVG, not from official boundary data. Two honest options:

### Option A — spatial aggregation of real admin-1 statistics
Take real admin-1 boundaries (Natural Earth admin-1, public domain) + a population surface (WorldPop 100 m raster, CC BY 4.0), run zonal statistics / polygon intersection (Python `geopandas` + `rasterio`), and sum populations falling inside each of our 938 consolidated polygons.

- **Pros:** genuinely accurate subnational population; respects real settlement concentration (Cairo stays in Cairo, not smeared over the Sahara); one dataset serves country *and* region consistently.
- **Cons:** real GIS work — polygon intersection, multipart/sliver handling, antimeridian, projection care (our coords are lon/lat degrees), validation against country totals; adds Python GeoTools dependency to the pipeline; days of effort plus ongoing maintenance.
- **Fatal timing issue:** the B1 region-rework report (D6) may *change the 938-region dataset itself* ("decide count after seeing the report"). Investing in heavy geo alignment before that decision risks throwing the work away.

### Option B — area-share approximation (recommended)
Compute each region's area from the polygons we already have (project lon/lat to an equal-area basis — e.g. scale longitude by cos(latitude) at the region centroid, or use a Lambert equal-area formula), take each region's share of its parent country's area, and distribute the country's WPP population across regions by that share.

- **Pros:** zero new geo dependencies; fits the existing script pattern exactly; **guarantees region sums equal country totals** (country-level D7 gameplay stays exactly consistent with the authoritative population data); trivially regenerable when the region set changes after the D6 report.
- **Cons:** ignores settlement concentration — region populations will be wrong in absolute terms for densely-clustered countries (Egypt, Japan, UK); a region's population ≈ area × national density, which is a coarse prior, not a measurement.

### Recommendation: **Option B for B1**, with Option A documented as the upgrade path.
Reasoning: (1) D7's gameplay uses population as manpower and tax base — what matters most is *country-level* correctness plus plausible *relative* region variation, and area-share delivers both; (2) the region dataset itself is about to be reworked per D6/B1, so geo-alignment investment is premature; (3) it keeps the pipeline dependency-free and reproducible. If playtests show region-level realism matters (e.g. AI region targeting, occupation yields), upgrade to WorldPop zonal statistics against Natural Earth admin-1 — the asset schema below carries `population_share` and `area_deg2` so the swap is a pure data replacement, no schema change.

Optional cheap refinement within Option B: weight area shares by a per-country "effective density prior" (e.g. damp shares in hyper-arid/high-latitude regions using a coarse land-cover mask), but keep it out of B1 unless needed.

---

## 5. Proposed asset schema sketch

New file `new-game-project/assets/world_stats.json` (generated; do not hand-edit), keyed alongside existing assets:

```jsonc
{
  "meta": {
    "generated_at": "2026-12-07T00:00:00Z",
    "reference_year": 2024,
    "sources": {
      "population": "OWID/WPP 2024 (CC BY 4.0)",
      "oil": "OWID oil production/reserves (CC BY 4.0)",
      "coal_iron": "USGS Mineral Commodity Summaries 2026",
      "industry": "World Bank NY.GDP.MFCT.CD (CC BY 4.0)"
    },
    "coverage_report": "coverage_report.json"
  },

  "countries": {
    // key = ISO-3, matches world_regions.json keys 1:1
    "DEU": {
      "population": 83200000,            // WPP mid-year 2024 — D7 manpower pool + tax base
      "oil":    { "production_tpa": null, "reserves_bbl": 140000000 },   // null = not a producer / no data
      "coal":   { "production_tpa": 110000000, "reserves_tonnes": 3600000000 },
      "iron_ore": { "production_tpa": null, "reserves_tonnes": 2400000000 },
      "manufacturing_value_added_usd": 520000000000,  // constant 2015 US$ — D8 industry proxy
      "manufacturing_share_pct": 18.4                     // NY.GDP.MFCT.ZS, optional secondary
    }
  },

  "regions": {
    // key = "XXX-n", matches world_regions_subnational.json keys 1:1
    "DEU-1": {
      "population": 4100000,             // Option B: area_share × country population
      "area_deg2": 12.4,                 // equal-area-projected region area (audit/normalization)
      "population_share": 0.049,         // share of parent country population
      "resource_hints": {                // optional D6/B1 merge-criteria inputs
        "oil": 0, "coal": 1, "iron_ore": 0, "industry": 2
      }
    }
  }
}
```

Notes:
- Units are declared per field (`_tpa`, `_bbl`, `_tonnes`, `_usd`) — no magic units in game code (AGENTS.md convention).
- `null` means "no data / not a producer" — the game's economy rule must treat it explicitly (B1 code work), and `coverage_report.json` lists every such gap for review.
- Region resource hints are coarse (0–2 ordinal) derived by intersecting USGS mine-location context later if needed; B1 can ship them as country-level broadcast or omit.
- Existing assets are untouched; this is a purely additive file, loaded next to `world_regions*.json` in the same style.

---

## 6. Alternatives summary table

| Field | Recommended | Alt 1 | Alt 2 | Rejected |
|---|---|---|---|---|
| Population (country) | OWID/WPP mirror (CC BY 4.0) | World Bank API (CC BY 4.0) | Natural Earth (PD, stale) | National stats offices (201 formats) |
| Population (region) | Area-share approx. (§4B) | WorldPop zonal stats (§4A, upgrade path) | GHSL | GADM-based (license) |
| Oil | OWID (CC BY 4.0) | CIA Factbook (PD, stale) | Energy Institute (terms unverified) | OPEC ASB (partial), IEA (license) |
| Coal / iron | USGS MCS (PD-ish) | OWID mirrors (CC BY 4.0, thinner) | — | IEA (license) |
| Industry | WB `NY.GDP.MFCT.CD` (CC BY 4.0) | WB `NY.GDP.MFCT.ZS` | UNIDO INDSTAT (terms verify) | — |

PD = public domain.

---

## 7. Licensing notes (explicit risks)

**Safe to redistribute in a (commercial) game with attribution:**
- World Bank Open Data — CC BY 4.0 (Data Catalog terms; re-read the current text before shipping).
- OWID datasets — CC BY 4.0 (their standard license; covers the WPP, oil, and WB-derived mirrors).
- WorldPop / GHSL — CC BY 4.0 (verify hub terms at download time).
- Natural Earth — public domain.
- CIA World Factbook — US public domain.

**Attribution required, terms to verify:**
- UN WPP directly — UN terms require citation; using the OWID CC BY 4.0 mirror sidesteps ambiguity. Ship an in-game `CREDITS`/`ATTRIBUTION` file listing every source + license + reference year regardless.

**Avoid or get written permission:**
- **IEA** data — terms prohibit redistribution/commercial use without permission. Do not use.
- **Energy Institute** Stat Review — the source of record, but redistribution terms unverified; OWID already republishes its key series under CC BY 4.0, which is the clean route.
- **GADM** — research/non-commercial only, redistribution restricted. Common trap for map projects; do not use even though the boundaries are nice.
- **UNIDO** portal terms — verify before use.

**Provenance risk in existing assets:** `world_regions_subnational.json` geometry descends from `raphaellepuschitz/SVG-World-Map` on GitHub (via `download_subdivisions.js`). That repo's license is not documented in-repo — worth a one-time check; if it's unlicensed, the region geometry itself has a provenance question independent of the new data.

**Attribution hygiene:** CC BY 4.0 requires attribution *and* a link to the license; a static credits screen plus a `CREDITS.md` in `assets/` satisfies this for a game. Keep source URLs and retrieval dates in `meta` so attribution stays accurate across refreshes.

---

## 8. Open risks

1. **Coverage gaps vs our 201 ISO-3 list.** The SVG-derived country list may include entities absent from WB/WPP/USGS (Kosovo, Western Sahara, Northern Cyprus, Somaliland, etc.). Mitigation: `coverage_report.json` + committed manual-override table; decide per-entity whether to null-fill or approximate from the nearest covered entity.
2. **USGS name mismatches.** Country names in MCS tables differ from UN M49 in places (e.g. "Congo, Dem. Rep." vs "Congo, Rep.", former Yugoslav names). Mitigation: reviewed crosswalk + loud failure on unmapped rows.
3. **Data staleness.** USGS MCS lags ~1 year; OWID oil to ~2022–23; WB lags 1–2 years. Fine for a ~2020s game setting (D9), but pin `reference_year` per source in `meta` and document it.
4. **Region approximation realism (Option B).** Egypt/Japan/UK region populations will be area-dominated, not people-dominated. Acceptable for B1 per §4; revisit if playtesting shows it matters.
5. **License page volatility.** Several license texts (World Bank, WorldPop hub, EI) sit behind JS/Cloudflare and could not be fully verified in this session — re-verify each at pipeline build time and record the exact terms text in the credits file.
6. **Region dataset churn (D6).** The B1 merge-criteria report may change the 938 regions; the pipeline must regenerate cleanly from scratch (it will — it's a pure function of committed raw sources + region JSON).
7. **Units confusion.** Production (flow, tonnes/yr) vs reserves (stock, tonnes) must never be mixed in game formulas; schema declares units per field and the B1 economy rule should convert explicitly.

---

## 9. Suggested next steps (not done in this task)

1. Human sign-off on the stack (§1) and on Option B for subnational population (§4).
2. Verify the three "verify" license texts (World Bank terms, WorldPop hub, USGS per-table) and write `CREDITS.md`.
3. Build `generate_world_stats.py` + committed raw snapshots + `country_name_to_iso3.json`; emit `world_stats.json` + `coverage_report.json`.
4. Reconcile the coverage report against the 201-country list; fill the manual-override table.
5. Then (B1 code, separate task): wire population/resources into `state/rules/economy_rule.gd` per D7/D8.

---

## 10. Implementation update (2026-12-07, alpha.41)

The pipeline is implemented and has produced `assets/world_stats.json`, `coverage_report.json`,
`region_populations.json`, and `region_features.json`.

**Command** (from `new-game-project/`):

```powershell
python generate_world_stats.py --check      # validate against committed raw snapshots, no writes
python generate_world_stats.py --refresh    # re-download assets/data_sources/raw/, then build
python generate_world_stats.py              # build from committed snapshots
```

Raw snapshots, the reviewed override table, and attribution live in
`assets/data_sources/` (`raw/MANIFEST.json` records URL/retrieval/SHA-256). USGS MCS XLSX/PDF is no
longer needed: OWID's mirrors of EIA/USGS are ISO-3-native and cover coal/iron production and
reserves with better country coverage.

### Corrections to the research above

| Research item | Implemented reality |
|---|---|
| WB `NY.GDP.MFCT.CD` / `.ZS` | Those indicators no longer exist. Use **`NV.IND.MANF.CD`** (current US$) and `NV.IND.MANF.ZS`; the constant-2015 series `NV.IND.MANF.KD` is frozen/dead for major economies. |
| OWID `oil-production-by-country.csv`, `coal-production-by-country.csv` | Energy series (TWh). Use the `fossil-fuels.csv?...&metric=production_physical` endpoints for **m³/yr oil** and **tonnes/yr coal**. |
| Oil reserves | OWID/EIA `metric=reserves` returns **m³** (2021 vintage), converted to barrels at **6.28981 bbl/m³**. The doc's `proven-oil-reserves` slug 404s. |
| Coal reserves | Only in `fossil-fuels.csv?fuel=coal&metric=reserves` (tonnes, 2023); the minerals explorer has no coal reserves. |
| Iron ore | OWID/USGS mirror, **18 producing countries only**; absent rows mean "no USGS-listed mine", not a data gap. Production/reserves are 2025. |
| Country population | Use **`population-with-un-projections.csv`** (WPP 2024; 2024 projected column). `population.csv` stops at 2023 and lacks Western Sahara. |
| Subnational population | Implemented as **city-seeded + area-share residual**: Natural Earth 1:10m populated places (public domain) provide POP_MAX per region, the residual is distributed by cos-lat-corrected area, and integer rounding is assigned to the country's largest region so **Σ regions == country** exactly. |
| USGS name crosswalk | Not needed; every chosen feed is ISO-3 native. |

### Region features and the H1c hook

`region_features.json` carries `urban_center_pop` (largest Natural Earth city assigned to the
region) and `sites` (0 in B1 — no geo-coded mine/industry site dataset yet, so H2 stays inert).
The adopted hook re-run refined the analysis doc's H1 proxy to **H1c**: keep a region's
population-center status only when `population >= 250k` **and** `urban_center_pop >= 250k`.
With area-share-only populations the literal H1 protects 73 of the 84 region merges (938→928),
which nearly cancels V11; H1c is faithful to D6's "distinct population center" wording and lands
the regeneration at **893 regions**. See `b1-region-merge-analysis.md` §10 for the numbers.

### Current coverage (2026-12-07)

- 201 countries, 893 regions; 199 countries and 878 regions have positive population
  (ATA and KAS are 0 by design).
- Population reference year 2024; oil production 2025, oil reserves 2021; coal production 2024,
  coal reserves 2023; iron ore 2025; manufacturing VA latest available per country (2015–2025,
  2021 for USA/CAN/etc.).
- Known gaps: Taiwan manufacturing VA (WB has no TWN row; `industry_index` is null and the game
  treats it as 0), and a few WB population deltas >5% versus OWID (recorded in
  `coverage_report.json` but not auto-corrected).
- Manual overrides: ATA/KAS population 0; CYN/Northern Cyprus 382,836 (2021 census); SOL/Somaliland
  ~5.7M (2024 estimate). The two non-zero overrides are flagged for verification before shipping.
