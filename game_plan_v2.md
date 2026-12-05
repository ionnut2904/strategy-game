# Game Plan — Strategic World Conquest II: Fluid Fronts

A grand strategy project built in Godot 4.7 designed to match and exceed the mechanical depth of *Hearts of Iron IV*. By shifting from rigid, binary province-swapping to a subnational administrative region system with fluid, dynamic frontlines and coordinate-based factory placement, the game offers a realistic representation of modern and industrial-era warfare on an interactive 3D globe.

---

## 🎯 Core Concept & Scope

| Feature | Strategic World Conquest I (MVP) | Strategic World Conquest II: Fluid Fronts |
| :--- | :--- | :--- |
| **Complexity Level** | Casual Arcade Strategy | Hardcore Grand Strategy (HoI4-level) |
| **Map Resolution** | 201 Countries (National Level) | ~3,000 Administrative Regions (Subnational Level) |
| **Borders & Fronts** | Static boundaries; instant province capture | Fluid Fronts; dynamic push-and-pull lines |
| **Industrial Model** | Automatic troop growth (+1 per country/sec) | Detailed resource extraction, factory production, equipment templates |
| **Building Mechanics** | None | Free-form spatial construction (lat/lon placement) with dynamic pricing |
| **Logistics** | Instant transfers (Centroid < 35° adjacency) | Supply nodes, rail networks, bottlenecks, distance decay |
| **Military Unit Depth** | Country-wide troop numbers | Customized Division Templates (Infantry, Armor, Artillery, Air wings) |

---

## 🌍 The Scaled-Up World Map

To support zooming in on local battles, cities, and custom factory nodes, the 3D globe and underlying map rendering must be scaled up significantly.

```
+-------------------------------------------------------------+
|                     3D GLOBE (SphereMesh)                   |
|  - Dynamic LOD (Level of Detail) tessellation              |
|  - Dual-Viewports (Dynamic Global and Local Ortho)         |
+-------------------------------------------------------------+
                              |
                              v
+-------------------------------------------------------------+
|                  2D SUBVIEWPORT TILESTREAM                  |
|  - Base 16384 x 8192 Equirectangular Map Split into Tiles   |
|  - Spatial Indexing (Quadtree) for region & factory queries  |
|  - Layered Shaders: Terrain, Regions, Fluid Front, Weather |
+-------------------------------------------------------------+
```

### 1. Spatial Resolution
* **Administrative Subdivisions:** Countries are split into their first-level administrative divisions (e.g., US states, Romanian counties, German states, Japanese prefectures). Rather than 10,000 artificial provinces, the game uses these ~3,000 real-world subnational regions, preserving natural historical and political boundaries.
* **Coordinate Precision:** Coordinates transition from float-based 2D projection to double-precision latitude/longitude maps. Camera navigation uses local coordinate shifts (Origin Centering) to prevent jitter when zoomed into micro-locations like factories and cities.
* **Zoom-Dependent Details (LOD):**
  * **Global Orbit (Far):** Shows nation borders, political colors, capital cities, and major theatre-level front lines.
  * **Regional Command (Mid):** Shows region boundaries, supply hubs, rail networks, individual divisions, and the active bending frontlines.
  * **Tactical Placement (Near):** Reveals terrain features, localized factory models, city street layouts (represented procedurally), fortifications, and coordinate-specific combat effects.

---

## 〰️ Fluid Front Line Mechanics

Traditional strategy games switch province ownership instantly. In *Fluid Fronts*, frontlines are represented as continuous, dynamic bezier splines that push, pull, stretch, and bend across regions based on local troop concentrations.

```
       [REGION A - Owner: Player]                  [REGION B - Owner: AI]
   ========================================================================
   |      (Div A)                                                         |
   |         |                                                            |
   |         v                                                            |
   |   ~~~~~~~~~~~\   <-- Fluid Front Line Spline (Bends under pressure)  |
   |               \_____                                                 |
   |                     ^                                                |
   |                     |                                                |
   |                  (Div B)                                             |
   ========================================================================
```

### 1. Mathematical Representation
* **Influence Grid:** Under the hood, the map maintains a 2D float-based influence grid (or cell-based heightfield mapping) tracking military pressure.
  * Friendly divisions radiate positive influence; enemy divisions radiate negative influence.
  * The **Front Line** is the contour line where the net influence is zero (`influence = 0`).
