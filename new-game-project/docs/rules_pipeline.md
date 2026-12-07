# ⚙️ Game Rules Pipeline

This document explains the architecture, specifications, and pipeline for enforcing game rules, combat math, passive troop growth, and AI faction behavior in **Strategic World Conquest**.

---

## 🏗️ Architecture Overview

The game logic is decoupled from the user interface and presentation layers:

```mermaid
graph TD
    GameState[game_state.gd Autoload<br>holds country/faction data]
    GameRules[game_rules.gd Autoload<br>rules logic pipeline]
    Main[main.gd Controller<br>input, UI, visual presentation]
    
    GameState -->|Data Source| GameRules
    GameRules -->|Validate & Mutate| GameState
    Main -->|Action Requests| GameRules
    GameRules -->|Returns Structured Outcomes| Main
    Main -->|Visual effects/labels updates| Main
```

* **`game_state.gd` (State/Model)**: Stores raw data such as ownership, troop counts, and coordinate vectors. No rules are executed here.
* **`game_rules.gd` (Pipeline/Controller)**: Central repository of rules. It evaluates requests (e.g. validate attacks), mutates state (deducts troops, changes owners), and schedules cooldowns.
* **`main.gd` (View/Presenter)**: Handles inputs, mouse clicks, camera, playing sound effects, flashing polygons, spawning floating labels, and updating text boxes based on outcomes returned by the pipeline.

---

## 📜 Complete Game Rules Specification

### 1. Overtime Operations (Marches) & Combat Math
* **Operations (Marches)**: Attacks and reinforcements do not happen instantly. Instead, they run over time. 
* **Action Types**: 
  - **Colonise**: Launched when the target is a `"neutral"` country.
  - **Attack**: Launched when the target is owned by a rival faction **and a war is declared** (hybrid war rules — see §6).
  - **Declare War**: A diplomatic act (no troops move) shown when the target is owned by a rival faction **without** a declared war. Pressing it sets the war status; the player then attacks normally.
  - **Reinforce**: Launched when the target is owned by the player's own faction.
* **Marches Pipeline**:
  1. When an operation starts, the attack forces are instantly deducted from the source countries, and they receive a **3.0-second cooldown**.
  2. A visual campaign arrow begins growing from the source country's centroid towards the target country's centroid.
  3. The travel **duration** is dynamically calculated based on the distance between their centroids:
     $$\text{Duration} = \text{clamp}(\frac{\text{Distance}}{8.0}, 1.5, 4.0)\text{ seconds}$$
  4. Once the progress duration completes, the battle is resolved at the target country.
* **Invasion Interruption**: If an enemy conquers a source country before its marching arrow reaches the destination, the branch of the attack from that source is cancelled and its forces are lost. If all sources of an operation are conquered, the operation is canceled.
* **Force Ratio**: You attack with **50% of the source country's current troop count** (integer division) for player, and **60%** for AI.
* **Reinforcement Math**: If the target country belongs to the **same faction** when the operation resolves:
  $$\text{Target Troops}_{\text{new}} = \text{Target Troops}_{\text{old}} + \text{Attack Force}$$
* **Conquest Math**: If the target country belongs to a **different faction** when the operation resolves:
  - **Defense Multipliers**: 
    - **Baseline (1.2x)**: Defending countries (neutral or owned by an opponent faction) receive a baseline **1.2x defense multiplier** during combat.
    - **Entrenched (1.5x)**: If the target country has successfully defended within the last 120 seconds, it is **Entrenched** and receives a **1.5x defense multiplier** instead.
    - **Effective Defending Troops**:
      $$\text{Effective Troops} = \lceil \text{Target Troops}_{\text{old}} \times \text{Multiplier} \rceil$$
  - If $\text{Attack Force} > \text{Effective Troops}$: **Conquered!**
    $$\text{Target Owner}_{\text{new}} = \text{Attacker Faction}$$
    $$\text{Target Troops}_{\text{new}} = \text{Attack Force} - \text{Effective Troops}$$
    *(Note: Any active entrenchment is cleared immediately on conquest).*
  - If $\text{Attack Force} \le \text{Effective Troops}$: **Defended!**
    $$\text{Target Troops}_{\text{new}} = \lceil \frac{\text{Effective Troops} - \text{Attack Force}}{\text{Multiplier}} \rceil$$
    *(Note: Successful defense grants the country the **Entrenched** status for **120.0 seconds** of game time. If the country successfully defends again while already entrenched, the 120.0s timer refreshes).*

