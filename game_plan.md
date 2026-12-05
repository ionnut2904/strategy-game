# Game Plan — Strategic World Conquest

A real-time strategy game built in Godot 4 where the player claims a starting country on a
3D interactive globe and conquers the world against three competing AI factions.

---

## 🎯 Core Concept

| Property | Value |
|---|---|
| Genre | Real-time strategy / world domination |
| Engine | Godot 4.7 (Forward Plus, D3D12) |
| Perspective | 3D rotating globe (equirectangular map projected on a sphere) |
| Countries | 201 playable countries (ISO 3-letter codes) |
| Win condition | Conquer all 201 countries |
| Lose condition | Player faction eliminated (0 countries) |

---

## 🌍 World Map

- Source: Wikimedia BlankMap equirectangular SVG (`assets/world_blank.svg`)
- Parsed into `assets/world_regions.json` by `parse_svg.js` (Node.js)
- Rendered as a 4096×2048 texture on a `SphereMesh` via a `SubViewport`
- Hit detection: raycasting from camera → sphere point → geographic lon/lat → point-in-polygon

---

## 🏳️ Factions

| ID | Name | Starting Troops | Color |
|---|---|---|---|
| `player` | Player Faction | 50 | Blue |
| `ai_red` | Red Alliance | 40 | Red |
| `ai_green` | Green Republic | 40 | Green |
| `ai_yellow` | Yellow Empire | 40 | Gold |
| `neutral` | Neutral | 5–20 (random) | Grey |

At game start, the player picks any neutral country. Then 3 AI factions are each spawned on a
random neutral country. All remaining countries stay neutral.

---

## ⚔️ Combat & Expansion

### Player Actions
1. **Select** a player-owned country (left-click → highlighted gold)
2. **Attack or reinforce** by clicking a neighbor:
   - If target is neutral/enemy → attack (50% of source troops sent)
   - If target is friendly → reinforce (troops transferred)

### Attack Resolution
```
attack_force = int(source.army_strength * 0.5)
source.army_strength -= attack_force

if attack_force > target.army_strength:
    target.owner = attacker
    target.army_strength = attack_force - target.army_strength
else:
    target.army_strength = target.army_strength - attack_force  # defender holds
```

### Adjacency
Two countries are neighbors if centroid distance < 35° (lon/lat degrees).
This is a geometric approximation — not a hardcoded adjacency database.

---

## 🤖 AI Behavior (Current)

Every second, each AI faction loops over all its territories:
- If `army_strength > 15` → find a random neighbor
- If AI is `> target_strength + 5` → attack (60% troops sent)
- If attack wins → capture territory

> **Planned:** Smarter AI with strategic priorities (expand toward player, protect borders,
> form blobs rather than random expansion).

---

## 🕹️ Game Loop

```
_process(delta):
  if phase == "playing":
    growth_timer += delta
    if growth_timer >= 1.0:
      growth_timer = 0.0
      all non-neutral countries: army_strength += 1
      run_ai_turns()
      update_hud()
      queue_redraw()
```

---

## 🖥️ UI Structure

```
UI (CanvasLayer)
├── MainMenu          ← shown during "menu" phase
└── HUD               ← shown during gameplay
    ├── TopBar
    │   └── CountryInfo / FactionInfo labels
    └── BottomBar
        ├── GameStatus label
        └── ActionButton (hidden most of time; shows on game over)
```

---

## 🗺️ Game Phases

```
"menu"
  ↓ [Start Game button]
"starting_selection"   ← click any neutral country
  ↓ [Country claimed]
"waiting_for_first_move"   ← must attack to proceed
  ↓ [First attack made]
"playing"   ← ongoing game loop
  ↓ [Win or lose condition met]
"game_over"   ← Play Again / Try Again button → back to "menu"
```

---

## 🗓️ Feature Roadmap

### ✅ Done (v0.1 — MVP)
- [x] 3D rotating globe with equirectangular map
- [x] Country hover highlighting (white border)
- [x] Country selection (gold border)
- [x] SVG → JSON country polygon pipeline
- [x] Point-in-polygon hit detection on globe
- [x] Faction system (player + 3 AI)
- [x] Starting country selection phase
- [x] Combat resolution (attack / reinforce)
- [x] Troop growth over time
- [x] Basic AI (random expansion)
- [x] Win/lose condition detection
- [x] HUD: country name, owner, troop count
- [x] Camera drag (right-click) and zoom (scroll wheel)

### ✅ Done — v0.2 (Gameplay Polish)
- [x] **Army strength labels** on globe (float text over each country)
- [x] **Troop count display** per country on the map texture
- [x] **Attack animation** — flash/pulse effect on attacked territory
- [x] **Sound effects** — click, attack, capture, victory/defeat
- [x] **Province conquest cooldowns** — prevent combat spamming
- [x] **Speed control** — pause, 1×, 2×, 4× game speed


### ✅ Done — v0.3 (AI Improvements)
- [x] **Smarter AI targeting** — prioritize weak neighbors, avoid 2-front wars
- [x] **AI blob strategy** — try to stay contiguous
- [x] **Difficulty setting** — Easy / Normal / Hard (affects AI aggressiveness)

### ✅ Done — v0.4 (Map & Data)
- [x] **Proper adjacency database** — replace centroid-distance heuristic with exact borders
- [x] **Island chains** — special naval connection rules for non-contiguous territories
- [x] **Country info panel** — show GDP, population (flavor/cosmetic)
- [x] **Historical starting scenarios** — e.g., WW2, Cold War

### ✅ Done — v0.5 (Visual & UX)
- [x] **Atmospheric glow** on globe edges
- [x] **Starfield background**
- [x] **Night-side shader** (dark side of globe)
- [ ] **Country name labels** (Deferred/Backlog)
- [x] **Minimap** (2D flat view alongside the globe)
- [x] **Animated borders** during active conflict

### 🔲 Planned — v1.0 (Release)
- [x] **Save/Load** game state
- [x] **Main menu** background animation
- [x] **Settings screen** (resolution, graphics, audio)
- [x] **Credits screen**
- [x] **Achievements** (first conquest, world domination, etc.)

---

## 🐛 Known Issues

| Issue | Status | Notes |
|---|---|---|
| Adjacency uses centroid distance | Active | Works well for continents; island nations may feel inconsistent |
| No troop labels on globe | Backlog | Need to implement 3D text or texture overlay |
| AI can attack across oceans | Active | Distance threshold allows some unrealistic attacks |
| No undo / confirm for attacks | Backlog | Easy to misclick |

---

## 📁 Key Files

| File | Purpose |
|---|---|
| `new-game-project/main.gd` | Main game controller |
| `new-game-project/game_state.gd` | Autoload singleton — all game data |
| `new-game-project/map_2d.gd` | 2D map renderer (SubViewport texture) |
| `new-game-project/parse_svg.js` | SVG → JSON country data pipeline |
| `new-game-project/assets/world_blank.svg` | Source world map |
| `new-game-project/assets/world_regions.json` | Generated country polygons |
| `new-game-project/docs/world_gen.md` | Full pipeline documentation |
| `.agents/AGENTS.md` | Agent instructions for this workspace |