* **Bezier Splines:** The zero-contour is vectorized into a series of smooth Bezier curves (using `Line2D` and 3D Bezier generation) that render on the globe as glowing, active tactical lines.
* **Partial Region Ownership:** A region's resource output, population recruitment, and factory efficiency scale dynamically with the percentage of the region's area behind the friendly side of the frontline.

### 2. Tactical Frontline Operations
* **Push-and-Pull Combat:** Divisions attack along vectors normal (perpendicular) to the frontline. Winning battles pushes the contour line into enemy territory.
* **Dynamic Entrenchment:** Divisions stationed along a stable portion of the front line build up entrenchment bonuses, bending the line into defensive arcs.
* **Encirclement & Pockets:** If the frontline wraps around a group of units and closes on itself, a "pocket" is formed. Units inside the pocket are cut off from the main supply network, suffering immediate combat penalties and attrition until rescued or destroyed.

---

## 🏭 Free-Form Factory Placement & Economy

Industrialization is spatial. Instead of abstractly clicking a button to add a factory to a region list, players manually place buildings on the physical map using coordinate-based placement.

```
   [PLAINS]                  [MOUNTAINS]                [CITY / CAPITAL]
   - Infrastructure: High    - Infrastructure: Low      - Infrastructure: Max
   - Combat Risk: Medium     - Combat Risk: Low         - Combat Risk: High
   - Cost Multiplier: 1.0x   - Cost Multiplier: 2.5x    - Cost Multiplier: 1.5x
   +-----------------------+ +------------------------+ +-----------------------+
   |  [Factory Asset]      | |      [Factory Asset]   | |   [Factory Asset]     |
   |  Plains Coordinate    | |      Mountain Coord    | |   City Center Coord   |
   +-----------------------+ +------------------------+ +-----------------------+
```

### 1. Construction Pricing Model
The cost (in construction output/allocated construction factory days) to build a factory at coordinate $(lat, lon)$ is calculated dynamically:
$$\text{Cost} = \text{BaseCost} \times T_{multiplier} \times I_{factor} \times D_{nodes}$$

Where:
* **Terrain Multiplier ($T_{multiplier}$):**
  * Plains: $1.0\times$
  * Hills: $1.3\times$
  * Forests: $1.5\times$
  * Mountains: $2.5\times$ (requires excavation)
  * Swamps: $2.0\times$ (requires drainage)
* **Infrastructure Factor ($I_{factor}$):** Scales inversely with local infrastructure. High infrastructure (near cities/railways) provides a $0.8\times$ bonus; remote locations have a $2.0\times$ penalty.
* **Proximity to Nodes ($D_{nodes}$):**
  * **Resource Nodes:** Building near raw resource deposits (e.g. Iron, Oil) reduces transport cost and adds local assembly efficiency.
  * **Combat Fronts:** Building close to active frontlines is cheaper due to direct army logistics support but risks destruction. Building deep in the interior is safer but requires long transport paths.

### 2. Unified Industrial Model (Factory Allocation)
Instead of building distinct "Civilian" or "Military" factories, all built factories are **Unified Industrial Complexes**. Players dynamically allocate their active factory capacity across several operational pools:
* **Construction (Civilian Infrastructure):** Allocate factories to build new factories, railways, ports, supply hubs, and fortifications.
* **Manufacturing (Military Production):** Allocate factories to specific equipment lines (e.g. rifles, tanks, artillery, aircraft) to supply frontline divisions.
* **Resource Processing & Synthesis:** Refine raw resources (Coal, Iron, Oil) or synthesize secondary resources (such as Rubber).
* **Naval Dockyards:** General factories placed on coastal coordinates can be toggled to operate as shipyards for ship and convoy construction.

*Allocation Mechanics:* Players use an interactive allocation UI to assign percentages or specific numbers of factories to various tasks. However, shifting factory roles is not free or instant:
* **Retooling Costs & Delays:** Shifting a factory to a different role (e.g., from Infrastructure Construction to Tank Manufacturing) incurs a **Retooling Cost** (paid in treasury/materials) and a **Retooling Delay** (a temporary productivity penalty during which the factory generates zero output as machinery is refitted).
* **Industrial Equipment Requirements:** Retooling factories requires specialized *Industrial Tooling Equipment* (precision machinery and tooling jigs), which must either be produced in-house beforehand or imported from other industrial nations.
* **Researchable Tooling Technology:** Retooling speed, tooling production cost, and conversion efficiency modifiers are unlocked via the tech tree (e.g., "Precision Calipers," "Flexible Assembly Lines," "Heavy Hydraulic Presses").