* **Multi-Territory Attack**: Players can hold `Shift` to select multiple source countries they own to attack or reinforce a single target country simultaneously. The total attack force is the sum of the forces sent by each source country:
  $$\text{Total Attack Force} = \sum_{i=1}^{k} \lfloor 0.5 \times \text{Source Troops}_i \rfloor$$
  All selected source countries receive a **3.0-second cooldown** upon launching the attack.

### 2. Action Validation Pipeline
An attack action request is validated using `GameRules.validate_multi_attack(sources, target)`. The action is rejected if:
1. The game phase is not `"playing"` or `"waiting_for_first_move"`.
2. The target or any source code is invalid.
3. Any source country is not owned by the player.
4. Any source country is on **cooldown**.
5. Any source country is **not adjacent to the target** (borders/vertices are further than $1.5^\circ$ apart).
6. Any source country has $\le 1$ troop (each source must retain at least 1 troop).
7. **(Hybrid war rules, Milestone A1)** The target is owned by a faction the attacker is **not at war with** — `"Not at war with X — declare war first."` Neutral countries remain free targets and skip this check.

### 3. Cooldown Systems
To prevent spam clicks and slow down rapid conquest chains:
* **Attack Cooldown**: When a country launches an attack, it receives a **3.0-second cooldown**.
* **Pacification Cooldown**: When a country is conquered, it receives a **3.0-second cooldown** (it cannot immediately launch an attack).
* **Decay**: Cooldowns decay in real-time, scaled by the current `game_speed` (scaled delta).
* **Visual Modulate**: Countries on cooldown have their 3D billboard labels modulated to a darker, semi-translucent styling (alpha `0.6`) so they look inactive.

### 4. Troop and State Maintenance and Desertion Rules
* **Elimination of Passive Growth**: Passive troop growth is entirely eliminated from the gameplay loop. Factions must actively recruit/mobilize forces (e.g., spending Money).
* **Maintenance Interval**: Calculations and resource deductions trigger **every 1.0 second** (instead of every 5.0 seconds).
* **Troop Maintenance Cost**: Existing troops require continuous funding. Factions pay a troop maintenance cost of **$0.05 per troop per second**.
* **State Maintenance Cost**: Factions pay a state maintenance cost to manage their territory: **$1.00 per province every 5.0 seconds** (equivalent to **$0.20 per province per second**).
* **Resource Deduction**: On every 1-second tick, each faction's total troop count and owned provinces are calculated, and the total maintenance costs are deducted from their Money stockpile.
* **Desertion Penalty**: If a faction's Money stockpile falls below 0, the balance is capped at 0.0, and the deficit triggers troop desertions:
  - Troops desert at a rate of **1 troop per $0.10 of deficit** per tick.
  - Desertions are applied randomly across the faction's countries, reducing their army strength by 1 per deserting troop.
  - A country's army strength will never drop below 1 due to desertion.

### 4b. B1 modern economy — population, manpower, endowments (D7/D8)

All tuning lives in `GameRules`; the data comes from the generated `assets/world_stats.json`.

* **Tax income**: `tax_income_base = BASE_ADMIN_INCOME_PER_SEC + population × TAX_PER_CAPITA_PER_SEC`, multiplied by `1 + INDUSTRY_TAX_BONUS × industry_index`. This replaces the old flat `$1/province`.
* **Occupation**: the first non-neutral owner of a country becomes its `home_faction` and gets full output; later captures yield `OCCUPATION_EFFICIENCY` (0.6) for tax, resources, and manpower regen.
* **Resources**: per-country production from real endowments is normalized so the world's top producer yields `RESOURCE_TOP_YIELD_PER_SEC`; regional factories still add `INDUSTRIAL_YIELD_BONUS` per level, and the existing coal energy bonus applies to money. `null`/absent production means 0 yield.
* **Manpower**: per-country pool `max(100k, population × 2%)`; mobilizing `10` troops costs `10 × MANPOWER_PER_TROOP` (10k each) plus money, is capped by `MAX_TROOPS = 200`, and is refused at zero pool. Regen is `population × 1e-5/s × occupation`.
* **Casualties**: `operations_rule.resolve_operation()` reports `attacker_losses`, `defender_losses`, and per-source `source_losses`; only troops destroyed in resolution (or lost with a canceled branch) deplete manpower. Troops removed at launch are not charged twice.
* **Single source of truth**: `GameState.update_faction_incomes()` computes the per-second rates; `economy_rule.gd` applies them to stockpiles and handles desertion/manpower regen. The old duplicated money formula was removed.
* **Splits**: `split_country_state()` apportions population/endowments/manpower by the actual split area; `merge_back_split_countries()` sums them. `restore_base_countries()` restores the base country's generated stats.
* **Verification**: `tools/diag_b1_economy.gd` (coverage, sums, inequality, mobilize, occupation, casualties, <2 ms recalc).

