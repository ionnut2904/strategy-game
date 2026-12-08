# Region Granularity & Density — Design Research for Strategic World Conquest

Research deliverable for the fluid-front / region-anchor territory model. Focus: how established
strategy games (Paradox + others) structure territory, manage granularity/density, and scale it with
empire size — then what transfers to OUR game (fluid polygon-split fronts, regions as the
building/economy anchor, ownership NOT discrete provinces).

---

## 0. Headline recommendations (TL;DR)

1. **Normalize region VALUE, not region COUNT.** Give every region an *importance/development score*
   (EU4 `development`, HOI4 state-category slots, CK3 settlement-size tiers) that drives income,
   manpower, and building slots. Then set a **size-scaled region budget per country** (more regions for
   bigger/more complex countries) and merge low-score admin-1 units until regions have comparable
   weight. This is exactly EU4's area logic ("areas … tend to be around the same development levels
   within their region") applied to region generation — and it is NOT a flat cap.
2. **Add a 2–3 layer administrative rollup that is NOT ownership:** Region (anchor) → District/Cluster
   (adjacent-region grouping for UI + auto-management + income rollup) → Country, plus a **Front** layer
   for military abstraction (HOI4 fronts/battle plans, Stellaris sectors). Players operate on clusters
   and fronts; regions stay the detail layer.
3. **Tag edge cases instead of forcing them into the mainland grid:** metro boroughs merge into high-value
   "metro regions"; overseas territories stay as separate *exclave regions* with a logistics/supply
   modifier and roll up under an "overseas cluster" (EU4 exclave-naming-by-size + Vic3 colony/overseas
   convoy rules + HOI4 colony-state penalties); tiny islands get a min-area/value threshold and an
   HOI4-style `Tiny Island`/`Enclave` tag (0 building slots); hinterland/frontier regions get a
   Vic3-`unincorporated` / EU4-`local autonomy` / HOI4-`Wasteland` tag (reduced income, few slots).
4. **Buildings/economy scale by importance score, not by region count** (capital/metro regions get more
   slots — CK3 county capital, HOI4 Metropolis=10, EU4 capital fort, Vic3 capital-state bonuses). Fewer,
   larger, value-normalized regions also cut polygon count and draw calls — directly helps the 2D
   renderer's known ~22.4k-draw-call / 430–511 ms history.

---

## 1. Per-game findings (granularity + density mechanics)