---

## 🪵 Logistics & Supply Networks

Military operations are constrained by logistics. In *Fluid Fronts*, supply flows dynamically from Supply Capitals to the front line through a coordinate-based network.

```
  [Supply Capital] =====(Railway: Level 5)=====> [Supply Hub] -----(Truck Fleet)-----> [Fluid Front]
        |                                             |                                     |
    Produces                                      Distributes                           Consumes
    Supply                                        Over Land                             Equipment
```

### 1. Supply Hubs & Rail Lines
* **Supply Capitals:** Every faction has a primary supply capital radiating supply value.
* **Rail Networks:** Players lay down rail tracks connecting coordinates. Rail levels (1 to 5) determine how much supply capacity can travel from the capital to regional **Supply Hubs**.
* **Supply Hub Distribution:** Supply hubs distribute supplies to divisions within a coordinate radius. The distribution efficiency degrades based on:
  * Distance to the hub.
  * Terrain (mountains/forests block supply trucks).
  * Weather (mud, winter blizzards).
  * Infrastructure level of the regions passed.

### 2. Attrition and Bottlenecks
* If divisions exceed the local supply limit, they suffer **supply bottlenecks**.
* Bottlenecked units cannot recover organization, take active attrition damage (losing equipment), and combat statistics fall up to 90%.

---

## ⚔️ Division Designer & Combat System

Divisions are no longer represented by a single number. They are complex tactical entities constructed via the **Division Designer**.

```
+--------------------------------------------------------+
|                   DIVISION DESIGNER                    |
|                                                        |
|   [Frontage Footprint: 4.5km] [Soft Attack: 150]       |
|   [Armor: 15]                 [Hard Attack: 45]        |
|                                                        |
|   +-----------+  +-----------+  +-----------+          |
|   | Infantry  |  | Infantry  |  | Infantry  | (Line)   |
|   +-----------+  +-----------+  +-----------+          |
|   | Artillery |  | Artillery |  | Anti-Tank | (Support)|
|   +-----------+  +-----------+  +-----------+          |
|   | Light Tank|  | Light Tank|  | Engineers | (Armor)  |
|   +-----------+  +-----------+  +-----------+          |
+--------------------------------------------------------+
```

### 1. Division Templates
Players use Army Experience to design templates combining regiments:
* **Infantry Regiments:** Provide high defense and hit points (HP), low cost.
* **Artillery Regiments:** High soft attack (effective against infantry), low armor.
* **Armor Regiments (Tanks):** High hard attack, high armor, high breakthrough, high fuel consumption.
* **Support Companies:** Engineers (entrenchment), Recon (tactics), Logistics (reduces supply needs).

### 2. Equipment Production Lines
To field a division, military factories must build the required equipment. If a division lacks infantry equipment (rifles) or tanks, its combat efficiency scales down to the percentage of equipment filled.

### 3. Combat Stats & Resolution
When combat occurs along a frontline segment:
* **Frontline Footprint & Density (Replacing Combat Width):** Because the frontline is a fluid spline, abstract combat width is obsolete. Instead:
  * **Frontage Capacity:** The physical length of the active frontline spline segment (in kilometers) determines how many divisions can fight side-by-side effectively.
  * **Division Footprint:** Each division has a *Frontline Footprint* (in km) representing the space it occupies. Modern motorized or armored divisions have wide footprints; specialized defense forces have compact footprints.
  * **Tactical Congestion (Overcrowding):** Shoving too many divisions onto a short spline segment creates a congestion penalty. Units lose organization recovery rate and become highly vulnerable to coordinate-based artillery shelling and air strikes.
  * **Frontline Thinning:** If a segment's length increases (the spline stretches) and too few divisions are assigned to cover it, their frontage density drops, resulting in a defensive penalty that allows enemy divisions to punch through and split the line.