### 5. AI Aggressiveness & Attack Logic
AI factions (`ai_red`, `ai_green`, `ai_yellow`) evaluate decisions sequentially rather than all at once:
* **Distributed Pacing**: The AI engine checks a single random candidate region **every 0.4 seconds** (`AI_DECISION_INTERVAL`). At most one battle occurs per tick. This prevents frame-rate lag spikes and spreads out visual/sound occurrences.
* **Eligibility**: An AI country can only initiate an attack if:
  - It is not on cooldown.
  - It has **more than 15 troops**.
* **Targeting**: It selects a random adjacent neighbor owned by a different faction.
* **Advantage Rule**: It only attacks if it has a **troop advantage of more than 5** over the target:
  $$\text{AI Troops} > \text{Target Troops} + 5$$
* **Force Size**: AI attacks with **60% of its current troop count**.
* **Cooldown Application**: A successful AI conquest places both the attacking AI country and the conquered country on the 3.0s cooldown.
* **Hybrid war filter (Milestone A1)**: The AI only attacks faction-owned targets it is **at war with**; neutral countries stay free targets (see §6).
* **Diplomatic scoring (Milestone A1)**: Attack scores get a `_diplomacy_score_bonus` tweak — disliking the target's owner adds up to +10, coalition members get +15 against their aggressor, and pact partners already at war with the target's owner add +8 (coordination).

### 6. Diplomacy v1 (Milestone A1)
Diplomacy runs as a `BaseRule` subclass — `state/rules/diplomacy_rule.gd` — registered in `pipeline.gd` between the economy and AI-decision rules. Data lives in `GameState.diplomacy_*`; all tuning constants live in `GameRules.DIPLOMACY_CONFIG`.

* **Actors**: Only the four factions (`player`, `ai_red`, `ai_green`, `ai_yellow`) are diplomatic actors. Neutral countries are never diplomatic actors — they stay free targets.
* **Opinion engine**: Hidden opinion per **ordered** faction pair in −100…+100 (asymmetric). Every tick, unlocked pairs drift toward 0 (`opinion_drift_rate`/s). Continuous modifiers:
  * **Military threat**: the weaker faction's opinion of the stronger sours proportional to the troop gap (`threat_scale`, capped).
  * **Shared enemies**: factions at war with a common foe drift toward each other, capped (`shared_enemy_cap`) so it cannot manufacture friendships.
* **Display direction**: every player action moves the *AI's* opinion of the player, so the UI (panel bars, top-bar tooltips) shows each faction's opinion **of the player** — the direction the acceptance model reads.
* **Visible statuses**: `Neutral` / `Hostile` (derived: opinion < `hostile_threshold` while Neutral) / `At War` / `NAP` / `Allied`. Stored treaties win; "Hostile" is display-only.
* **Attacks & pacts** (via `notify_attack_launched`, fired when an operation launches — player or AI):
  * Attack on a **NAP partner** → pact broken: war both ways, −55 opinion, +25 aggression, bystanders −5, trade deals cancelled.
  * Attack on an **allied partner** → alliance broken: war both ways, −60 opinion, +40 aggression, and the victim's other allies are **dragged into the war** ("attacking a member declares war on both").
  * Attack while **already at war** → no penalty, but the victim's allies are still dragged in.
  * Attack with **no pact** (safety net — validation normally blocks it) → −20 opinion, +15 aggression, bystanders −5.
