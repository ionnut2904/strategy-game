# Future direction — UI overhaul + build-mechanic rework (parked)

**Status: parked / not scheduled.** Captured 2026-12-09 so the ideas are not lost. None of this
is committed work yet; both are candidates for a future milestone after the region work lands.

## 1. The vision (human, 2026-12-09)

- The current UI "looks like something you'd see in a browser game" — functional but dated.
  A full **UI overhaul** is a possible future milestone.
- The **build mechanic may be reworked** (regional buildings: fortification / industrial /
  radar / logistics, tapped per region). Any UI redesign should be designed *together with* the
  build mechanic, not stacked on top of it.
- Sequencing: after the raw admin-1 region adoption (leg 2g) lands and the game is playable.

## 2. Parked idea — selective region visibility (UX)

Ship maximum region detail (raw ~4,591) but only *draw* what the player is looking at or has
pinned:

- **Hover-peek** — mouse over a region → highlight its borders + a stats tooltip (name, owner,
  population, income, buildings). Reuses the existing hit-test
  (`map_2d.get_subnational_region_at_pixel` / `vector_map_2d.get_subnational_at_mercator`).
- **Own-country always-on** — the existing subdivision-borders toggle (`show_sub`), scoped to the
  player's country, so you can see where you build.
- **Pin list** — pin any region (inspector / hotkey) to an always-visible shortlist for war /
  economic-investment targets, persisted in the save.
- **Perf synergy:** fewer visible borders = fewer draw calls → helps the 120 ms gate and the
  optimization we deferred. The dense map becomes a feature (peek anywhere), not a perf problem.

### Open questions (before this becomes a feature card / prompt)

- Is "building mode" the existing borders/build toggle (scoped to own country) or a new mode?
- Hover-peek on mouse-over only, or also pin-on-click? What goes in the tooltip?
- Pins persisted in the save (survive reload), or per-session?

## 3. Connection

The region-visibility UX is a piece of the eventual UI overhaul; the build-mechanic rework and
the UI redesign should be planned together (the hover / build / pin interactions touch both).
Fold the confirmed direction into `ROADMAP.md` once it is scheduled.