* **Soft vs. Hard Attack:** Soft attack hits unarmored targets; Hard attack penetrates armored targets.
* **Breakthrough & Defense:** Determines how easily a division avoids taking damage while attacking or defending.
* **Direct Tactical Commands (Replacing Randomized Tactics):** Unlike HoI4's randomized commander rolls, "tactics" in this game are active, physical orders issued by the player or AI to divisions or frontline segments. These orders have no arbitrary "magic buffs" and succeed or fail based purely on assets and logistical support:
  * **Advance / Push:** Orders units to advance. Pushing into enemy lines consumes extra fuel/ammo. Trying to push a line without air superiority or coordinated artillery support results in heavy losses and rapid organization depletion.
  * **Tactical Withdrawal:** Directs divisions to conduct a controlled fallback. The divisions pull back safely, allowing the frontline spline to bend backward dynamically. This is used to shorten the front, lure the enemy into an encirclement pocket, or retreat behind defensible terrain (rivers, mountains).
  * **Chokepoint / Bridge Push:** Orders units to force a crossing or mountain pass. This forces divisions into a narrow frontage footprint, leaving them highly vulnerable to defensive fire and shelling unless supported by specialized engineering equipment or close air support.
  * **Suppression / Entrenchment Hold:** Orders units to cease movement and hold. Increases entrenchment growth rate and defensive cohesion at the cost of zero offensive pressure.

---

## 🏛️ Politics, Emergent Systems, & Tech

Rather than relying on scripted National Focus Trees, all historical and political developments are governed by systemic game mechanics. Geopolitics, crisis escalation, and domestic mobilization emerge dynamically from the state of the world (resource counts, economic stability, threat levels, and neighbor profiles).

```
       +---------------------------------------------+
       |           EMERGENT GEOPOLITICS ENGINE       |
       |                                             |
       |      [ World State Evaluator ]              |
       |         /          |          \             |
       |        v           v           v            |
       |  {Shortages}   {Treaties}   {Domestic}      |
       |        |           |           |            |
       |        v           v           v            |
       |  [Trade/War]   [Alliances]  [Rebellion]     |
       +---------------------------------------------+
```

### 1. Political Resources
* **Political Power (PP):** Earned daily. Spent enacting laws (Conscription, Trade, Economy), managing internal cabinets, and issuing diplomatic demands.
* **Stability:** Affected by consumer goods supply, combat losses, and regional security. Low stability triggers strikes or localized regional separatist movements.
* **War Support:** Scales with dynamic threat levels (expansion of rival factions) and propaganda campaigns. High war support unlocks industrial mobilization.

### 2. Emergent Dynamics & Dynamic Crises
Instead of focus-tree timers, changes in faction behavior or ideology are driven by system loops:
* **Resource Scarcity Crises:** If a country is cut off from a vital resource (e.g., Oil) for too long, the AI automatically evaluates diplomatic alternatives (offering lucrative trade deals), tech adjustments (prioritizing synthetic conversions), or military expansion (conquering adjacent resource nodes).
* **Ideological Realignment:** Internal movements grow based on trade partnerships, neighbor pressure, and internal stability. If communist factions border a democratic nation with low stability, communist influence increases naturally, triggering dynamic coups or civil wars if unchecked.
* **Tension Escalation:** Aggressive expansions increase global threat. Neighbors of the aggressor form mutual defense coalitions organically based on shared vulnerability rather than pre-scripted focus tree alliances.

### 3. Technology & Doctrinal Evolution
* **Tech Trees:** Research slots are allocated to unlock advanced equipment models (e.g., 1939 Rifles, 1941 Medium Tanks).
* **Experience-Driven Doctrines:** Land, Air, and Naval doctrines are unlocked using military experience gained from active combat, training maneuvers, or military advisor attachments. Doctrines cannot be acquired passively; they require active military investment.

---

## 🛠️ Godot 4 Technical Architecture

To build *Fluid Fronts* without killing performance, the engine architecture must use data-oriented structures and custom shaders.

### 1. File & Data Structures
```
E:\Projects\idk-demo-v2\
├── project.godot
├── autoloads\
│   ├── game_state.gd      # Global state (political entities, treaties, date-time)
│   ├── rules_engine.gd    # Combat formulas, construction rates, tech progression
│   └── logistics_db.gd    # Tracks supply grids, railway links, throughput
├── core\
│   ├── globe_3d.tscn      # 3D MeshInstance3D (Globe, atmosphere, stars)
│   ├── globe_3d.gd        # Raycast detection, LOD level controller, rotation
│   ├── map_renderer.tscn  # SubViewport containing MapRenderer2D
│   └── map_renderer.gd    # Draw calls for country fills, frontlines, factory markers
├── components\
│   ├── frontline_manager.gd # Computes zero-influence spline lines
│   ├── division.gd        # Division class (equipment, templates, location, stats)
│   └── factory_node.gd    # Spatial factory instance (lat/lon, type, production line)
└── data\
    ├── regions.json       # Polygons, centers, names, initial owner for 3000 regions
    └── tech_tree.json     # Tech nodes, requirements, modifiers
```