* **Aggression meter & coalitions**: Unprovoked attacks and pact breaks raise the aggressor's aggression meter (decays at `aggression_decay_rate`/s). At `coalition_aggression_threshold`, factions whose opinion of the aggressor is below `coalition_opinion_bound` form a **defensive coalition**: opinion **lock** (no upward drift) + AI attack-priority bonus. Coalition is banding only — no automatic war declarations. It dissolves when aggression decays below the threshold.
* **War declarations**: `GameRules.declare_war` / `declare_war_between` (also used by the AI). A plain declaration applies `war_declaration_opinion_hit` (**−45**) to the target's opinion of the declarer and adds `aggression_per_war_declaration` (**+15**) to the declarer's aggression meter. Declaring war on a NAP/allied partner is a formal pact break (larger opinion hit + aggression spike). War cancels trade deals and pending proposals between the pair.
* **White peace** (2026-12-07): wars end by elimination **or** by white peace — `GameRules.propose_white_peace` / `DiplomacyRule.apply_white_peace`. Status quo (no territory changes), both sides back to Neutral, `white_peace_opinion_recovery` (+5) both ways. The AI accepts when at a military disadvantage (self-preservation) or when opinion ≥ `ai_accept_peace_opinion`; otherwise it refuses ("they believe they are winning"). A losing AI also **sues for peace**: the proposal wave offers white peace to a human faction it is losing against (Accept/Decline popup, `ai_peace_proposal_cooldown` per pair); AI→AI resolves instantly. The panel's war button becomes **Propose Peace** at war (two-step confirm).
* **Player actions** (`GameRules` APIs, all returning `""` on success or a rejection message): `send_money` (donation, capped opinion gain), `propose_nap` / `propose_alliance` / `propose_trade` (player→AI resolves instantly with the acceptance model + spam cooldown), `declare_war`, `propose_white_peace` (only while at war; refusal sets `white_peace_retry_cooldown`), `impose_sanctions` / `lift_sanctions` (income penalty + opinion hit; kills trade deals between the pair), `respond_to_proposal` (AI→player pending proposals via the HUD popup). Declines log **why** (`acceptance_refusal_reason`): the opinion gap or the leader rule.
* **Trade deals**: permanent relationship markers — each active deal adds `trade_income_bonus` (+10%) to the pair's gross money income (applied in `GameState.update_faction_incomes`). Cancelled by war, sanctions, or elimination — they never expire on their own.
* **AI diplomacy**: proposal waves every `ai_proposal_interval` seconds. AI→AI proposals resolve instantly (world texture, low frequency); AI→human proposals become pending proposals with an Accept/Decline popup. Acceptance model: opinion thresholds per pact type + **self-preservation — the AI never allies the military leader**. AI war declarations fire at opinion ≤ `war_declaration_opinion` on a per-faction cooldown, and AI respects its own pacts. Losing AIs also propose white peace in the same waves (`ai_peace_proposal_chance`, per-pair `ai_peace_proposal_cooldown`).
* **Elimination**: a faction owning no countries is eliminated once — its deals, sanctions, proposals, coalitions, and opinion locks are cleaned up and its rows reset.
* **Multiplayer (minimal)**: server-authoritative — clients request actions via `server_request_diplomacy_action`, the server validates for the requesting peer's faction and syncs; diplomacy state rides along in `broadcast_game_state`; proposals broadcast via `broadcast_diplomacy_proposal`. Full MP diplomacy playtesting is deferred to A3.
* **Deferred by design**: conditional peace/surrender (territory or tribute terms), military access (B2), resource trade (B1), diplomacy depth (B4), AI-initiated sanctions.

---

## 📊 HUD Faction Leaderboard Table
A leaderboard panel is positioned in the top-right corner of the HUD.
* **Layout**: Anchored to the top-right corner with a 15px right margin and positioned at Y=95 to sit cleanly below the TopBar. Utilizes leftward horizontal growth (`GROW_DIRECTION_BEGIN`) to guarantee full visibility on all screen resolutions and window scales.
* **Update Frequency**: Refreshed every 10 seconds, immediately after passive growth ticks, and upon any conquest.
* **Sorting**: Sorted dynamically in descending order of total troop counts. Neutral countries are kept at the bottom of the list.
* **Displays**: Faction name (properly colored), total territories owned, and total troops active.