### Crusader Kings III — *county is the play unit; baronies are the sub-units*
- **Hierarchy:** barony → county → duchy → kingdom → empire. The **county is the lowest *playable* rank**;
  its territory "will contain multiple baronies and cannot be altered," and each county belongs to a
  *de jure* duchy. So the player manages counties, not individual baronies.
  ([CK3 County](https://ck3.paradoxwikis.com/County))
- **Sub-unit density is capped and tiered:** "Every county has 1–7 baronies." Each barony is a *holding*
  (castle / city / temple / temple-citadel / tribe / nomadic / herder). Building capacity is expressed as
  **district slots that scale with a `Settlement Size` tier** (Insignificant 0 → Hamlet → Village → Town →
  Large Town → City → Major City → Great City → Metropolis → Grand Metropolis → World City 1000), giving
  **0–5 district slots**. ([CK3 Barony](https://ck3.paradoxwikis.com/Barony))
- **Importance weighting:** county capitals get **+30 Settlement Size baseline, +1 fort level** (coastal
  capitals +10 more) and are the only holdings that can build Walls/Military districts; realm capitals get
  +30 settlement size and +20%/+10% levies. So "major city vs minor" is a slot/tier difference, not a
  different region count.
- **Rollup/abstraction:** **prosperity radiates** from high-prosperity counties to neighbors "connected by
  a land route" (0.1 per prosperity-level difference) — an automatic spread layer; each duchy has a
  **Market Prosperity = average prosperity of its de jure counties**. Control (0–100, baseline 35) is a
  per-county abstraction of "how well you hold it," affected by buildings across the county's holdings.
- **Edge cases:** sparse baronies ("baronies may be sparsely populated or have a holding"), Siberian
  permafrost modifier on low-value counties, terrain-based prosperity/supply penalties (desert/taiga/jungle
  all cut prosperity) — i.e. hinterland is *tagged*, not deleted.

### Europa Universalis IV — *province is the unit; areas/regions/states are the rollup; development normalizes value*
- **Hierarchy:** "the world is divided into continents, regions, areas, and provinces. Provinces are the
  smallest … and are the basic unit of the game mechanics." Each province belongs to one **area**, which
  belongs to one **region**, which belongs to one **super-region/subcontinent**, plus a continent layer.
  ([EU4 Regions](https://eu4.paradoxwikis.com/Regions))
- **Density normalization is explicit:** "The smallest of the groupings — the area — comprises **two to
  five provinces**. They are usually based on historical context and have a tendency to be **around the
  same development levels within their region**." So Paradox deliberately groups small provinces into
  areas of *similar value* — the anti-blob AND anti-micro device. Total map = **3272 land provinces**
  (continent table), so granularity is high but *rolled up* for the player.
- **Development = the importance/weight score:** "Development is the measure of a province wealth and
  productivity … divided into base tax, production and manpower." It drives "local trade power, land and
  naval force limits, supply limit modifier and **the total number of buildings that can be built**."
  ([EU4 Province](https://eu4.paradoxwikis.com/Province))
- **Importance weighting:** **Centers of Trade** are tiered (Natural Harbor/Entrepot/World Port;
  Emporium/Market Town/World Trade Center); a level-3 CoT grants **+1 building slot** (and occupies 2
  slots, capping that province at 10 instead of 12). Capital provinces get a special fort. Terrain
  (farmlands/grasslands/drylands) grants +1 building slot.
- **Rollup/abstraction:** the **States and territories** mechanic groups provinces into *states* (basis for
  prosperity, minimum autonomy); **local autonomy** abstracts distant/hard-to-hold land — "a province with
  100 local autonomy won't pay tax and won't give manpower and trade power." Overextension caps sprawl.
- **Edge cases (very relevant to us):**
  - **Straits** "are connections between two provinces which do not share a land border but instead can be
    accessed over a water body. They count as a land border for most purposes" — islands/enclaves stay
    connected without contiguous land.
  - **Island** provinces are a tagged category (important for events/achievements).
  - **Exclave naming by size:** disconnected land is named by scale — "exclaves that are small and belong
    mostly to one area will add the area's name (French Alexandria); … large … one region (French Egypt);
    … very large, with no one region containing half its provinces will add the super-region's name
    (French Middle East)." This is a ready-made model for grouping overseas territories.

### Victoria 3 — *state is the unit; state regions/strategic regions are the rollup; resource limits cap density*
- **Hierarchy:** "**States** are the main political-geographical unit … where pops live and buildings are
  built." States are based on **state regions** (predefined map areas "made up of a number of tiles or
  provinces"), which can be split into **split states** when 2+ countries own parts. States inherit all
  their state region's traits. ([Vic3 State](https://vic3.paradoxwikis.com/State))
- **Rollup:** each state region belongs to a **strategic region** — "There are **36 strategic regions, each
  containing between 6 and 47 state regions with an average of around 19**." Strategic regions are the
  basis for interests and war HQs — i.e. the layer you actually operate at.
- **Density normalization:** "Each state region has a certain amount of **arable land and resources**.
  This limits how many and which agriculture and resource industry (rural) buildings a state can support."
  Resources are divided among split states **proportionally to their share of provinces**. So density is
  capped by *carrying capacity*, not by a unit count.
- **Importance weighting:** **hubs** are "defined provinces that represent a city within the state region"
  (city/farm/mine/port/wood), visually growing with buildings; the **capital state** gets **+25% taxation
  capacity, +10% infrastructure per 100K pop, +25% political strength**, and occupying it forces
  capitulation. **Taxation capacity** scales with population ("1 point … per 10,000 population").
- **Abstraction layer = incorporation status:** *incorporated* (full tax/bureaucracy), ***unincorporated***
  ("owned but only very lightly administered … such as frontier states": no bureaucracy cost, no taxes,
  −25% infrastructure, −50% conscripts, no institution benefits), and *colony* (active colonization). This
  is a clean "how deeply do I administer this" knob for hinterland/colonies.
- **Edge cases:** overseas states "require convoys and shipping lanes for their market access" (no regional
  markets — disconnected states can't trade with each other); colony/unincorporated states are first-class
  tags; **devastation applies to the entire state region** regardless of source.

### Hearts of Iron IV — *state is the unit; victory points + state categories weight it; fronts/supply areas abstract combat*
- **Hierarchy:** "The **state** is the primary geographic unit … A state consists of a set of provinces. In
  turn, strategic regions and the territory of countries consist of a set of states."
  ([HOI4 State](https://hoi4.paradoxwikis.com/State))
- **Ownership/control is state-level and VP-weighted:** "Ownership over territory is determined at the state
  level. Control … is determined by the plurality controller … the country that controls the most victory
  points. **Each province in a state is worth 0.1 victory points. Some provinces (usually cities) have
  additional victory points**" — marked on the map as squares (1–9 VP), pentagons (10–15), circles (20–40),
  stars (capitals 1–50). Resistance/occupation are computed at the state level.
- **Importance weighting = state category → building slots** (the single best "minor vs major" table for
  us): Wasteland **0**, Enclave **0**, Tiny Island **0**, Pastoral Region **1**, Small Island **1**, Rural
  Region **2**, Developed Rural **4**, Sparse Urban **5**, Urban **6**, Dense Urban **8**, Metropolis
  **10**, Megalopolis **12**. Category is fixed at start (some countries can upgrade it).
- **Edge cases as first-class categories:** `Enclave`, `Tiny Island`, `Small Island` are explicit state
  categories with 0–1 slots; **colony states** get "−98% penalty to manpower … and half as many building
  slots as in a core state."
- **Combat abstraction (key for fluid fronts):** players group armies into **fronts** and use **battle
  plans** ("manually assign divisions to each front, or they will default to the first front drawn")
  ([HOI4 Battle plan](https://hoi4.paradoxwikis.com/Battle_plan)); **supply areas** group states
  ("Each supply area can take any number of states, and each state should be in only one supply area")
  ([HOI4 Map modding](https://hoi4.paradoxwikis.com/Map_modding), [Logistics](https://hoi4.paradoxwikis.com/Logistics)).
  So even though HOI4 *is* province/state-based, it abstracts combat to fronts/supply areas — the closest
  existing analogue to "operate a fluid front without micromanaging every tile."

### Stellaris — *system is the unit; sectors roll up; galaxy-size is the density knob; sprawl is the size pressure*
- **Unit + rollup:** the star **system** is the owned unit; **sectors** are administrative regions that
  group systems under a **governor** who auto-manages them, and a sector can even be made a *subject
  empire* to offload management entirely. ([Stellaris Empire §Sectors](https://stellaris.paradoxwikis.com/Empire#Sectors))
- **Granularity scales with map size (explicit density knob):** the **Galaxy Size** setting "controls the
  number of star systems": Tiny **200**, Small **400**, Medium **600**, Large **800**, Huge **1000**;
  **Hyperlane Density** (0.5x–2.75x–Full) controls connectivity/chokepoints. ([Stellaris Galaxy settings](https://stellaris.paradoxwikis.com/Galaxy_settings))
- **Size pressure:** **Empire size (sprawl)** rises with systems/colonies/pops/districts and raises costs
  above 100 — a built-in "bigger empire = more overhead" curve rather than a hard cap.

### Civilization VI — *city is the anchor; districts unstack; territory expands fluidly*
- Civ6 separates the **city** from its **districts**: a city's territory expands across hexes, and
  specialized **districts** are built on those hexes (with adjacency bonuses) instead of everything stacking
  in the capital ("city unstacking"). Granularity is expressed through a few **district slots per city**
  plus tile yields, so a big civilization is handled by more cities/districts, not by micromanaging every
  tile. ([Civ VI — Wikipedia](https://en.wikipedia.org/wiki/Sid_Meier%27s_Civilization_VI))
- *Relevance to us:* Civ's borders are already **fluid/expanding** (city territory grows), which is closer
  to our model than Paradox's static provinces — the city/region is the anchor, the surrounding territory
  is the fluid layer.

### Total War (Three Kingdoms) — *province/settlement is the capture unit*
- The campaign map divides territory into **provinces/regions anchored by settlements**; sieges are won by
  "capturing the central point of the city," i.e. discrete settlement capture.
  ([Total War: Three Kingdoms — Wikipedia](https://en.wikipedia.org/wiki/Total_War:_Three_Kingdoms))
- *Density device:* Three Kingdoms further subdivides provinces into **subordinate commandery settlements**
  that can be taken or lost independently of the provincial capital — a "minor settlement" tier that spreads
  value without every unit being a full province. (Series-known mechanic; Fandom wiki was not fetchable, so
  treat the commandery detail as corroborating rather than primary-sourced.)
- *Non-transfer:* capture is a discrete "take the settlement" event — the opposite of our fluid front.

### Sins of a Solar Empire — *planet is the unit; specialization + orbital slots, no hierarchy*
- Planets sit in **gravity wells**; you build **planetary upgrades** (tax income, bombardment resistance,
  access to orbital structures) and **orbital structures** split into *logistical* (mines, factories, trade
  ports, labs) and *tactical* (platforms, hangars, superweapons), plus **starbases**. Granularity is
  expressed by **planet type + a limited number of structure slots per planet**, not by a province tree.
  ([Sins of a Solar Empire — Wikipedia](https://en.wikipedia.org/wiki/Sins_of_a_Solar_Empire))
- *Relevance:* a clean example of "importance via specialization + slot caps" without any hierarchy.

### Endless Legend — *region is atomic; one city per region caps density*
- "The world map … is formed of **separate regions**. Once a city has been established within the borders of
  a region for the first time, **the entire region becomes part of a faction's territory** and control.
  **Regions can only host one city each** within their borders."
  ([Endless Legend — Wikipedia](https://en.wikipedia.org/wiki/Endless_Legend))
- *Relevance:* the **one-city-per-region** rule is a hard, elegant density cap — a region is the atomic
  unit that flips wholesale, and density is bounded by "max 1 anchor per region." This maps very well onto
  "regions are the anchor; territory is the fluid layer."

---

## 2. Extracted design patterns

| # | Pattern | Where it comes from | What it solves |
|---|---------|---------------------|----------------|
| P1 | **Hierarchy / rollup layers** (province→area→region→super-region; barony→county→duchy; state→strategic region; system→sector; state→supply area/front) | EU4, CK3, Vic3, HOI4, Stellaris | Manage at scale; drill into detail |
| P2 | **Proportional / area-normalized granularity** (areas = 2–5 provinces of *similar development*; state-region resource limits; 1 city per region) | EU4, Vic3, Endless Legend | Prevents blobs AND tiny-unit spam |
| P3 | **Importance weighting** (development score; state category→slots 0–12; settlement size→district slots 0–5; CoT tiers; capital bonuses; VP stars) | EU4, HOI4, CK3, Vic3 | Major cities ≠ minor units without changing counts |
| P4 | **Development / abstraction layers** (EU4 local autonomy; Vic3 incorporation status; CK3 prosperity radiation + control; HOI4 fronts/supply areas) | EU4, Vic3, CK3, HOI4 | "How deeply administered" without per-tile micro |
| P5 | **Density normalization by value/carrying capacity** (same-development grouping; arable-land/resource caps; sprawl cost curve) | EU4, Vic3, Stellaris | Density that tracks importance, not raw area |
| P6 | **Size-scaling knob** (galaxy size → 200–1000 systems; hyperlane density; empire-size sprawl) | Stellaris | Granularity scales with map/empire size |
| P7 | **Edge-case tagging** (island/strait/exclave-naming; enclave/tiny-island/colony categories; unincorporated/frontier; permafrost/sparse baronies) | EU4, HOI4, Vic3, CK3 | Enclaves, colonies, islands, hinterland handled as tags |

**The single most transferable idea:** Paradox games with huge maps (EU4 3272 provinces, HOI4 ~1000+ states,
CK3 ~2500+ counties) do NOT solve granularity by capping units per country. They solve it by
(a) making the *unit* small and historical, (b) grouping units into *value-normalized* rollups (areas/
states/strategic regions), and (c) weighting each unit's *value/capacity* (development / state category /
settlement size / resource limits). Our flat-cap rejection is correct — the Paradox answer is
**value normalization + rollup**, not a count limit.

---

## 3. Transfer analysis for OUR fluid-front game

### 3a. Patterns that TRANSFER (regions are the anchor; ownership is fluid)
- **Importance/development score → building slots & income/manpower** (P3). Directly applicable: give each
  region an importance score (population + area + terrain + strategic position) that sets its building
  slots, income, and manpower — exactly HOI4 state-category slots / EU4 development / CK3 settlement size.
  This makes regions meaningful anchors *without* needing more regions.
- **Rollup as an administrative/UI layer, NOT ownership** (P1). Region → District/Cluster → Country, plus a
  **Front** layer for military abstraction. Players assign operations to clusters/fronts and drill into
  regions. Stellaris sectors (governor auto-manages a group), Vic3 strategic regions (HQ/interest layer),
  and HOI4 fronts/supply areas all prove the "operate the group, not the tile" model.
- **Value-normalized grouping for region *generation*** (P2/P5). Merge admin-1 units so each country's
  regions have comparable weight (EU4 "same development levels within an area"; Vic3 resource caps).
- **Size-scaled density** (P6). Region count tracks country size/complexity (Stellaris galaxy-size knob as
  the template); a global "region density" setting can rescale the whole dataset.
- **Edge-case tags** (P7). `Tiny Island`/`Enclave`/`colony`/`unincorporated`/`hinterland` as region tags +
  modifiers (HOI4 categories, Vic3 incorporation, EU4 autonomy) — they count toward conquest but carry
  penalties/slot caps so they don't bottleneck or demand micro.
- **Importance-weighted capitals/metros** (P3). Capital/metro regions get bonus slots/value (CK3 county
  capital, HOI4 Metropolis=10, EU4 capital fort, Vic3 capital-state bonuses).
- **Fluid-border anchor model** (Civ6 / Endless Legend). Civ's expanding city territory and EL's
  "region flips wholesale when a city is founded, max 1 city per region" both match our "region = anchor,
  territory = fluid layer" shape better than static provinces do.

### 3b. Patterns that DON'T transfer (and why)
- **Static province borders + discrete ownership flips** (EU4 provinces, HOI4 states, CK3 counties/baronies).
  Our ownership is *partial, geometric polygon splits* — there is no "army takes province X → X flips."
  Copying discrete-tile ownership would contradict the fluid-front core.
- **Army occupation of a whole province as the capture mechanism** (Total War settlement capture; HOI4
  state control by plurality VP). Our front *moves through* territory via splits; there's no capture event
  on a fixed tile.
- **Barony/holding as discrete build-sub-units inside a county** (CK3). Putting build slots on sub-barony
  tiles would reintroduce discrete ownership tiles; instead put the slots **on the region directly**, scaled
  by importance.
- **De jure hierarchy as a conquest/ownership structure** (CK3 duchy→kingdom you take rank-by-rank). A de
  jure tree implies discrete claims/ownership; usable for AI/country *flavor* only, not for our fluid
  conquest.
- **Pops assigned to states as discrete tiles** (Vic3). Our population aggregates *up from regions*; pops
  are not attached to ownership tiles.
- **Sector/system as owned objects** (Stellaris). Sectors work as a *rollup UI/management* layer, not as
  owned tiles.
- **Per-province victory points as the capture currency** (HOI4 VP). We can use region-level *strategic
  value*, but not "province VP" since there are no discrete provinces.

---

## 4. Concrete recommendations for our game

### (a) Density normalization — scale region count/size with country size & importance (NOT a flat cap)
1. **Score every admin-1 unit** with an importance/development score, e.g.
   `score = w1·population + w2·area + w3·terrain/productivity + w4·strategic_position (capital, port,
   chokepoint, border)`. This is the EU4 `development` / HOI4 state-category / CK3 settlement-size idea.
2. **Set a size-scaled region budget per country**, not a constant. Two workable forms:
   - *Admin-1 merge ratio:* `target_regions ≈ clamp(round(k · log10(population) + m · area_factor), 3, ~40)`,
     then greedily merge lowest-score adjacent admin-1 units until the country hits its target.
   - *Value-equalization (preferred, matches EU4 areas):* keep merging until every region in the country has
     a score within a tolerance band of the country's median (low coefficient of variation). This is
     literally EU4's "areas … around the same development levels within their region."
   - Both give Russia/USA more regions than Slovenia **without** a uniform cap — the budget is a function of
     size/complexity, and the merge criterion is *value*, so a 46-state USA and a 39-region Russia land on
     different counts naturally.
3. **Normalize region SIZE too** (not just count): target region area ∝ country area / target count, and
   penalize extreme size variance. This is what kills the "London borough (tiny) next to a huge region"
   problem — boroughs are low-score and merge into a metro region; Siberia is low-density and stays a
   tagged hinterland region.
4. **Express capacity through slots, not through more regions:** building slots / income / manpower scale
   with the importance score (HOI4 category→slots 0–12; CK3 settlement-size→districts 0–5; EU4
   development→building cap; Vic3 arable-land/resource caps). Big countries get *more regions AND higher
   total slots*, but each region is value-normalized — so density is driven by importance, matching the
   designer's rejection of a flat cap.
5. **Ship a global "region density" knob** (Stellaris galaxy-size template) so the whole 1,086→(merged)
   dataset can be rescaled for perf or difficulty without hand-editing.

### (b) Hierarchy / rollup layer — YES, and it fits the fluid-front model
- Add a **District/Cluster** layer = groups of adjacent regions. It is **administrative and economic**, not
  ownership: income/manpower roll up to the cluster; the player manages clusters and drills into regions
  (EU4 area/region map modes; Vic3 strategic regions as the HQ/interest layer; Stellaris sectors with a
  governor who auto-manages).
- Add a **Front** layer for military abstraction: group adjacent contested regions into fronts and issue
  *operations* against fronts rather than micromanaging each polygon split (HOI4 fronts/battle plans;
  supply areas group states). This is the single most important transfer — it lets fluid fronts stay
  playable at scale.
- Keep a **Country** top layer (effects aggregate up from regions, as already designed).
- Optional **de jure-style tree** for AI/country flavor only (CK3 duchy/kingdom) — explicitly NOT an
  ownership/conquest structure, since our fronts are fluid.
- Net effect: the player interacts meaningfully at the cluster/front level (avoiding micromanagement) while
  regions remain differentiated anchors (avoiding blobs).

### (c) Overseas territories, metro boroughs (London), tiny islands, enclaves, hinterland
- **Metro boroughs (London/Westminster/Camden…):** merge into **1–3 "Greater London" metro regions** using
  the importance score — boroughs are individually low-value, so they merge; the metro region gets a high
  score → more building slots (CK3 county-capital +30 settlement-size / HOI4 Metropolis=10 pattern). Capital
  region keeps a capital bonus (EU4 capital fort; Vic3 capital-state +25% tax capacity).
- **Overseas territories (Falkland, Cayman…):** keep them as **separate *exclave regions*** (so they can be
  conquered independently via a naval operation / sea-lane front) but:
  - tag them with a **logistics/supply modifier** — Vic3: overseas states "require convoys and shipping
    lanes for their market access"; HOI4 colony states get −98% manpower and half building slots;
  - **roll them up under an "overseas cluster"** for UI/economy, named by scale using EU4's exclave rule
    (small→area name, large→region name, very large→super-region name);
  - do NOT merge them into the mainland cluster (they're disconnected) and do NOT give them full mainland
    treatment (they carry the colony/overseas penalties).
- **Tiny islands:** set a **minimum region area/value threshold**; below it either merge into the nearest
  appropriate region OR keep as a tagged `Tiny Island`/`Enclave` region with **0 building slots** (HOI4
  category pattern). They count toward the 201-country conquest but never demand micromanagement. Use
  EU4's **strait** concept (water connections that "count as a land border for most purposes") so islands
  aren't isolated anomalies in the adjacency graph.
- **Enclaves:** add a **cut-off / supply rule** (the HOI4 encirclement analogue): a region whose supply path
  through adjacent regions is cut (all neighbors enemy) becomes *isolated* and can be captured **without a
  contiguous fluid front**. This is the key fix so enclaves aren't unreachable in a fluid-front game.
- **Uncontrollable hinterland:** tag low-density regions as `frontier/unincorporated` (Vic3: no bureaucracy
  cost, no taxes, −25% infrastructure, −50% conscripts) or high-`local autonomy` (EU4: 100% autonomy = no
  tax/manpower/trade) or HOI4 `Wasteland/Pastoral` (0–1 slots). They still count toward conquest and can be
  developed, but start at low value so they neither bottleneck the economy nor require micro.

### (d) Interaction with buildings/economy anchor + rendering performance
- **Buildings/economy:** building slots, income, and manpower scale with the **importance score**, with
  capital/metro regions getting bonus slots (CK3 county capital; HOI4 Metropolis=10; EU4 development→
  building cap + CoT +1 slot; Vic3 capital-state bonuses + per-state-region resource caps). Cluster layer
  aggregates income/manpower for country-level totals; the region layer holds the detail. This keeps
  regions as meaningful anchors while the rollup keeps the UI readable.
- **Rendering performance:** fewer, larger, value-normalized regions = **fewer polygons = fewer draw calls**.
  Merging London boroughs and tiny islands directly reduces polygon count — relevant given the 2D renderer's
  history of ~22,400 draw calls / 430–511 ms frames before batching. Fluid-front polygon splits raise vertex
  counts, so: **cache per-country geometry** (the project already has a warm==cold geometry cache check),
  **re-triangulate only the changed country** on a split, use **LOD** (country-level merged polygons at
  globe zoom, region polygons at region zoom), and **simplify borders for distant regions**. The region-count
  budget bounds the number of region meshes; the cluster layer lets you render cluster-level fills at low
  zoom. Treat the region-density knob as a perf lever, not just a design one.

---

## 5. Sources

- EU4 Province — https://eu4.paradoxwikis.com/Province
- EU4 Regions (areas/regions/super-regions/continents; 3272 provinces; area=2–5 provinces of similar
  development; exclave naming; straits; island) — https://eu4.paradoxwikis.com/Regions
- CK3 County (lowest playable rank; 1–7 baronies; de jure duchy; prosperity radiation; market prosperity;
  control) — https://ck3.paradoxwikis.com/County
- CK3 Barony (holdings; settlement-size tiers 0→1000; district slots 0–5; county/realm capital bonuses;
  terrain; sparse baronies; permafrost) — https://ck3.paradoxwikis.com/Barony
- Victoria 3 State (states/state regions/split states; hubs; 36 strategic regions, 6–47 state regions,
  avg ~19; resource limits; incorporation status; capital-state bonuses; taxation capacity; overseas
  convoys; state-region devastation) — https://vic3.paradoxwikis.com/State
- Hearts of Iron IV State (state=provinces; state-level ownership; VP 0.1/province + city VP shapes; state
  categories→building slots 0–12; colony-state penalties; state-level resistance) —
  https://hoi4.paradoxwikis.com/State
- HOI4 Battle plan (fronts / assigning divisions to fronts) — https://hoi4.paradoxwikis.com/Battle_plan
- HOI4 Map modding (supply areas group states; one state per supply area) —
  https://hoi4.paradoxwikis.com/Map_modding ; HOI4 Logistics — https://hoi4.paradoxwikis.com/Logistics
- Stellaris Empire §Sectors (sectors, governor auto-management, subject-sector) —
  https://stellaris.paradoxwikis.com/Empire#Sectors
- Stellaris Galaxy settings (galaxy size → 200/400/600/800/1000 systems; hyperlane density) —
  https://stellaris.paradoxwikis.com/Galaxy_settings
- Civilization VI (city/districts, unstacking, expanding territory) —
  https://en.wikipedia.org/wiki/Sid_Meier%27s_Civilization_VI
- Total War: Three Kingdoms (province/settlement capture; siege = capture city center) —
  https://en.wikipedia.org/wiki/Total_War:_Three_Kingdoms
- Sins of a Solar Empire (planets, planetary upgrades, logistical/tactical orbital structures, starbases) —
  https://en.wikipedia.org/wiki/Sins_of_a_Solar_Empire
- Endless Legend (regions atomic; one city per region; region flips wholesale on city founding) —
  https://en.wikipedia.org/wiki/Endless_Legend

*Caveat:* DuckDuckGo/Brave/Mojeek/Bing and Fandom wikis were not fetchable from this environment (CAPTCHA /
403 / consent walls), so dev-diary/Reddit/GDC primary sources could not be pulled directly; the per-game
mechanics above are grounded in the Paradox wikis and Wikipedia articles listed. The Total War commandery
detail is series-known and flagged as corroborating rather than primary-sourced.