### 2. Frontline Shader Rendering
* Rendering 3,000 regions and moving frontlines in real-time requires drawing to a dynamic texture.
* **Dynamic Canvas Layering:**
  * **Base Texture:** Earth terrain diffuse map.
  * **Political Layer:** Region fill polygons drawn via custom shaders using `MultiMeshInstance2D` for max performance.
  * **Frontline Overlay:** The Bezier splines are compiled into a distance-field shader overlay. This draws the glowing, pulsing combat boundary and applies a localized "fog of war" shader.

---

## 🗓️ Implementation Roadmap

### Phase 1: High-Resolution Globe & Regions (Week 1–3)
- [ ] Source a high-resolution subnational SVG map (3,000 regions).
- [ ] Write an updated `parse_svg_v2.js` parser to extract subnational polygons, calculate regional centroids, and link them to parent countries.
- [ ] Build a subdivided LOD SphereMesh in Godot 4.7.
- [ ] Implement double-precision geographic-to-pixel coordinate conversions.

### Phase 2: Fluid Frontline Simulation (Week 4–6)
- [ ] Set up the 2D Influence Grid (dynamic float matrix) tracking military presence.
- [ ] Write the contour-finding algorithm to vectorize the zero-influence line into Bezier curves.
- [ ] Implement visual rendering of frontlines on the 3D globe using a custom shader overlay.
- [ ] Create dynamic region splitting: calculate what percentage of a region's polygon is on which side of the frontline.

### Phase 3: Spatial Industrialization & Construction (Week 7–9)
- [ ] Build the factory placement user interface: coordinate clicking and terrain detection.
- [ ] Program the dynamic pricing formula based on terrain, infrastructure, and node distance.
- [ ] Implement the spatial database (Quadtree) to manage factory coordinate instances.
- [ ] Design 3D building models/markers that project onto the globe surface when zoomed in.

### Phase 4: Production & Logistics (Week 10–12)
- [ ] Implement raw resource nodes (Iron, Oil, Rubber) on specific coordinates.
- [ ] Develop the logistics graph: supply capitals, rail routes, and regional supply hubs.
- [ ] Program supply flow calculations (Dijkstra-based pathfinding through rail capacity and distance decay).
- [ ] Build the production line interface: allocating factory capacity to equipment lines.

### Phase 5: Combat & Division Designer (Week 13–15)
- [ ] Build the Division Template Designer interface.
- [ ] Code the division movement and deployment mechanics: units lock onto the fluid frontline.
- [ ] Implement combat calculations (soft/hard attack, defense, breakthrough, organization).
- [ ] Program supply attrition and equipment losses.

### Phase 6: Political Systems & AI (Week 16–18)
- [ ] Create the technology research and Emergent Dynamics/Geopolitical Crisis databases.
- [ ] Write the diplomatic engine: political power, war declarations, trade networks, alliance coalitions.
- [ ] Develop the Grand Strategy AI:
  - Strategic AI: Allocates factories, researches techs, designs division templates.
  - Tactical AI: Positions divisions along the fluid frontline, plans breakthroughs, and attempts encirclements.

---

## 🔮 Core Differentiators & Gameplay Loop

When players launch *Strategic World Conquest II: Fluid Fronts*, they won't feel like they are playing a standard map-painter. 
1. **The Border Feels Alive:** Watching the front line physically warp, bulge under a tank offensive, and snap shut to encircle units creates an incredibly organic military simulation.
2. **True Strategic Geography:** Mountain passes aren't just defensive modifiers; they are physical blockades where building infrastructure is expensive, forcing supply lines through narrow valleys.
3. **Targeted Warfare:** Bombing campaigns aren't region-wide; bombers target the exact coordinates of the player's steel mills, forcing players to build anti-air batteries around vital coordinates.

This design shifts the focus of Grand Strategy from abstract UI clicks to true spatial planning and fluid battlefield maneuvers.
