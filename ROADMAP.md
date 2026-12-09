# Roadmap — Strategic World Conquest

Last updated: 2026-12-08 · Current version: **2.0.0-alpha.48**

> **New session? Read this file first.** It is the authoritative plan and supersedes
> `game_plan.md` / `game_plan_v2.md` (historical context). The locked decisions (D1–D14)
> are settled design — do not re-litigate them; open questions are listed at the bottom.
> Do not modify game code until the human assigns a specific task.

Two tracks, sequential:

- **Track A — Stabilize 2.0** (near-term): finish the alpha line, ship stable 2.0.0.
- **Track B — Modern grand strategy** (long-term): evolve toward the fluid-frontline vision,
  in gated steps.

History context: [game_plan.md](game_plan.md) (v1 story), [game_plan_v2.md](game_plan_v2.md)
(v2 vision — superseded where this doc disagrees). Open work items: `.devtool/features/`.

---

## 0. Locked decisions (2026-12-07 design review)

| # | Decision | Detail |
|---|---|---|
| D1 | **Starting-date scenarios deprioritized** | The 1985/Cold War experiment didn't land. No new scenarios in this plan. |
| D2 | **Split-province mechanics retired at frontline cutover** | A straight line cutting a country contradicts a fluid frontline. Keep splits working until the frontline system replaces them, then remove. |
| D3 | **Troops exist on the map as placeable units** | You position/move unit markers; combat auto-resolves along the frontline where opposing units meet. No full HoI-style micromanagement of every order. |
| D4 | **Unit visuals: NATO-style symbols** | APP-6-inspired branch glyphs (infantry/armor/artillery) with faction colors, sized by troop count. Reference: live war-map sites (DeepStateMap-style). |
| D5 | **Frontline is drawn between troop positions** | The contact line moves where troops push — a rendered consequence of unit presence, not an independent simulation. Visual reference: dashed contact lines on war-map sites. |
| D6 | **Region rework is gameplay-driven** | "Small" means *interchangeable for play* (no distinct population center, terrain, or resource site), not a raw area threshold. Current area thresholds (0.005 deg² discard — verified in code, the alpha.1 changelog's 0.2 figure is stale; 3.5 deg² merge, 12 deg² soft cap, 22/country cap) are provisional rendering conveniences, not design. |
| D7 | **Population is a real resource, modern-era (~2020s)** | Historically/currently accurate counts per country and region. Used as **both** manpower (recruiting pool, depleted by losses, occupation discount) **and** economy (tax base / income). |
| D8 | **Resources: real-world starting endowments** | Each country/region starts with actual oil/coal/iron/industry levels. Factions are unequal by geography. Getting what you lack means trade, diplomacy, or conquest. No more uniform passive ticks. |
| D9 | **Era: modern day (~2020s)** | Population and resource data target the modern era; matches the reference map's world. |
| D10 | **Dual visual language for units** | 2D Plan = management view (full NATO symbols, orders, merging). 3D globe = awareness view. One unit entity, two renderers — no gameplay divergence, one save format. |
| D11 | **3D representation is zoom-dependent** | World zoom: curved frontline contact line only (the sole war indicator). Zoomed into a region: simplified faction-colored shapes sized by strength, batched like `CapitalDots`. No full NATO glyphs on the sphere. |
| D12 | **Curvature arcs are visual only — for now** | Attacks draw great-circle arcs with impact flash; retreats leave fading trails. A real ranged missile mechanic (with travel time and impact) is a possible *future* milestone, not designed or scheduled now. |
| D13 | **Every country acts, with sparse reasoning** | Each country is its own actor; consideration set = neighbors + interest partners (edges from endowment scarcity, trade, threats). Reasoning is linear in interaction density, never O(n²). Kenya ignores Bulgaria unless an edge exists. |
| D14 | **Day/night clock = flavor + stagger, not a perf lever** | Local time derived from longitude (free — we have real coordinates). Night = slower economy, armies stay ready. Hooks: visible local time + economic pulse. Performance budget stays activity-based LOD. |
| D15 | **V11 merge criteria adopted (2026-12-07)** | Keep a region if: largest in country (K1) OR holds a capital point (K2) OR true area ≥ 5 deg² (K3) OR borders ≥ 4 same-country regions (K5) OR sole land contact with a neighbour (K6) → **854 regions** today (−9% vs 938), zero collapses. Dataset regeneration waits for the D7/D8 hook re-run (`region_populations.json` / `region_features.json`); expect ~750–900. Analysis: `docs/b1-region-merge-analysis.md`. **Implemented alpha.41:** the hook re-run refined H1 to **H1c** (region population ≥250k AND a real urban centre ≥250k, Natural Earth); literal area-share H1 nearly cancelled V11 (938→928), while H1c lands at **893 regions** with zero collapses and SYR 3→3. `assets/world_regions_subnational.json` regenerated; `region_id_map.json` handles old saves. |
| D16 | **Region source upgrade: Natural Earth admin-1 (2026-12-07)** | The subnational dataset switches from the consolidated third-party SVG (`world_subdivisions.svg`, undocumented license) to **Natural Earth admin-1** (4,596 real, *named* admin-1 units at 1:10m, public domain — the leg-1 survey of 2026-12-08 superseded the ~2,700 estimate; 1:50m admin-1 is a 9-country subset and unusable). Min-size policy (what stays independent vs merges into a neighbor): **population/urban-centre based** — a region stays if it has a real urban centre or population above threshold, else it merges; empty slivers absorb. D6/D15 merge criteria still apply on top of the new source. Motivation: alpha.41 proved the merge machinery works, but the source was never accurate — "how small is too small" was a rendering convenience, not a decision. Done as a **B1 amendment before B2** (units anchor to regions). **Adopted 2026-12-09 (leg 2g): raw admin-1 — 4,591 regions (4,590 atoms + KAZ-17 Baikonur), no merging/value-equalization; optimization deferred.** |
| D17 | **Forests: visual layer only; wood is not a resource (2026-12-08)** | Forests return for map realism as a baked cosmetic layer from real data (Natural Earth — the D16 source — or ESA WorldCover), scheduled **after** the D16 region swap so coverage keys off the new geometry. Wood is dropped as a stockpiled resource: the modern endowment set is settled at oil/coal/iron/industry (D8/D9), timber has no consumer (buildings are abstract levels, not material-based), and a fifth endowment would dilute the real-endowments story B4 trade depends on. If forests should ever matter mechanically, the hook is terrain (defense/entrenchment, concealment) — a B3 design question, not scheduled. |

### Planning decisions (2026-12-08 review)

- **Sequencing (2026-12-08 revision — human decision):** **D16 first.** The region-source
  upgrade is the gate for B2 and the largest pending change to the geometry/dataset layer;
  validating the 120 ms invariant against the new region count early is cheaper than rework
  later. The A1 remainder (attack confirm/undo, cross-ocean attack realism — palette drift
  stays on the UI card) is deferred and slots in alongside or after. The A2 simulation harness
  can be built during D16 waits. Final economy tuning waits for the post-D16 dataset.
- **Multiplayer:** real but best-effort — MP sync stays in scope for the A3 end-to-end
  playtest; B2/B3 design for MP without blocking on it.
- **Release ambition:** 2.0.0 stable is a personal milestone / portfolio piece, not a public
  store release. A3 keeps stability + save hardening; onboarding/tutorial is elevated
  (first impressions matter); store-readiness polish is not a gate.
- **Victory:** conquest of all 201 countries remains the win condition through 2.x; the B6
  design review (3.0-alpha) decides conquest vs. war-winning (open question #4 stays open).
- **D16 Checkpoint 1 (2026-12-08, leg-1 survey review):** source confirmed as **1:10m
  admin-1** (4,596 features / 251 codes / 4,590 mapped regions; crosswalk 201/201; 1:50m is
  a 9-country subset, unusable). Decisions: **keyhole rings** for the 111 enclave holes
  (≥ 0.01 deg², sub-pixel drop fallback, two bridge repairs); **dependencies stay under
  their parent** (min-size policy decides); **KAS keeps the project name "Siachen Glacier"**;
  **Tuvalu stays excluded** (201 unchanged); **PSX→PSE and contested identities
  (CYN/SOL/SAH/KOS/TWN) confirmed as implemented**. Survey: `docs/b1-d16-leg1-survey.md`.
  Next: leg 2a (keyhole + KAS override + hooks + criteria sweep) ends at **Checkpoint 2** —
  the human approves the criteria variant and final count; leg 2b (gated write + save
  migration + perf gate) follows.
- **D16 Checkpoint 2 — interim (2026-12-08):** leg 2a analysis complete and independently
  verified (keyholes clean: 0 bridge/area/exclusion failures; hooks generated for the
  candidate set; lead added a UTF-8 console fix to the parser). Two endpoints surfaced —
  band-compliant **884** (H1c ≥ 1.5M) vs policy-faithful **1,449–1,526** (H1c ≥ 250k); the
  small countries the human worried about (Baltics etc.) are *better* under 884 than today
  (today most are collapsed to 1 region). The human chose to **sweep the per-country city
  quota** (keep each country's top-N cities independent — the agent-endorsed better D6/D8
  fit, protects small AND mid-size countries like Romania/Thailand) before locking the final
  variant and count. Final count set at Checkpoint 2 after the sweep; leg 2b follows.
- **D16 Checkpoint 2 — FINAL (2026-12-08):** human approved **reality-first** — keep the
  Natural Earth admin-1 reality and fold only what hurts, with two exceptions (microstates/
  island nations stay 1 region; "too many small cities" are folded by a per-country top-N city
  quota). Locked variant: **K1 largest + K2 capital + K3 area ≥ 8 deg² + K6 sole land border +
  top-3 `urban_center_pop` quota, K5 off, isolated-speck absorb < 0.01 deg² → 1,086 regions**
  (leg 2b EXPECTED gate = **1086**). Protects the named mid-size losses (ROU 4, THA 3, NOR 5)
  and the small-country gains (14 countries at 1 region vs 93 today) while keeping large-country
  depth (USA 46, RUS 39, IND 15). **The 750–900 band is retired as a hard constraint**: it was
  an estimate from the old 938 dataset, and the real gate is the per-frame 120 ms chunk budget
  (chunks stay 24, so total count does not raise the frame spike — it only lengthens the one-time
  streaming window). Performance is expected safe by arithmetic (per-chunk flat, ~40 ms headroom)
  and is proven in leg 2b via `render_profile`; N and the area floor are re-runnable knobs for
  later "optimize after" iteration. Leg 2b (gated write + save migration + perf gate) follows.
- **D16 leg 2b outcome + leg 2c decision (2026-12-08):** leg 2b wrote the authoritative
  **1,086-region** reality-first dataset (independently verified: smoke loads 1,086 exit 0, save
  migration green — old saves remap to live regions + legacy defaults, economy/seam/2D-cache/
  keyhole/core probes green). **But the pixel-path (globe) 120 ms gate FAILS**: Natural Earth
  carries 3.21× the points of the old dataset (898,987 vs 280,118) in 1.09× as many regions, so a
  24-region chunk averages ~19.9k points (~63 ms) and **CAN-5 alone (38,303 pts) costs ~155 ms** —
  max chunk ~305–328 ms vs the 120 ms gate (vector path passes but sits at 93–105 ms, near the
  gate). The N/area-floor knobs cannot fix it (reducing the count *raises* points/chunk). **Decision
  (human): leg 2c = geometry-budget streaming, budget-cap only** — cap each frame at ~25k points
  (~80–97 ms, with margin for the measured 3.2–3.9 µs/point variance) and continue a heavy region's
  remaining rings across frames (`map_2d.gd` + `vector_map_2d.gd`); **no view-priority** (orthogonal
  to the gate; full globe frustum culling not worth it for a one-time build); keep the NE dataset
  as-is; re-run `diag_d16_chunk_budget.gd` + `render_profile` to confirm every frame < 120 ms with
  headroom. Decimation stays a later asset-size option, not a gate prerequisite.
- **D16 leg 2c outcome — gate PASSES (2026-12-08):** geometry-budget streaming implemented on both
  chunked subnational builders — `SUBNATIONAL_FRAME_POINT_BUDGET = 22000` source points/frame with
  ring-level continuation (`map_2d.gd`, `vector_map_2d.gd`); no view-priority, dataset unchanged.
  `diag_d16_chunk_budget.gd` PASS in six runs: pixel **max 90.0-97.0 ms** (43 frames, 2.90-3.02 s),
  vector **max 45.4-60.0 ms** (105 frames, 1.00-1.11 s) — every frame < 120 ms with 23-75 ms
  headroom. `render_profile` U10 43 frames / 3.06 s; cancellation/rebuild is byte-identical
  (`diag_d16_stream_interrupt`); smoke + all functional probes green. **B1 amendment complete —
  B2 (units) can begin**; the value-normalized merge leg follows (not a B2 blocker).
- **Region granularity refinement decided (2026-12-08):** play-testing surfaced over-detailed regions
  (UK = 20 regions incl. London boroughs at 0.0069 deg² + overseas territories as separate provinces;
  France similar). Region count already scales with country size (RUS 39 / CAN 11 / USA 46 / SVN 3),
  so a per-country cap is wrong — the problem is uneven value density (tiny specks beside huge regions
  within one country). Research (`docs/research/region_granularity_research.md`) confirms the Paradox
  answer is **value normalization + rollup + importance-weighted capacity, not a count cap**.
  **Decision (human): a value-normalized merge leg right after leg 2c**, tightly scoped — score each
  region (population + area + strategic position), merge the lowest-value sub-threshold specks into
  coherent neighbors (contiguous only, never across significant water, into the highest-value/largest
  neighbor, compactness-capped), tag overseas territories as exclaves with logistics penalties (kept
  geographically separate — no player-facing cluster bucket yet), normalize region size. **Deferred to
  B2:** the Cluster/District + Front rollup layers + importance-scored building slots. Guardrails:
  pragmatic border-respect (adjacency + no water-crossing + shape cap, not a terrain dataset); don't
  lump distant islands; timebox so it yields the polygon reduction + a clean dataset via
  `region_id_map` without delaying B2. Perf note: the merge's benefit is concentrated in dense areas
  (internal borders dropped) — it does NOT fix the heavy-region gate (leg 2c does).
- **Region granularity: merge-leg superseded by a proper rework (2026-12-08):** the value-normalized
  merge leg (leg 2d) was attempted, but diagnosis (`docs/region-rework-diagnosis.md`) traced the real
  defect **upstream** — leg 2b's kept criteria (`area ≥ 8 deg²` floor + longest-shared-border component
  collapse) discarded the NE admin-1 detail (source has TUR=81/ESP=52/ROU=42/FRA=121/GBR=280 features;
  the dataset kept 5/6/3/19/19), creating giant misnamed blobs (Konya = whole Turkey, Badajoz = whole
  Spain, Cluj = whole Romania, Rhône = metro France, Highland = whole UK). The merge leg is merge-only
  (cannot split blobs) and its guardrails preserved the London borough specks; it shaved 1,086→1,009
  without fixing the blobs. **Decision (human): a proper region rework supersedes leg 2d** — regenerate
  from the ~4,590-candidate NE admin-1 source with corrected kept criteria (preserve admin-1 detail) +
  true value-equalization INCLUDING blob splitting/size normalization + a metro rule (London → 1–3
  coherent metro regions, not protected specks). The 1,009 dataset is NOT shipped (stashed to
  `stash@{0}`; clean baseline `84fb13c` = 1,086; deeper recovery: `pre-leg2b-893` tag).
- **D16 leg-2g outcome — raw admin-1 adopted (2026-12-09):** the value-equalized 1,980-region
  candidate (leg 2e) is superseded by the human's decision to adopt the **raw** map Region Studio
  renders: **4,591 regions = 4,590 NE admin-1 atoms + KAZ-17 Baikonur**, no merging, no
  value-equalization, no simplification. Written through the new `--keep-all` staging → seal →
  hash-verified install path of `tools/regenerate_regions_v12.py`. Gates: 4,591/201/8,511 rings/
  1,285,398 points (exact Region Studio parity), 0 bad centres, 44/44 keyholed holes excluded
  (41 host regions locked, 0 ring changes), **A3 120 ms PASS** (vector 87.2–97.6 ms, pixel
  95.8–117.2 ms over six runs; worst headroom 2.8 ms), smoke exit 0 with the exact 4,591 count,
  save migration `SAVEMIG_PASS failures=0` (4,752/4,752 legacy ids resolve; reverse
  max-overlap/nearest owner for all 4,591), hooks sum 8,151,314,661, `world_adjacency.json`
  unchanged. `SPLITOPS_PASS` + `SEAM_DONE` (alpha.51 fix tested with the write), `B1ECON_PASS`,
  `V2DCACHE_PASS`. 21 source-inherited raw-ring triangulation failures retained/reported, none
  keyhole rings. **Optimization beyond the 120 ms gate and region-count reduction are explicitly
  deferred**; raw detail wins for now. Report: `docs/b1-d16-leg2g-write.md`.
- **D16 leg-2h outcome — country geometry parity (2026-12-09):** `world_regions.json` is now the
  **union of each country's adopted admin-1 regions**, so the 3D globe/2D Plan country land and
  borders share the state-border linework: **201 countries / 4,202 rings / 520,913 points**
  (old 98,738/1,642; area +0.0218%), written through the new
  `tools/rebuild_country_geometry.py` dry-run → staging → seal → hash-verified install flow.
  A **0.002° DNK-only clean** fixes the one real 3D regression (Greenland's 15,552-point union
  ring is rejected by Godot's triangulator; `diag_mesh_coverage` now shows only the pre-existing
  ATA polar shortfall). 2D Plan: **full-detail base-country fill/pick/hover** from the new
  `assets/world_country_2d.bin` offline cache (520,683 merc points / 2,646,837 indices; cache
  load 19–27 ms), streamed startup (max ~113 ms/frame) and phased assembly (fill 65–79 ms,
  border chunks 8–17 ms/frame, swap 37–62 ms; ~1.10 s cold, worst country ~101 ms). A
  conversion check confirms the country polygons equal the union of the installed regions
  (symmetric difference 0, Hausdorff 0 for RUS/GBR/UKR/CAN/USA/HRV). The 3,600-point cap
  remains only for dynamic split children; the dark base border keeps a 60k budget
  (RUS/USA/GBR/UKR full; CAN 60k) at 0.70 width under the full admin-1 border's 0.78, so it
  cannot fringe the state line. 2D texture capped at 2,000 points (1.05 s, `tri_empty=0`);
  live conquests stay immediate. `world_adjacency.json` **unchanged** — the geometry-derived
  graph adds 7 pairs (incl. balance-sensitive `RUS-USA`), deferred to a separate
  gameplay-reviewed leg. Gates: smoke, A3 (vector 100.1 / pixel 105.2 ms), mesh coverage,
  save migration, split seam, V2DCACHE, B1 economy and 32/32 2D-conquest checks PASS. Report:
  `docs/d16-country-parity.md`.

---

## Track A — Stabilize 2.0 (alpha.35 → 2.0.0 stable)

### Milestone A1 — Gameplay completeness (alpha.35–.40)

**Status (2026-12-07): diplomacy core SHIPPED** (alpha.35–37: opinion engine, war gating,
NAP/alliances, trade, sanctions, panel, white peace; verified 103/103, tick 0.097 ms;
kanban card closed). **Remaining A1 items:** palette-drift cleanup (`verify_palette.py`
still reports drift), attack confirm/undo, cross-ocean attack realism.

- **Diplomacy v1** (high-priority card), design locked 2026-12-07:
  - Hidden engine: **opinion** per ordered pair (−100…+100), drifts each tick; modifiers for
    attacks on allies/NAP partners, donations, trade deals, shared enemies, military threat,
    and a global aggression meter.
  - Visible statuses: Neutral / Hostile (< −50) / At War / NAP / Allied; top-bar icons +
    event toasts with accept/decline popups for received proposals.
  - **Hybrid war rules**: declared war required between factions; neutral countries stay free
    targets (not diplomatic actors in A1).
  - **Alliances = defense pact + AI coordination**: attacking a member declares war on both;
    AI coordinate attacks via the existing joint-attack logic.
  - Player actions: send money, money-only trade deals (income boost both sides), propose NAP,
    propose alliance, declare war, sanctions (income penalty), propose white peace.
  - **White peace** (added 2026-12-07 after A1 playtest — wars must not be total-or-death):
    either side ends a war at the status quo (no territory changes, back to Neutral, small
    opinion recovery). The AI accepts when at a disadvantage or not hostile; losing AIs also
    sue for peace via the proposal popup. Conditional peace/surrender stays deferred (B4).
  - Consequences: unprovoked aggression tanks opinion and, at a threshold, triggers defensive
    coalitions against the aggressor; breaking a NAP = large opinion hit + aggression spike.
  - AI: proposal acceptance from opinion + threat assessment + self-preservation (won't ally
    the leader); opinion-driven attack targeting; bands against aggressors.
  - **Deferred:** military access to B2 (needs units); resource-based trade to B1 endowments,
    depth in B4.
  - Implementation: `state/rules/diplomacy_rule.gd` as a `BaseRule` — not `main.gd`.
  - UI: diplomacy panel (faction list with opinion bars, action buttons, event log) plus
    top-bar status icons.
- **UI pass** (in-progress card): panel consolidation, finish palette-drift cleanup until
  `verify_palette.py` reports zero drift.
- Misclick protection: attack confirm/undo.
- Close still-applicable `game_plan.md` known issues (cross-ocean attack realism).

### Milestone A2 — Balance & onboarding (alpha.41–.50)

- Balance the existing economy (mobilization curve, fortification/industry costs) via
  headless full-game simulations.
- Difficulty tuning; AI uses the diplomacy decisions from A1.
- Tutorial/onboarding pass. **No new scenarios** (D1).

### Milestone A3 — 2.0.0-beta → stable

- Save/load hardening + migration tests across legacy formats.
- Performance gate: no single-frame stall > **120 ms** on any user-triggered path
  (`render_profile.gd`, wall-clock stopwatches, AGENTS.md §5). **Exception (2026-12-07):**
  the one-time-per-session first 2D Plan cold build (~0.4 s) is exempt behind a loading
  indicator; every subsequent entry and conquest must stay under the gate.
- `main.gd` decomposition into focused scripts.
- Co-op multiplayer playtested end-to-end.
- Cut **2.0.0 stable**.

---

## Track B — Modern grand strategy (2.1 → 3.0)

Order follows causality: **data → units → frontline → economy/diplomacy → actors → AI**.
Units must exist before a frontline can be derived from them (D3/D5), and the frontline
must exist before splits can be retired (D2).

### Milestone B1 — Data foundation & region rework (2.1.x)

**Status (2026-12-07): CODE SHIPPED in alpha.41.** `world_stats.json` pipeline (OWID/WPP 2024
population, OWID/EIA oil/coal, OWID/USGS iron, WB manufacturing VA, Natural Earth urban centres)
plus coverage report and hooks; V11c region rework (893 regions, zero collapses); D7 population +
manpower wired into recruiting/losses/occupation; D8 real per-country endowment yields replace the
uniform passive tick; headless `diag_b1_economy.gd` passes; core tests, diplomacy, buildings, split
seams and render profile all green. Region count is 893 (target band 750–900); over-22 countries
USA/RUS/CHN/IND accepted.

- **Modern data pipeline**: population per country/region (~2020s) and real-world resource
  endowments (oil/coal/iron/industry) per country/region, generated into `assets/` with a
  reproducible script (same pattern as `parse_svg*.js`). ✅
- **Population goes live** (D7): manpower pool for recruiting (losses deplete it; occupied
  enemy population yields at reduced efficiency) + tax income from owned population (admin
  floor + industry multiplier). ✅
- **Non-uniform resources** (D8): replace the uniform passive tick with per-region endowment
  yields; stockpiles accumulate per faction. ✅
- **Region rework** (D6/D15): criteria drafted and **adopted as V11** (D15); comparison reports
  in `docs/b1-region-merge-analysis.md` + `docs/b1-data-sourcing.md`; analysis tool
  `tools/analyze_region_merge.gd` (read-only). Regenerated in alpha.41 after dropping in
  `region_populations.json` / `region_features.json`: **893 regions** (V11c + H1c, zero
  collapses). The 12 capital-containment misses were fixed by a nearest-region fallback; SYR
  stays at 3 (all three hold urban centres under H1c); the 4 over-22 countries (USA 26, RUS 25,
  CHN 23, IND 23) are reported and accepted. ✅

**Execution model:** single writer by default — the legs are sequentially dependent and the core
edits touch shared annotated files. Optionally one subagent for the data-pipeline leg only, with
a strict file boundary (pipeline script + raw snapshots + crosswalk + coverage report +
`world_stats.json`), schema frozen from the report first; escalate to a subagent only if the data
leg becomes the bottleneck.

**Exit:** economy simulates unequal factions correctly in headless runs; region report reviewed.

**B1 amendment — region source upgrade (D16), required before B2:**
- Replace the subnational source: parse **Natural Earth admin-1** (public domain, ~2,700 named
  regions) into the project's lon/lat polygon format; regenerate adjacency from the new geometry.
- Apply the **population/urban-centre min-size policy**: a region stays independent if it holds a
  real urban centre or exceeds a population threshold (generalize the H1c hook; tune the
  threshold against the new region sizes); empty slivers merge into touching neighbours. D6/D15
  merge criteria still apply on top.
- Region population for the new set: area-share of country totals (documented upgrade path in
  `docs/b1-data-sourcing.md` §4B) until WorldPop zonal stats are worth the GIS work.
- Remap saves via the existing `region_id_map.json` machinery; re-run `analyze_region_merge.gd`
  and the economy/diplomacy/buildings/split probes; keep the 120 ms streaming invariant.
- **Exit:** ~2,700-source dataset settled at a reviewed count with named regions, zero save
  breakage, all probes green. Then B2 starts.

### Milestone B2 — Units on the map (2.2.x)

- Unit entity model in `state/`: anchored to a region/coordinate, troop count, branch type,
  organization/supply state (minimal fields only — auto-resolve needs little).
- **Dual rendering** (D10/D11): 2D Plan draws full NATO symbols (D4); 3D globe draws simplified
  faction-colored shapes only when zoomed into a region, batched via the `CapitalDots`
  MultiMesh pattern. At world zoom the globe shows no individual units.
- Placement and movement: pick up / move / merge formations (shift-merge from the backlog card).
- **Curvature action effects** (D12, visual only): great-circle attack arcs with impact flash
  and fading retreat trails on the 3D globe, via the existing `overlay_texture` pass.
- **Auto-resolve combat** (D3): where opposing units meet, resolve with the existing combat
  math behind a `BaseRule`; winners advance, losers retreat/destroy.

**Exit:** a scripted two-faction engagement plays out on the map without player micromanagement
of individual rolls.

### Milestone B3 — Fluid frontline (2.3.x)

- **Contact-line rendering** (D5/D11): draw the frontline between opposing unit positions,
  updated as units move — curved dashed line hugging the sphere in 3D (the only war indicator
  at world zoom), precise polyline in 2D Plan.
- **Partial regional control**: region output/manpower scales with the friendly side's share,
  derived from frontline position — reuse split/merge machinery internally as the transition
  path, then **remove the player-facing split mechanic** at cutover (D2).
- Entrenchment/withdrawal behavior emerges from unit states, not scripted tactics.

**Go/no-go:** playtest fun + 120 ms stall budget. If no-go, keep static borders as friction
lines and revisit; splits stay until then.

### Milestone B4 — Diplomacy & trade deepening (2.4.x)

- Trade of endowment resources between factions (the reason unequal geography matters).
- Opinion shifts from actions (trade, donations, border pressure); alliances with economic
  stakes; war declarations carry consequences (coalitions, opinion locks).
- Economic pressure as a weapon: sanctions/blockades on resource routes.

### Milestone B5 — Every country acts (2.5.x)

- **Sparse actor model** (D13): every country becomes an independent actor; consideration set =
  neighbors + interest partners (edges created by B1 endowment scarcity, trade links, threats).
  Reasoning iterates the sparse graph, never all pairs.
- **Performance disciplines:** staggered decisions (round-robin / per-country cooldowns),
  activity-based simulation LOD (active fronts decide every tick, quiet interiors every N ticks),
  per-frame event budget with coalesced conquest rebuilds.
- **Day/night clock** (D14): longitude-derived local time; night slows economy, war decisions
  continue. Hooks: visible local time in panels/toasts + economic pulse. Flavor/stagger only.
- **Exit:** full-world simulation at 4× speed within budget (new bench green); probe verifies a
  far-away country (e.g. Kenya vs Bulgaria) ignores unrelated actors unless an edge exists.

### Milestone B6 — AI & endgame (3.0-alpha)

- Strategic AI: allocation of recruiting/economy given endowments and population.
- Tactical AI: positions units to hold/push the frontline; attempts local superiority.
- Victory conditions re-examined against population/legitimacy (conquering 201 countries vs
  winning the war) — decide at 3.0-alpha design review.
- **Deferred option (not scheduled):** a real ranged missile mechanic with travel time and
  impact (D12). Revisit only once ground combat and the frontline are solid; until then the
  curvature arcs stay purely visual.

---

## Guardrails (both tracks)

- **Performance:** `tools/render_profile.gd` before/after every render/map/economy change;
  120 ms single-frame stall budget.
- **Architecture:** game logic as `BaseRule` subclasses in `state/rules/` with declared
  dependencies; `main.gd` shrinks, never grows.
- **Verification:** headless smoke test + one `tools/` diag probe per feature (probes are the
  regression suite).
- **AI scaling:** staggered decisions + activity-based LOD + per-frame event budget for
  conquest/rebuilds; worst-case "every country acts" tick benched in `render_profile.gd` at 4×.
- **Process:** `CHANGELOG.md` per change; kanban cards updated to match milestones.
- **Scope discipline:** each Track B milestone starts only when the previous passed its exit
  criteria; nothing from `game_plan_v2.md` is "on" until its milestone arrives.

## Open questions (to resolve at the start of each milestone)

1. ~~Region-count outcome after the B1 merge-criteria report~~ — resolved alpha.41: **893 regions** (V11 + H1c, zero collapses); see D15 and `docs/b1-region-merge-analysis.md` §10.
2. How units path across regions on the globe vs the 2D Plan (straight-line vs corridor).
3. Save format for units/frontlines; multiplayer sync scope for B2–B3.
4. Victory condition redesign (B6): conquest vs war-winning.
5. ~~Data sourcing for modern population/endowments~~ — resolved alpha.41: OWID/WPP 2024, OWID/EIA oil/coal, OWID/USGS iron, WB `NV.IND.MANF.CD`, Natural Earth centres; `docs/b1-data-sourcing.md` §10.