# Roadmap — Strategic World Conquest

Last updated: 2026-12-07 · Current version: **2.0.0-alpha.37**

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
| D6 | **Region rework is gameplay-driven** | "Small" means *interchangeable for play* (no distinct population center, terrain, or resource site), not a raw area threshold. Current area thresholds (0.2 deg² discard, 3.5 deg² merge, 12 deg² soft cap, 22/country cap) are provisional rendering conveniences, not design. |
| D7 | **Population is a real resource, modern-era (~2020s)** | Historically/currently accurate counts per country and region. Used as **both** manpower (recruiting pool, depleted by losses, occupation discount) **and** economy (tax base / income). |
| D8 | **Resources: real-world starting endowments** | Each country/region starts with actual oil/coal/iron/industry levels. Factions are unequal by geography. Getting what you lack means trade, diplomacy, or conquest. No more uniform passive ticks. |
| D9 | **Era: modern day (~2020s)** | Population and resource data target the modern era; matches the reference map's world. |
| D10 | **Dual visual language for units** | 2D Plan = management view (full NATO symbols, orders, merging). 3D globe = awareness view. One unit entity, two renderers — no gameplay divergence, one save format. |
| D11 | **3D representation is zoom-dependent** | World zoom: curved frontline contact line only (the sole war indicator). Zoomed into a region: simplified faction-colored shapes sized by strength, batched like `CapitalDots`. No full NATO glyphs on the sphere. |
| D12 | **Curvature arcs are visual only — for now** | Attacks draw great-circle arcs with impact flash; retreats leave fading trails. A real ranged missile mechanic (with travel time and impact) is a possible *future* milestone, not designed or scheduled now. |
| D13 | **Every country acts, with sparse reasoning** | Each country is its own actor; consideration set = neighbors + interest partners (edges from endowment scarcity, trade, threats). Reasoning is linear in interaction density, never O(n²). Kenya ignores Bulgaria unless an edge exists. |
| D14 | **Day/night clock = flavor + stagger, not a perf lever** | Local time derived from longitude (free — we have real coordinates). Night = slower economy, armies stay ready. Hooks: visible local time + economic pulse. Performance budget stays activity-based LOD. |

---

## Track A — Stabilize 2.0 (alpha.35 → 2.0.0 stable)

### Milestone A1 — Gameplay completeness (alpha.35–.40)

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
  (`render_profile.gd`, wall-clock stopwatches, AGENTS.md §5).
- `main.gd` decomposition into focused scripts.
- Co-op multiplayer playtested end-to-end.
- Cut **2.0.0 stable**.

---

## Track B — Modern grand strategy (2.1 → 3.0)

Order follows causality: **data → units → frontline → economy/diplomacy → actors → AI**.
Units must exist before a frontline can be derived from them (D3/D5), and the frontline
must exist before splits can be retired (D2).

### Milestone B1 — Data foundation & region rework (2.1.x)

- **Modern data pipeline**: population per country/region (~2020s) and real-world resource
  endowments (oil/coal/iron/industry) per country/region, generated into `assets/` with a
  reproducible script (same pattern as `parse_svg*.js`).
- **Population goes live** (D7): manpower pool for recruiting (losses deplete it; occupied
  enemy population yields at reduced efficiency) + tax income per region.
- **Non-uniform resources** (D8): replace the uniform passive tick with per-region endowment
  yields; stockpiles accumulate per faction.
- **Region rework** (D6): define merge criteria in gameplay terms (distinct population center,
  defensibility, resource site, connectivity). Produce a comparison report (current 938 vs
  candidate counts) before changing the dataset — decide count *after* seeing the report.

**Exit:** economy simulates unequal factions correctly in headless runs; region report reviewed.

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

1. Region-count outcome after the B1 merge-criteria report (keep 938? raise? lower?).
2. How units path across regions on the globe vs the 2D Plan (straight-line vs corridor).
3. Save format for units/frontlines; multiplayer sync scope for B2–B3.
4. Victory condition redesign (B6): conquest vs war-winning.
5. Data sourcing for modern population/endowments (which dataset, licensing, refresh cadence).