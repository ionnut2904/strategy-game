# Changelog

All notable changes to the **Strategic World Conquest** project will be documented in this file.

## [2.0.0-alpha.58] - 2026-12-09

**D16 leg 2h: country geometry parity — the 3D globe and 2D Plan country land/borders now
derive from the adopted Natural Earth admin-1 linework, so a country outline and its state
borders are the same path (previously the 3D country layer used the coarse SVG: 98,738 vs
just under 1.3M subnational points).**

### Changed
- **`assets/world_regions.json`** — rebuilt as the union of each country's adopted admin-1
  regions: **201 countries / 4,202 rings / 520,913 points** (old: 201 / 1,642 / 98,738;
  **5.28×** the points, **2.56×** the rings), **31,678,240 bytes**, SHA-256
  `6D14C08D…D45370`. Total lon/lat country area **12,817.30 → 12,820.10 deg² (+0.0218%)**;
  the small gain is the old duplicate/degenerate rings (NZL) plus shared-edge rounding.
  Country holes are dropped exactly like the previous country layer (enclave countries render
  on top); 4 holes dropped. **`assets/world_adjacency.json` is unchanged** (same 201-country
  SHA-256); the geometry-derived adjacency diff is listed below as a deferred gameplay decision.
- **`scenes/vector_map_2d.gd`** — the 2D Plan country layer is now **full detail for all 201
  base countries**. The superlinear triangulation is precomputed offline in
  `assets/world_country_2d.bin` (201 countries, **520,683 Mercator points / 2,646,837 fill
  indices**, 22.0 MB), so the runtime builds the country fill/pick/hover rings verbatim at
  ~0.93 s cold (cache load 19–23 ms). The build is still **streamed**: 39–40 frames, **max
  69.6 ms**; assembly is split into fill (65–79 ms), border chunks by country (8–15 ms/frame)
  and the final swap (37–39 ms). The old 3,600-point cap remains only as the fallback for
  **dynamically split/merge children**, whose geometry is not in the static cache. The
  always-on dark base border keeps a **60k** per-country budget (RUS/USA/GBR/UKR full; CAN
  60k of 67.8k) and is drawn at **0.70** screen-relative half-width under the full admin-1
  border's 0.78, so it no longer forms a wider dark fringe around the state line; the visible
  country border/hover/selection and fill are full detail. Live conquests still rebuild the
  touched countries synchronously for an immediate palette swap; a change that lands
  mid-stream is replayed after the current assembly.
- **`scenes/map_2d.gd`** — the 8,192×4,096 palette/texture path gets a **2,000-point
  per-country cap** (the 3D texture cannot resolve more) and stops adding untriangulable
  degenerate rings to the fill mesh; 25 such rings keep their outline only, `tri_empty=0` and
  no more `Invalid polygon data` canvas errors.

### Added
- **`assets/world_country_2d.bin`** + **`tools/build_country_2d_cache.gd`** — offline
  full-detail 2D Plan country fill/pick/hover cache (201 base countries, exact source-content
  SHA per country so a changed/split country never reuses stale geometry) and its builder.
  Regenerate with
  `godot --headless --path new-game-project -s res://tools/build_country_2d_cache.gd`.
- **`tools/rebuild_country_geometry.py`** — reproducible gated build for the country layer:
  dry-run by default, `--write-staging`, `--seal-staging`, `--install-authoritative` with a
  pinned pre-change baseline, LF JSON, hash-sealed install/rollback, ATA special case and
  `world_adjacency.json` untouched-hash enforcement. Source data is the installed
  `world_regions_subnational.json` + the pinned authored country baseline.
- **`tools/diag_country_parity_probe.gd`** and **`tools/diag_country_ring_tri.gd`** — gate
  probes for the streamed 2D/3D country build, per-country costs and per-ring triangulation
  failures (they identified the Greenland/DNK ring below).

### Fixed / special cases
- **Greenland (DNK)** — the union's main ring (15,552 points, 648 deg²) is valid in shapely
  but rejected by Godot's ear-clipping triangulator, which would have dropped ~648 deg² from
  the 3D land mesh. A **targeted 0.002° topology-preserving clean of DNK only** makes it
  triangulable (12,736 points on that ring, ~0.2 km) while every other country keeps its exact
  union. `diag_mesh_coverage` now reports only the **pre-existing ATA** polar-ring shortfall
  (5,986.47 deg², identical to the baseline); no new country is missing.
- **Antarctica (ATA)** retains the authored country geometry (its polar ring is not
  antimeridian-safe to dissolve); its 3D coverage limitation predates and is unchanged.
- **2D Plan vs 3D**: the 3D globe always uses the full union (except the DNK clean); the 2D
  Plan base countries now use the same full union for fill, picking and the hover/selection
  outline (the visible thick white border), so they share the admin-1 linework. A conversion
  check confirms the country polygons and the union of the installed regions are
  geometrically identical (symmetric difference 0, Hausdorff distance 0 for RUS/GBR/UKR/CAN/
  USA/HRV; GEOS drops a few collinear vertices, which does not change the line). Only the
  dynamic conquest-split children fall back to the capped live path, and the always-on dark
  base border (narrower than the state border) keeps a 60k budget.

### Verified
- **Country build frame budget PASS**: cache load **19–27 ms**; streamed startup 39–40
  frames, **max 69.6–113 ms**, avg ~20 ms; assembly fill **65–79 ms**, border chunks
  **8–17 ms/frame**, final swap **37–62 ms**; every measured step under 120 ms. Live conquest
  (synchronous path) ~270 ms with the full-detail fill + 60k base border (old capped path
  ~121 ms); the strict A3 gate is subnational.
- **2D Plan**: full-detail cold build **0.91–1.10 s**, **520,683 Mercator points / 2,646,837
  fill indices**; per-country worst **57–101 ms** (RUS 100.6, USA 99.9, CAN 79.3 at the 60k
  base-border budget). **2D texture**: 1.04–1.14 s, `tri_empty=0`.
- **3D globe**: full boots in **357–388 ms** (one-time; in-play rebuilds stream with the
  existing budget); land verts 560,924 / indices 1,774,227 / border verts 1,033,072.
- **A3 120 ms gate PASS** on the unchanged subnational dataset (vector max 100.1 ms, pixel
  105.2 ms). Smoke `--quit-after 130` exit 0, `Loaded 201 countries / 4,591 subnational
  regions / 174 capital cities`, `COUNTRY2D|CACHE` 201 countries, no `SCRIPT ERROR`, no
  `TRIANGULATION_FAILED`, no `Invalid polygon data`.
- **`diag_mesh_coverage`**: only ATA (pre-existing); **`diag_split_seam`** PASS (area ratio
  1.0, 0 interior seams); **`diag_b1_save_migration`** PASS; **`diag_b1_economy`** PASS;
  **`diag_vector2d_cache_verify`** PASS (cold 1.10 s / warm 253 ms / conquest 270 ms);
  **`diag_2d_sub_conquest_visible`** **32/32 PASS** (including dataset reload during the
  startup country stream).

### Deferred (explicit)
- **Country adjacency regeneration**: the new geometry's proximity graph yields **390 pairs
  vs the shipped 383** — 7 added, 0 removed: `BHR-QAT`, `ESP-GBR`, `GRD-VCT`, `ITA-VAT`,
  `KNA-NLD`, `NIC-SLV`, `RUS-USA`. `RUS-USA` is balance-sensitive, so this visual leg keeps
  the authored 383-pair graph; regenerate in a separate gameplay-reviewed leg.
- Broader 2D/texture optimization: the 3D palette texture still uses a 2,000-point per-country
  cap, and dynamic conquest-split children still use the capped fallback; region-count
  reduction and further optimization remain deferred.

## [2.0.0-alpha.57] - 2026-12-09

**D16: raw Natural Earth admin-1 adopted — 4,591 subnational regions (4,590 atoms + KAZ-17
Baikonur), the exact map Region Studio renders. No merging, no value-equalization, no
simplification. Optimization and region-count reduction are explicitly deferred.**

### Changed
- **`assets/world_regions_subnational.json`** — **4,591 regions / 8,511 rings / 1,285,398 points**,
  exact `{id,name,parent_country,center_2d,polygons}` schema; supersedes the 1,086-region dataset.
  Natural Earth source detail is now shipped directly (TUR 81, ESP 52, ROU 42, FRA 121, GBR 280,
  USA 73 regions), so the former merged blobs are gone by construction.
- **`assets/region_id_map.json`** — 4,752/4,752 legacy ids resolve (4,590 identity); reverse
  max-overlap/nearest ownership computed for all 4,591 new regions (4,414 overlap, 177 nearest,
  0 missing). Every current 1,086-region save id also exists in the raw dataset.
- **`assets/world_stats.json`**, **`assets/coverage_report.json`**,
  **`assets/region_populations.json`**, **`assets/region_features.json`** — rebuilt from the new
  geometry: 4,591 regions, population **8,151,314,661** in the country, region and hook sums,
  4,572 regions with population (19 zero), KAZ-17 66,877 population / 36,175 urban centre.
- **`assets/world_adjacency.json`** — unchanged (201 countries, same SHA-256).

### Added
- **`tools/regenerate_regions_v12.py --keep-all`** (+ `--write-staging`, `--seal-staging`,
  `--install-authoritative`) and the matching `regenerate_regions_v12.gd` passthrough: raw
  emission of every source atom, keyhole-host locking (41 host regions / 44 keyholed holes, 0 ring
  changes), the Vatican tiny-feature floor, KAZ-17 from `map-editor/data/baikonur_region.json`, a
  pinned pre-raw save-migration baseline, a hash-sealed install with backup/rollback, and LF JSON
  output for hash stability.
- **`generate_world_stats.py`** now writes LF JSON (the repo stores these assets with `eol=lf`;
  this keeps the committed blob hash, `world_stats.meta.region_basis.sha256` and the installed
  bytes identical).

### Verified
- **A3 120 ms gate PASS** on the authoritative dataset (six runs): vector max 87.2–97.6 ms, pixel
  max 95.8–117.2 ms (worst headroom 2.8 ms). Smoke `--quit-after 120` exit 0 with
  `Loaded 201 countries / 4,591 subnational regions / 174 capital cities`, no `SCRIPT ERROR` and
  no `TRIANGULATION_FAILED`.
- **Save migration `SAVEMIG_PASS failures=0`**; hooks/coverage PASS; `SPLITOPS_PASS` (18 checks)
  and `SEAM_DONE` (the alpha.51 split/merge fix exercised together with this write);
  `B1ECON_PASS`; `V2DCACHE_PASS`; keyhole 44/44 excluded in lon/lat and pixel, 44 slits, 0
  keyhole-ring triangulation failures; Python and Godot validators PASS (0 schema errors, 0 bad
  centres).
- **21 source-inherited raw-ring triangulation failures retained/reported** (20 sub-pixel islands
  + DNK-8 Sermersooq 107.78°²); dropping the sub-pixel rings would erase Monaco/Gibraltar/Macau.
  None are keyhole rings, and the shipped subnational render paths do not triangulate fills.
- Full report: `docs/b1-d16-leg2g-write.md`.

## [2.0.0-alpha.56] - 2026-12-09

**Map editor: restored the Baikonur lease as editable KAZ-17, removing the unexplained hole in
Qyzylorda and raising the bundled map to 4,591 regions. Tooling only — game runtime and assets are
untouched.**

### Added
- **`map-editor/data/baikonur_region.json`**: the Natural Earth “Baykonur lease in Qyzylorda”
  feature (64-point polygon, `adm0_a3 = KAB`) converted to the native region schema as `KAZ-17`
  “Baikonur”, parent `KAZ`.
- **Build integration**: when building the default admin-1 source, `build_editor.mjs` merges the
  correction into the compact map before gzip/base64 embedding. Custom `--source` maps are left
  unchanged. Missing correction asset fails clearly.
- The bundled editor now has **4,591 regions / 1,285,398 points / 8,511 rings**; country picker
  KAZ lists **17 regions**; Baikonur is selectable, recolourable, mergeable, and deletable.

### Why
Natural Earth’s Qyzylorda polygon has a keyhole hole for the leased cosmodrome, and a separate
`KAB`-coded feature. The game’s 201-country conversion dropped the `KAB` feature because it is not
a supported country code, leaving the hole visible as an empty cutout. Restoring the lease as KAZ-17
fills it without hiding the enclave. Deleting KAZ-17 re-exposes Qyzylorda’s source hole (expected).

### Verified
- Headless Chromium: 4,591 regions load; `store.pickAt(63.383897, 45.97833)` returns only
  **KAZ-17 Baikonur**; the formerly empty center is filled; inspector shows Baikonur (KAZ-17 · KAZ,
  64 points, 1 ring, 0.755 deg²); Data country filter KAZ shows 17 rows including Baikonur and
  Kyzylorda; zero page/console errors. US states and the 73-region US country view remain unchanged.

## [2.0.0-alpha.55] - 2026-12-09

**Map editor: dialog actions no longer depend on native HTML form submissions. Fixes Create zone
appearing dead inside a sandboxed preview (the merge dialog opened, but the form submit was
blocked). Tooling only — game runtime and assets are untouched.**

### Fixed
- **Create zone / Download JSON / Confirm / Done** are now `type="button"` controls with direct
  click handlers (plus Enter handling in the merge/export dialogs) instead of form `submit`
  buttons. Sandboxed iframe previews without `allow-forms` block native form submissions, which
  made the dialog open but do nothing when Create zone was clicked.
- The confirm dialog’s Cancel and Confirm actions are script-driven too, so delete confirmations
  and discard prompts work in the same previews. The help dialog’s Done button uses the existing
  scripted close path.
- Form `submit` listeners remain as harmless fallbacks; no `type="submit"` controls remain in the
  editor.

### Verified
- **Sandboxed iframe** (`sandbox="allow-scripts allow-same-origin"`, i.e. forms blocked): the
  merge dialog opened, **Create zone** and **Enter** both merged California + Nevada correctly, and
  the confirm dialog’s Cancel/Confirm buttons worked. No page/console errors.
- Normal Chrome: inspector merge button → Create zone click still merges; **Download JSON**
  produces `ne_10m_admin_1_states_provinces-edited.json` and closes the export dialog.

## [2.0.0-alpha.54] - 2026-12-09

**Map editor: merge controls now always respond and explain their precondition. Tooling only —
game runtime and assets are untouched.**

### Changed
- Added an always-visible **Merge** control to the top bar. With two or more regions selected it
  opens the merge dialog; with fewer it shows a guidance toast (“Shift/Ctrl-click another region,
  or drag a box”) instead of appearing to do nothing. The button label includes the current count.
- Added a **Merge with another region…** action to the single-selection inspector, a **Merge
  selected** action to the Data tab, and made the Zones-tab merge buttons clickable when the
  selection is too small so they also show guidance rather than sitting disabled.
- **Ctrl/Cmd-click** is now additive/toggle for map marquee and Data-list selection (plain map
  click already supported it); Shift continues to work. Status hints and help now say
  “Shift / Ctrl”.
- `openZoneDialog` now reports busy/dialog-open states and insufficient selections with toasts
  instead of silently returning; `showModal` failures are caught and surfaced; merge/submit
  exceptions are caught and shown as an error toast. The Create zone path itself is unchanged.

### Verified
- Headless Chromium: top-bar Merge with 0 or 1 selected shows the guidance toast and does not open
  the dialog; with 2 selected it opens the dialog and **Create zone** merges correctly. The
  single-selection button, Data-tab button, inspector button and Zones-tab button all reach the
  same working path. Ctrl-click added a second Data row and the resulting merge removed 2 regions,
  recorded `merged_from`, and produced zero page/console errors.
- Source modules still pass `node --check`; the 4,590-region admin-1 build and existing game-map
  loading remain unchanged.

## [2.0.0-alpha.53] - 2026-12-09

**Map editor: the bundled default is now the full Natural Earth admin-1 region layer (4,590
regions, all 50 US states), with a country picker for country-by-country curation. Tooling only —
game runtime and assets are untouched.**

### Changed
- **[map-editor/build_editor.mjs](map-editor/build_editor.mjs)**: default source is
  `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json` (derived from Natural
  Earth 1:10m Admin 1 – States, Provinces, public domain); falls back to the V12 candidate,
  current subnational map, or country map. Supports native JSON or GeoJSON via `--source`,
  converts GeoJSON features to native regions, computes missing centres, rounds to 5 decimals,
  gzips + base64-embeds the map (25.4 MB JSON → 8.1 MB gzip → 10.8 MB inline), and extracts the
  country code → display-name map from `state/game_state.gd`.
- **[map-editor/region_editor.html](map-editor/region_editor.html)**: default map is 4,590
  admin-1 regions / 1,285,334 points (all 50 US states; 73 US regions incl. DC/territories);
  single-file size ~11 MB. Boots in ~0.8 s, world first draw ~17 ms.
- **Data tab country picker**: country select (201 country codes, display names where available)
  filters the region list, sorts it alphabetically, and zooms to the country's main region cluster;
  "Select" selects every region of that country. Overseas territories are listed but excluded from
  the auto-zoom so e.g. USA lands on the lower 48. Single-region inspector also has an
  "Open <country> regions" jump button. Search matches country display names too.
- Country-filter selection no longer clears the current selection or re-renders the Data list on
  every selection change, preserving scroll/focus while browsing states.
- The separate `map-editor/map_data.json` sample is no longer generated by default (the map is
  embedded); `--write-sample` optionally produces it.

### Verified
- Headless Chromium: bundled map 4,590 regions, 50/50 US states present; country picker
  “United States of America · 73” filtered 73 rows, sorted alphabetically, and zoomed from 100% to
  ~568%; “Select” selected all 73; editing California, merged California + Nevada with boundary
dissolve (163–259 ms, one resulting region), delete + undo, zone recolour, search “United States”
  (73 rows), and loading the existing 1,086-region game map — zero page/console errors.
- Build still injects the MIT polygon-clipping banner; source modules pass `node --check`.

## [2.0.0-alpha.52] - 2026-12-09

**New tooling: `map-editor/` — a standalone visual 2D map editor for the region datasets.
Game runtime, assets and the conquest mechanic are untouched; this is an authoring tool for the
human-driven region work.**

### Added
- **[map-editor/region_editor.html](map-editor/region_editor.html)**: single-file offline editor
  (HTML/CSS/JS) that loads native region maps and GeoJSON and renders them on a canvas with
  wheel zoom, Space/middle/right-drag pan, fit-to-view, hover tooltips and level-of-detail path
  caching (the 1,086-region / 898,987-point dataset loads and first-renders in ~0.6 s on the test
  machine).
- **Selection & editing**: click select; Shift-click toggle; drag marquee (Alt = fully inside);
  click cycling for overlapping regions; Ctrl+A/Esc; searchable region list in the Data tab.
- **Grouping**: merge selected regions into a new region/zone ID (optional boundary dissolve via
  bundled polygon-clipping 0.15.7, MIT) or tag them as a zone without changing geometry. Zones
  tab supports select, edit, recolour, ungroup; merged zones retain `merged_from`.
- **Colors & properties**: per-region and per-zone colours, inline `name` / `parent_country`
  editing, arbitrary custom JSON properties, per-region auto colours derived from parent country.
- **Delete + undo/redo**: Delete/Backspace or UI button, confirmation for 25+ regions, command
  history for every edit (including geometry/order restore).
- **Export JSON**: compact or pretty-printed, with or without editor metadata
  (`color`, `zone_*`, `merged_from`); the extra fields are additive and ignored by the game.
- **[map-editor/build_editor.mjs](map-editor/build_editor.mjs)**: reproducible inline bundler for
  the app modules, vendor library, license text and embedded sample; also generates
  `map_data.json`.
- **[map-editor/README.md](map-editor/README.md)**: usage, input schema, shortcuts, game
  integration notes, extension points and build instructions.

### Verified
- Headless Chromium: demo and 1,086-region load; click/Shift-click/marquee; plain and dissolved
  merges; zone tag/edit/recolour/ungroup; property add/edit/remove; delete + confirm + undo;
  export (metadata on/off, compact/pretty); GeoJSON import; zoom/pan; zero page/console errors.
- Export round-trip validated: 1,086 regions / 18.5 MB compact, all required fields present;
  a zone export reloads with its `zone_*` metadata intact.
- `node --check` clean on all source modules and the build script; core geometry/model/command
  tests pass (parse native + GeoJSON, dissolve, history undo/redo, delete order, metadata strip).

## [2.0.0-alpha.51] - 2026-12-09

**Fixed the split-child merge crash (`Invalid access to property or key 'TWN_ai_red'` at
`operations_rule.gd:35`).** A partial conquest creates `{country}_{attacker}`; AI operations
launched from that child store source rows with only `{code, force}` (no path), so the rules tick
reads `GameState.countries[src["code"]]` in its fallback branch. When the parent was later fully
conquered by the same faction, `map_2d.merge_back_split_countries()` erased the child — and every
in-flight operation still naming it crashed on the next tick. The merge now remaps operation
references into the parent before the key disappears, and the rules tick defensively cancels/drops
operations that still hit a missing key.

### Fixed
- **[state/game_rules.gd](new-game-project/state/game_rules.gd)**:
  `remap_active_operation_country(old_code, new_code)` rewrites every active operation's
  `target_code`, source `code`, source `path` entries and staged `waiting_for_sources` from the
  merged child to its parent; duplicate source rows (parent + child both present) are merged so
  force accounting stays correct.
- **[scenes/map_2d.gd](new-game-project/scenes/map_2d.gd)**: `merge_back_split_countries()` calls
  the remap for each erased child **before** `GameState.countries.erase(code)`, so no operation can
  observe a missing key.
- **[state/rules/operations_rule.gd](new-game-project/state/rules/operations_rule.gd)**: the
  `execute()` source loop now treats a missing source/path node as an interrupted source (the
  existing cancellation path), an operation whose target key is gone is dropped before resolution
  or visualization, and `resolve_operation()` returns `{}` for a missing target when called
  directly (compatibility wrapper). This turns any future stale key into a clean cancellation
  instead of a `SCRIPT ERROR`.
- **[tools/diag_split_merge_operations.gd](new-game-project/tools/diag_split_merge_operations.gd)**
  (new regression probe): builds source/path/target/staged-waiting operation shapes around a real
  `TWN_ai_red` split, merges it back, runs the full rules pipeline, exercises the defensive
  unknown-source/unknown-target paths, and resolves a real conquest through
  `main.process_game_loop()`.
- **[tools/diag_d16_stream_interrupt.gd](new-game-project/tools/diag_d16_stream_interrupt.gd)**:
  repaired for the alpha.49 chunked border meshes — completeness/signature now check the
  `_sub_border_chunks` MeshInstance2D children instead of the removed single
  `_sub_borders_mesh_instance.mesh` (the probe was failing at HEAD for that reason, unrelated to
  this crash).

### Verified
- Before the fix the probe reproduced the live crash exactly: `SPLITOPS_FAIL` 9/12,
  `SCRIPT ERROR: Invalid access to property or key 'TWN_ai_red' at operations_rule.gd:35`.
  After: `SPLITOPS_PASS checks=18 failures=0`, no `SCRIPT ERROR`; all four operation shapes
  remapped (`source/path/target/waiting` → `TWN`), defensive ops canceled/dropped, and the
  end-to-end conquest merged `TWN_ai_green` with `TWN` changing owner to `ai_green`.
- High-tick stress run (800 game-loop ticks at 0.25 s = 200 s simulated, all factions at war):
  **17 splits, 5 merges, max 12 concurrent operations**, zero missing references, zero
  `SCRIPT ERROR` (throwaway probe removed afterward).
- Regression suite green: smoke exit 0 (`Loaded 1086 subnational regions`, no `SCRIPT ERROR`);
  `diag_split_seam.gd` area ratio 1.0 / 0 interior edges; `diag_diplomacy.gd`
  `DIPLPASS failures=0`; `test_game_core.gd` `TESTCORE_PASS failures=0`;
  `diag_b1_economy.gd` `B1ECON_PASS failures=0`; `diag_2d_sub_conquest_visible.gd`
  `SUBCONQ_PASS` (merge path unaffected); `diag_d16_stream_interrupt.gd` `STREAMINT_PASS`
  (pixel 43/43, vector 105/105, byte-identical rebuilt chunk signatures).

## [2.0.0-alpha.50] - 2026-12-08

**FPS cap default raised for new players: first-launch default 60 fps + VSync on → 120 fps + VSync
off, with matching config-load fallbacks.** Player-facing quality-of-life only — the region dataset
and conquest mechanic are untouched. Caveat: on a 60 Hz monitor the *visible* frame rate is still
capped at 60 by the display hardware; this raises the engine's render cap (lower latency, more
headroom, ready for a faster panel), not what a 60 Hz screen can display.

### Changed
- **[ui/settings_panel.gd](new-game-project/ui/settings_panel.gd)**: first-launch defaults now set
  `Engine.max_fps = 120` + `DisplayServer.VSYNC_DISABLED` (were 60 / VSync on), select FPS option
  index 2 (120 fps), and default the VSync toggle off; the config-load fallbacks change to
  `vsync → false` and `max_fps_index → 2` to match. Existing installs keep their saved
  `video_prefs.cfg` — this default only applies to a player's first launch.

### Verified
- Headless smoke boot exits 0 with `Loaded 201 countries / 1086 subnational regions / 174 capital
  cities` + neighbor cache (201 entries), no SCRIPT ERROR. Note: the streamed region build needs
  more than `--quit-after 3` frames to finish loading — a full smoke test needs `--quit-after 120`.

## [2.0.0-alpha.49] - 2026-12-08

**2D Plan FPS: viewport chunk-culling + overlay reduction. Steady state 74 → 144 fps (13.46 →
6.94 ms) on the test machine; the 60 fps/VSync defaults were deliberately left unchanged.** The
profiling in `docs/2d-fps-profiling.md` blamed one un-culled 5.13M-vert subnational border mesh
(86% of per-frame vertices) and a 3–6 ms overlay redraw. Both are fixed render-side; the region
dataset and conquest mechanic are untouched.

### Changed
- **[scenes/vector_map_2d.gd](new-game-project/scenes/vector_map_2d.gd)**: the batched
  `SubdivisionBordersMesh` (5.14M verts) and `CountryBordersMesh` (688k) are split into Mercator
  chunk `MeshInstance2D`s (2,000/4,000 world-unit cells) and per-frame visibility-culled against
  the padded visible world rect. Ribbon segments are clipped at cell boundaries and each belongs to
  exactly one cell (interior split ends get a zero shader cap), so chunking is seam-free with no
  overdraw; wrap copies at ±36000 are chunked identically. The streamed region build now
  accumulates per-chunk arrays and finalizes one mesh per chunk. Visible subnational vertices drop
  to **2.4–3.3%** of the layer at country zoom; frame primitives fall ~3.09M → ~0.21–0.33M.
- **LOD-lite + owned-region overlay**: `SUBNATIONAL_MIN_VISIBLE_ZOOM = 0.5` hides the full
  subnational chunk layer at world view (it still streams while hidden). Buildable regions remain
  visible via a per-country region-border overlay that shows only countries owned by the local
  faction at any zoom (one cached mesh/draw per country, built lazily). A new **Regions** HUD slot
  (2D Plan only, default ON) toggles it; opening the Regional Construction Hub force-enables the
  owned set (build mode); **Shift+left-click** pins/unpins a foreign country's regions for the
  zoomed-out view (session-only). Hover sub fills/borders follow the LOD gate; overlay at 0.12×
  adds ~15k verts and holds the 144 fps cap.
- **Overlay `_draw()`**: sub-region names are spatially bucketed by chunk (only the viewport
  buckets + wrap copies are walked), the region-with-facilities list is dense and rebuilt only on
  a new `GameState.buildings_revision`, and redraw thresholds rise to 3 px / 0.2% zoom. Headless
  `_draw()` cost **1.83–2.10 ms → 0.52–0.59 ms**.
- **[state/game_state.gd](new-game-project/state/game_state.gd)**: new `buildings_revision`
  counter bumped by `mark_buildings_dirty()`, used by the dense overlay building list.
- **[tools/diag_vector2d_cache_verify.gd](new-game-project/tools/diag_vector2d_cache_verify.gd)**
  and **[tools/diag_2d_sub_conquest_visible.gd](new-game-project/tools/diag_2d_sub_conquest_visible.gd)**:
  updated to snapshot/assert the chunked border meshes instead of the removed single mesh.

### Verified
- Live game (real window, D3D12, RTX 4080 SUPER, 1600×900): country/world idle and pan, plus a
  dateline stage, all **6.94 ms / 144 fps** (present cap), CPU process 0.007–0.028 ms, 115–136
  draw calls. Before: 13.46 ms / 74 fps.
- `diag_d16_chunk_budget.gd` **CHUNKBUDGET_PASS** (vector max 81.2 ms; gate 120), `V2DCACHE_PASS`,
  `SUBCONQ_PASS` (32/32), `SEAM_DONE`, `diag_low_zoom_regions.gd` **LOWZOOM_PASS** (19/19), smoke
  exit 0. Live owned-region overlay stage at 0.12×: 6.94 ms / 144 fps.
- Driver diagnostic: OpenGL3 ran the same scene at the 144 fps cap even before culling, and hiding
  only the subnational mesh on D3D12 reproduced the cap — the gap was the mesh, not a fixed D3D12
  2D-path cost. No renderer change made.
- **Not changed**: FPS-cap/VSync defaults remain an open decision (`ui/settings_panel.gd` untouched);
  no dataset/region-rework edits. Report:
  `docs/2d-fps-optimization-results.md`.

## [2.0.0-alpha.48] - 2026-12-08

**Fixed the disappearing 2D Plan subnational regions (structural orchestration fix).** Region
polygons derive from the static `GameState.subnational_regions` dataset, not country ownership, but
every conquest/split/merge ran `vector_map_2d.build_vector_geometry()`, which cancelled the
in-flight 105-call region stream, cleared every committed sub cache, nulled the border mesh and hid
it. Restart had no zoom-independent trigger (only hover/pick), and
`_finalize_subnational_mesh()` never set `visible = true`, so after a still-camera conquest the
fills/borders stayed invisible until a zoom or hover — while hover outlines still drew because they
read the pick caches. The leg-2c streamer was not at fault; the larger 1,086-region dataset merely
widened the race. Region geometry is now rebuilt only when the dataset actually changes.

### Fixed
- **[scenes/vector_map_2d.gd](new-game-project/scenes/vector_map_2d.gd)**: `mark_geometry_dirty()`
  / `_ensure_geometry_built()` now split the rebuild. A conquest/split/merge rebuilds country
  fills + country borders only (`_rebuild_country_geometry()`), preserving the committed region
  caches, the built mesh and its visibility; `sub_by_parent` is re-indexed cheaply in one pass over
  the committed set. The full teardown was extracted to `_reset_subnational_geometry()` and runs
  only when `GameState.subnational_dataset_revision` changes; `_ensure_subnational_built()` applies
  the same lazy revision check. A live 2D Plan restarts a dataset-changed stream immediately.
  `_finalize_subnational_mesh()` now sets
  `_sub_borders_mesh_instance.visible = (_map_2d != null and bool(_map_2d.get("show_subdivisions")))`,
  so a completed build can never stay hidden.
- **[state/game_state.gd](new-game-project/state/game_state.gd)**: new
  `subnational_dataset_revision`, bumped by `load_subnational_regions()`. A dataset load /
  regeneration still restreams the region layer; country ownership changes never invalidate it.
- **[tools/diag_2d_sub_conquest_visible.gd](new-game-project/tools/diag_2d_sub_conquest_visible.gd)**
  (new regression probe, replaces the throwaway `tmp_diag_2d_sub_cancel_visible.gd` which was
  removed): 32 assertions covering the built+visible stream, conquest/merge preservation (caches,
  mesh, visibility, `sub_by_parent`, rebuilt country fills), a conquest during an in-flight stream,
  and the dataset-reload restream.
- **Pixel-path audit only (no change)**: `map_2d.scale_polygons()` has the same `_sub_scaled_*`
  reset, but it is reached only on startup / load / new-game (not per conquest) and its SubViewport
  layer is not the 2D Plan renderer, so the flaw is not reachable there.

### Verified
- `tools/diag_2d_sub_conquest_visible.gd` → `SUBCONQ_PASS checks=32 failures=0`: baseline 105
  calls / 1,086 regions / visible; conquest (`BLR`) keeps 1,086 regions, the same mesh and
  visibility, `sub_by_parent` unchanged and country fills rebuilt; merge-back preserves the layer;
  a mid-stream conquest keeps the 39 committed regions and finishes visible; dataset reload
  (revision 1→2) drops + restreams the layer (105 calls) and ends visible.
- Before the fix the throwaway repro showed the exact reported state: baseline
  `built=true visible=true regions=1086` → conquest-style rebuild `built=false visible=false
  regions=0` → hover restarted and completed `built=true regions=1086 visible=false` → only a zoom
  sync set `visible=true`.
- `tools/diag_vector2d_cache_verify.gd` → `V2DCACHE_PASS` (warm == cold byte-identical; cold
  618.7 ms / warm 69.2 ms / conquest-path 68.9 ms). `tools/diag_split_seam.gd` → `SEAM_DONE`,
  area ratio 1.0, 0 interior/tolerant seam edges. `tools/diag_d16_stream_interrupt.gd` →
  `STREAMINT_PASS` (pixel 43/43, vector 105/105, byte-identical rebuilt signatures). Smoke test
  exit 0, `Loaded 1086 subnational regions`, no `SCRIPT ERROR`.
- 120 ms gate `CHUNKBUDGET_PASS` on an idle machine: vector max **57.2 ms**, pixel max **97.5 ms**
  (the same 43/105-frame streams). `render_profile` → `PROFILE_DONE` (U18 446.1 ms, U19 53.7 ms,
  U10 2,893.0 ms); no per-frame cost added.

## [2.0.0-alpha.47] - 2026-12-08

**D16 leg 2c — geometry-budget streaming; the 120 ms per-frame gate now PASSES on both chunked
subnational builders with the Natural Earth dataset unchanged.** The fixed 24-region chunk was
replaced by a per-frame source-point budget (`SUBNATIONAL_FRAME_POINT_BUDGET = 22000`) with
ring-level continuation, so a heavy region's remaining rings (and, on the 2D-plan path, its ribbon
phase) resume on the next frame instead of forcing one stall. The 22k budget isolates the heavy
ATA-1 rings into ~22k-point frames (max frame 21,997 points); total streaming wall time is
unchanged (~2.9–3.0 s vs 2.87 s), only redistributed across 43 frames. Both paths are now well
inside the gate: pixel max 90.0–97.0 ms, vector max 45.4–60.0 ms over six runs. No view-priority;
no dataset regeneration. **B1 amendment complete — B2 (units) can begin.**

### Changed
- **[scenes/map_2d.gd](new-game-project/scenes/map_2d.gd)**: `_sub_scaled_process_chunk()` now
  streams whole source rings until `SUBNATIONAL_FRAME_POINT_BUDGET` (22,000 points) is reached and
  resumes the same region's remaining rings next frame; `_sub_scaled_ring_idx` is the region cursor
  and `_sub_scaled_pending_{polys,bounds,closed}` are committed atomically when a region finishes
  (`_store_subnational_scaled_region`). `_append_subnational_scaled_ring()` is the extracted
  ring-granular conversion/ribbon helper; `_build_subnational_scaled_region()` remains a
  whole-region wrapper for diagnostics. `scale_polygons()` and build start reset the cursor, so a
  cancelled build leaves no half-built region behind. The legacy `SUBNATIONAL_SCALED_CHUNK = 24`
  is retained/documented as a tooling-reported value, no longer the limiter.
- **[scenes/vector_map_2d.gd](new-game-project/scenes/vector_map_2d.gd)**: `_sub_process_chunk()`
  budgets two phases — ring Mercator conversion, then ring × wrap-offset ribbon emission — with
  `_sub_ring_idx` / `_sub_ribbon_{offset,ring}_idx` cursors and atomic region commit
  (`_commit_subnational_region`). Wrap offsets are computed from the finished region, preserving the
  previous region-wide wrap semantics and ribbon order. `build_vector_geometry()` and build start
  reset the cursor. Legacy `SUBNATIONAL_BUILD_CHUNK = 24` retained/documented.
- **[tools/diag_d16_chunk_budget.gd](new-game-project/tools/diag_d16_chunk_budget.gd)**: reports the
  per-frame point budget, dataset points, minimum frame count and the **actual** rings/points of
  each streamed frame; the 120 ms gate logic and exit codes are unchanged.

### Added
- **[tools/diag_d16_stream_interrupt.gd](new-game-project/tools/diag_d16_stream_interrupt.gd)**:
  read-only probe that cancels each streamed build mid-flight through the real reset paths
  (`scale_polygons()` / `build_vector_geometry()`), asserts the cursor/pending state is clean, then
  rebuilds and compares SHA-256 signatures — proving cancellation safety, full cache rebuild and
  byte-identical build order on both paths.

### Verified
- `tools/diag_d16_chunk_budget.gd` **PASS** (exit 0) in six consecutive runs, 22k budget:
  pixel **max 90.0–97.0 ms** (43 frames, 2.90–3.02 s; 23–30 ms headroom) and vector
  **max 45.4–60.0 ms** (105 frames, 1.00–1.11 s); every frame < 120 ms.
- `tools/render_profile.gd`: `U10` **43 frames / 3,060,553 µs**; `U15` worst step 41.5 ms;
  `U19` warm 55,526 µs / cold 439,337 µs; no `SCRIPT ERROR`.
- Smoke exit 0: 201 countries, **1,086** subnational regions, 174 capitals, no `SCRIPT ERROR`.
- `diag_split_seam` area ratio **1.0**; `diag_vector2d_cache_verify` `V2DCACHE_PASS`; keyhole probe
  0 keyhole-ring failures and 13/13 surviving enclaves excluded; `diag_b1_economy`
  `B1ECON_PASS failures=0`; `test_game_core` `TESTCORE_PASS failures=0`; save migration
  `SAVEMIG_PASS failures=0`; subnational scaled/chunk/process verifies all PASS (43/105/43 frames).
- `diag_d16_stream_interrupt` `STREAMINT_PASS`: clean cancel + byte-identical rebuild on both paths
  (pixel 43/43, vector 105/105).
- Dataset, criteria, region count and `new-game-project-v1.0-backup/` untouched. Details:
  [docs/b1-d16-leg2c.md](docs/b1-d16-leg2c.md).

## [2.0.0-alpha.46] - 2026-12-08

**Fixed the stale conquest-label crash (`Invalid access to key 'CHN_ai_green'`).** A split/conquest
country (`{target}_{attacker}`) erased from `GameState.countries` by `restore_base_countries()` —
save load, new game, or multiplayer start — could leave its `Label3D` registered in
`main.country_labels`, so the next label flush read the missing key and raised a `SCRIPT ERROR` at
`_real_update_country_label`. The label updater now self-heals a stale key by dropping the
orphaned label, and both multiplayer `clear_game_state()` sites now run `_sync_split_map_cleanup()`
like single-player load/new-game already did.

### Fixed
- **[scenes/main.gd](new-game-project/scenes/main.gd)**: `_real_update_country_label()` (line 622)
  now checks `GameState.countries.has(code)` after the existing `country_labels` check; a missing
  country is routed to `remove_labels_for_deleted_country()` and the function returns before any
  `GameState.countries[code]` read (line 630). This makes every flush path safe, including one
  where the country is erased while a label is already dirty.
- **[state/multiplayer_manager.gd](new-game-project/state/multiplayer_manager.gd)**:
  `client_start_game()` (line 248) and `start_game_from_lobby()` (line 425) call
  `main._sync_split_map_cleanup()` immediately after `GameState.clear_game_state()`, so conquest
  children erased by `restore_base_countries()` lose their labels (and the map caches resync)
  before the MP start rebuild, closing the root-cause gap versus single-player load/new-game.

### Verified
- `tools/diag_conquest_label_crash.gd` exits 0, prints `LABELCRASH_SURVIVED`, and the log has no
  `SCRIPT ERROR` (before: `_real_update_country_label (res://scenes/main.gd:626)`).
- Smoke test exit 0: `Loaded 201 countries`, `Loaded 1086 subnational regions`, `Loaded 174
  capital cities`, no `SCRIPT ERROR`.
- `tools/diag_split_cleanup_fix.gd` → `CHECKFIX_PASS` (no-split cleanup leaves geometry clean;
  split state resyncs the cache); `tools/diag_split_seam.gd` → `SEAM_DONE`, area ratio 1.0, 0
  interior edges. Both exit 0 with no `SCRIPT ERROR`.
- Only `scenes/main.gd`, `state/multiplayer_manager.gd` and this changelog changed; no
  conquest-lifecycle refactor.

## [2.0.0-alpha.45] - 2026-12-08

**D16 leg 2b — gated authoritative regeneration (no game-code change).** The subnational dataset is
now the locked reality-first variant: **1,086 Natural Earth admin-1-derived regions** (K1 largest +
K2 capital + K3 true area ≥ 8 deg² + K6 sole land border + per-country top-3 `urban_center_pop`
quota; K5 removed; isolated-speck absorb < 0.01 deg² as a real merge). Save migration and every
functional probe are green. The **120 ms per-frame gate FAILS on the 3D-globe pixel path** (max
305.8–317.8 ms; five 24-region chunks over budget) while the 2D-plan vector path passes (max
93.6–105.2 ms). The cause is source geometry weight — 3.21× the points of the old dataset, and one
source ring (CAN-5, 38,303 points) is 143.6 ms by itself — not the region count. **Human decision
pending (compress now vs accept); B2 should not start until then.** Details and the measured
options: [docs/b1-d16-leg2b.md](docs/b1-d16-leg2b.md) §6.

### Added
- **[tools/diag_d16_chunk_budget.gd](new-game-project/tools/diag_d16_chunk_budget.gd)**: the 120 ms
  per-chunk gate probe. Boots the real scene, drives both chunked subnational builders one chunk per
  call as `_process` does (chunk size read from the game scripts), and reports chunk count,
  total/avg/per-chunk max, the slowest chunks with their ring/point weight, and the heaviest single
  regions. Exits 1 when any chunk exceeds 120 ms.
- **[docs/b1-d16-leg2b.md](docs/b1-d16-leg2b.md)**: leg report — writes, save migration, probe suite,
  performance gate failure and the measured fix options.

### Changed
- **[tools/regenerate_regions_v11.gd](new-game-project/tools/regenerate_regions_v11.gd)**: implements
  the locked D16 variant for real. K1 largest / K2 capital (nearest fallback) / K3 corrected area ≥
  `AREA_FLOOR_DEG2 = 8.0` / K6 sole border / per-country top-`QUOTA_TOP_N = 3` urban-centre quota
  (positive centres only, deterministic `(center desc, area desc, code asc)` ties, capital ranked
  like any other); **K5 removed**; isolated-speck absorb (`SPECK_ABSORB_AREA_DEG2 = 0.01`,
  `SPECK_KEEP_CENTER_MIN = 250000`, not capital/sole-border/kept) is a **real merge** — the speck's
  rings are appended to the country's largest region. The gated run requires the **4,590-key
  candidate hooks** (a missing/short hook is fatal; no silent 893-key fallback) and hard-gates the
  write on `EXPECTED` (default **1086**), exiting non-zero if the count or the write fails.
  `region_id_map.json` now also crosswalks the 162 ids that only the pre-swap 893 dataset had
  (parent-scoped centre containment + nearest fallback) so old saves keep their building levels.
- **Authoritative assets regenerated** (via `WRITE=1 EXPECTED=1086`):
  `world_regions_subnational.json` — **893 → 1,086** regions (5,476 rings, 898,987 points, 38.4 MB);
  `region_id_map.json` — 938 → **4,752** entries (1,086 identity + 3,504 merged-away + 162
  pre-swap-only); `world_stats.json`, `coverage_report.json`, `region_populations.json`,
  `region_features.json` — all re-keyed to the **1,086**-region set (`COVERAGE|PASS`; 1,082 regions
  with population, 546 H1c @250k, zero-population ATA-1/KAS-1/PLW-13/TWN-21).
- `tools/diag_b1_economy.gd` and `tools/test_game_core.gd` now assert 1,086 regions (named
  `EXPECTED_REGIONS`); `tools/render_profile.gd` and the two `diag_subnational_*_verify.gd` labels
  were updated to the new count.

### Verified
- Dry-run then `WRITE=1 EXPECTED=1086`: `regions=1086|match=true`. `kept=950` (largest 201, capital
  160, area 243, sole border 51, quota 295), `auto_components=136`, `speck_absorbed=114`,
  `crosswalk_previous_ids=162`. Distribution **14 / 15 / 89 / 54 / 18 / 11** (1, 2, 3–4, 5–7, 8–12,
  13+), max 46; decision set **ROU 4, THA 3, NOR 5, USA 46** — identical to the Checkpoint 2
  prediction (leg 2a-bis §2.2–2.3).
- `cd new-game-project; python parse_ne_admin1.py --check` → exit 0,
  `NEADMIN1|CHECK|OK|regions=4590|projects=201/201`.
- Smoke test exit 0: `Loaded 201 countries`, **`Loaded 1086 subnational regions`**, `Loaded 174
  capital cities`, `Neighbor cache loaded ... 201 entries`, no `SCRIPT ERROR`.
- `B1ECON_PASS failures=0` (region sums == country population; `update_faction_incomes` 0.082 ms) ·
  `SAVEMIG_PASS failures=0` (removed id remapped to **AFG-2**, legacy manpower/home defaults) ·
  split-seam area ratio **1.0** with 0 interior edges · `V2DCACHE_PASS` (cold 437 ms / warm 52 ms) ·
  `TESTCORE_PASS failures=0` · keyhole probe on the authoritative set: 5,476 rings, **20 direct
  failures (0.37%, the known tiny-island + DNK-8 class)**, 0 keyhole-ring failures, 13/13 surviving
  enclaves excluded in both lon/lat and pixel paths.
- **120 ms gate: FAIL (pixel).** 46 chunks of 24 regions. 2D-plan vector: max **93.6–105.2 ms**
  (PASS, 15–26 ms headroom), avg 21.6–22.9 ms. 3D-globe pixel: max **305.8–317.8 ms**, avg 62.5–63.5;
  five chunks over budget — 6 `BWA-1` 305.8, 34 `RUS-58` 229.1, 1 `ARG-15` 158.1, 7 `CHE-17` 145.6,
  33 `QAT-1` 132.5 ms (chunk 11 `DEU-12` is borderline, 108.9–122.8). Heaviest single region:
  **CAN-5 — 38,303 points, 143.6 ms alone** (a source ring, unchanged by merging). Root cause:
  3.21× source points (898,987 vs 280,118) in 1.09× as many regions, so a 24-region chunk now carries
  ~19.9k points (~63 ms) instead of ~7.5k (~24 ms). `render_profile`: U10 46-chunk build 2,881 ms
  total, U11 pick 4 µs, U18 435 ms (`U19` cold 437/warm 54 ms), C08 2.7 ms.
- **Knob note:** lowering N or raising the area floor reduces the region count, so it *raises*
  points per 24-region chunk and leaves CAN-5 untouched — it cannot fix this gate. The recommended
  fix is a render-side per-frame geometry budget with ring-level continuation (game code) and/or
  decimation of the heavy source rings; see the leg report §6.5.
- `git status`: only the six authoritative assets, the D16 tools above, this changelog and the kanban
  card changed. No game code (`scenes/`, `state/`, `ui/`, `utils/`), no `new-game-project-v1.0-backup/`,
  no ROADMAP edit. The old 893 dataset remains recoverable from git.

## [2.0.0-alpha.44] - 2026-12-08

**D16 leg 2a-bis — analysis only, no gameplay change.** The authoritative region/dataset assets and
all game code are untouched; the 893-region dataset remains live and the smoke test still loads it.
This leg ends at **Checkpoint 2 (final)**, where the human approves the quota N, the final region
count (the EXPECTED gate for leg 2b) and the band revision.

### Added
- **Per-country city-quota criterion** ([tools/analyze_region_merge.gd](new-game-project/tools/analyze_region_merge.gd)):
  optional `--quota-top-n=N` / `--quota-top-ns=2,3,4,5,6` family. A region is kept if K1 (largest) OR
  K2 (capital) OR K3 (true area ≥ floor) OR K6 (sole land border) OR QUOTA (its `urban_center_pop`
  ranks in the country's top N). The quota **replaces** the global H1c population threshold; K5 stays
  off and the isolated-speck absorb (< 0.01 deg²) stays on. Documented decisions: ranking is per parent
  country over `urban_center_pop > 0`; the capital is ranked like any other region (K2 keeps it
  independently, so a capital outside the top N is the N+1 case); ties are broken deterministically by
  `(urban_center_pop desc, true area desc, region code asc)`; zero-centre regions are never
  quota-eligible. Defaults are unchanged — no quota arguments reproduce the alpha.41 V0–V12 run
  exactly (authoritative 893: V0 893, V11c 888, V12 889).
- **[docs/b1-d16-leg2a-quota.md](docs/b1-d16-leg2a-quota.md)**: the quota sweep, per-country effects,
  distribution, recommendation, performance expectation and the leg-2b implementation contract.
  [docs/b1-d16-leg2a-analysis.md](docs/b1-d16-leg2a-analysis.md) gained a short addendum pointing to it.
- Scratch artifacts at the repo root (untracked): `d16_leg2a_quota_grid.csv` / `.txt` (15 variants),
  `d16_leg2a_quota_a8q3.csv` / `.txt` (focused recommended variant), `d16_leg2a_quota_default.txt`,
  `d16_leg2a_quota.log`, `d16_leg2a_quota_check.log`.

### Changed
- `tools/analyze_region_merge.gd` gained the quota ranking/sweep (`MERGE|QUOTA_RANK`, `MERGE|QUOTA`,
  `quota` reason) with no change to the default variant list or paths.
- `.devtool/features/d16-region-source-upgrade-2026-12-08.md`: leg-2a-bis progress; Checkpoint 2
  final pending.

### Verified
- `python parse_ne_admin1.py --check` → exit 0, `NEADMIN1|CHECK|OK|regions=4590|projects=201/201`,
  keyhole 44/41/66/0 and the KAS override validated.
- Quota sweep (candidate hooks, absorb 0.01, K5 off): A8 totals **N=2 960, N=3 1,086, N=4 1,196,
  N=5 1,312, N=6 1,421**; A12 **881**, 1,010, 1,126, 1,246, 1,361; A5 1,085–1,518. Decision set
  (ROU/THA/BGR/PRT/SRB/LTU/LVA/EST): 884 = 2/2/2/4/3/1/2/3; Q2 = 3/2/3/5/4/2/3/4; Q3 =
  4/3/4/6/5/3/4/5. The only band-compliant variant is A12/N=2 = 881; it leaves Thailand at 2 and
  Norway at 4.
- **Recommendation for Checkpoint 2:** **N=3 at A8 → 1,086 regions** (EXPECTED gate 1086), with the
  band revised from 900 to ~1,100 — the smallest N that protects all three named mid-size losses
  (ROU 4, THA 3, NOR 5) and keeps the small-country gains. Band-compliant fallback: A12/N=2 = 881.
- Default-tool regression run unchanged (V0 893, V11c 888, V12 889); smoke test exit 0:
  `Loaded 201 countries`, **`Loaded 893 subnational regions`**, `Loaded 174 capital cities`, no
  `SCRIPT ERROR`; no authoritative asset modified.
- **Checkpoint 2 (final) approved 2026-12-08:** reality-first — **A8 / N=3 → 1,086 regions**
  (EXPECTED=1086 for leg 2b). The 750–900 band is retired as a hard constraint (it was an estimate
  from the old 938 dataset; the real gate is the per-frame 120 ms chunk budget, which total count
  does not raise). See ROADMAP "D16 Checkpoint 2 — FINAL".

## [2.0.0-alpha.43] - 2026-12-08

**D16 leg 2a — analysis only, no gameplay change.** The authoritative region/dataset assets and
all game code are untouched; the 893-region dataset remains live and the smoke test still loads it.
This leg ends at **Checkpoint 2**, where the human approves the criteria variant and the final
region count.

### Added
- **Keyhole hole policy** ([parse_ne_admin1.py](new-game-project/parse_ne_admin1.py)): `--hole-mode
  keyhole` is now the parser default (`--hole-mode drop` remains for comparison). Inner rings with
  true area ≥ `HOLE_MIN_TRUE_AREA_DEG2 = 0.01` deg² are joined to the outer ring with a zero-width
  slit; smaller holes are dropped into the host fill (documented fallback). A visibility-tested
  bridge search replaces the leg-1 nearest-point bridge: 110 mapped holes → **44 keyholed / 41
  features**, **66 sub-pixel dropped / 55 features**, **0 bridge failures**, 0 area-conservation and
  0 hole-exclusion failures. **BEL-4 Flemish Brabant** is repaired in the default output;
  **MOZ-4 Niassa** (holes below the 0.01 threshold) is proven by the diagnostic
  `--hole-min-area 0` run. `--hole-report` writes an optional probe sidecar; `--check` now gates the
  snapshot expectations (regions 4,590; holes 110; keyholed 44; sub-pixel 66; bridge failures 0).
- **KAS display-name override**: `KAS-1` is named **"Siachen Glacier"** (`NAME_OVERRIDES`), per
  Checkpoint 1; NE admin-1's "Kashmir" label is overridden, geometry unchanged.
- **[tools/diag_ne_admin1_keyhole.gd](new-game-project/tools/diag_ne_admin1_keyhole.gd)**: read-only
  headless probe for the candidate dataset — direct lon/lat triangulation, the 2D-plan pixel path
  (`to_pixel` → 0.2 px clean → 0.15 px simplify → triangulate, with the game's 0.5 px skip), hole
  test-point exclusion, bridge-slit presence, and a baseline run against the authoritative 893.
  Results: 8,510 rings, **21 direct failures (0.25%)** — the same leg-1 list (20 tiny islands +
  DNK Sermersooq), **0 keyhole-ring failures**, **44/44 enclaves excluded in both paths**, 44/44
  slits verified; keyhole-all 110/110 holes, 108/110 pixel-path exclusion (the two known sub-pixel
  cases: GBR-22 BMU St George's, ITA-65 Rome/Vatican). Baseline 893: 18/2,464 (0.73%).
- **[docs/b1-d16-leg2a-analysis.md](docs/b1-d16-leg2a-analysis.md)**: keyhole implementation and
  probe evidence, hook distributions, the criteria sweep (literal V11, high-K5 false optimum,
  K5-off area/H1c/speck-floor family), the recommendation and the performance expectation.

### Changed
- [parse_ne_admin1.py](new-game-project/parse_ne_admin1.py): stdout is forced to UTF-8
  (`errors="replace"`), so `--check` and the stats print never crash on Unicode region names
  (e.g. "Araba / Álava") under a cp1252 Windows console; plain `--check` now exits 0 in any
  console. Lead-added during Checkpoint-2 verification.
- [generate_world_stats.py](new-game-project/generate_world_stats.py): optional `--out-dir`
  (default `assets/` unchanged) so candidate hooks can be generated into a scratch dir; the
  city-seeded + area-share residual logic is unchanged. Candidate run: 4,590 regions, 4,571
  positive population, 7,332 cities (7,312 contained / 19 nearest / 1 unassigned), H1c @250k =
  1,021 (619 @500k, 346 @1M, 227 @1.5M, 181 @2M).
- [tools/analyze_region_merge.gd](new-game-project/tools/analyze_region_merge.gd): optional
  `--regions/--countries/--adjacency/--capitals/--populations/--features/--out` paths plus
  generalized `--area-floors`, `--h1c-thresholds`, `--hub-mins` (negative disables K5) and
  `--isolated-sliver-floor`/`--isolated-keep-center`; the per-country CSV header is now dynamic.
  With no arguments the tool keeps the alpha.41 V0–V12 variant list and default paths (the numbers
  reflect whichever dataset is loaded).
- `.devtool/features/d16-region-source-upgrade-2026-12-08.md`: leg-2a progress; Checkpoint 2
  pending.
- [ROADMAP.md](ROADMAP.md): record the D16 Checkpoint 2 interim decision (2026-12-08) — the
  human approved sweeping the **per-country city quota** (each country's top-N cities stay
  independent) before locking the final criteria variant and region count; the band-compliant
  884 and policy-faithful 1,449–1,526 endpoints are documented there.

### Verified
- `python parse_ne_admin1.py --check` → exit 0, `CHECK|OK|regions=4590|projects=201/201`, keyhole
  counts 44/41/66/0 and the KAS name validated.
- Godot keyhole probe and keyhole-all diagnostic as above; candidate hooks `COVERAGE|PASS` with
  exact per-country region sums.
- Smoke test exit 0: `Loaded 201 countries`, **`Loaded 893 subnational regions`**, `Loaded 174
  capital cities`, no `SCRIPT ERROR`; no authoritative asset modified.
- Criteria recommendation for Checkpoint 2: **K1 + K2 + K3(8 deg²) + K6 + H1c(1.5M), K5 disabled,
  isolated-speck (<0.01 deg²) absorption → 884 regions** (EXPECTED gate for leg 2b). Literal V11
  (K5 ≥ 4) stays at 3,755 because 2,493 regions are hubs at admin-1 granularity; the
  policy-faithful H1c-250k alternative is 1,449–1,526 (above the 750–900 band).

## [2.0.0-alpha.42] - 2026-12-08

**D16 leg 1 — tooling + data only, no gameplay change.** The authoritative region/dataset
assets and all game code are untouched; the 893-region dataset remains live.

### Added
- **Natural Earth admin-1 acquisition (D16)** ([assets/data_sources/raw](new-game-project/assets/data_sources/raw), [MANIFEST.json](new-game-project/assets/data_sources/raw/MANIFEST.json), [CREDITS.md](new-game-project/assets/data_sources/CREDITS.md)): 1:10m `ne_10m_admin_1_states_provinces.geojson` (40.7 MB, 4,596 features, public domain) is the primary source but is kept **uncommitted/gitignored** with its exact URL + SHA-256 in the manifest; the 1:50m admin-1 file (2.3 MB) is committed for comparison and is **only 294 features across 9 countries**, so it cannot be the game source. Admin-0 1:10m/1:50m references were added for the crosswalk/status survey (1:50m committed).
- **[parse_ne_admin1.py](new-game-project/parse_ne_admin1.py)**: stdlib-only parser at the Godot project root. Emits the exact subnational schema (`XXX-n`, `id`, `name`, `parent_country`, `center_2d`, `polygons`), geographic lon/lat, 5 decimals, deterministic ids. `--check` validates SHA-256, schema, ring/coordinate ranges, the 201-country crosswalk and coverage without writing. Provisional output: `new-game-project/assets/data_sources/provisional/ne_admin1_regions.json` (**4,590 regions**, gitignored/non-authoritative).
- **[docs/b1-d16-leg1-survey.md](docs/b1-d16-leg1-survey.md)**: full attribute survey, crosswalk (201/201 covered; 245 codes mapped; 6 excluded), geometry survey (111 holes/94 features; NE dateline split behaviour; degenerate/sliver/self-intersection counts) and the **1:10m scale recommendation**. Human-review items are listed in §5.3/§8 (KAS name, PSX→PSE, contested-status identities, Tuvalu gap, dependency inflation, hole policy, min-size re-tuning).

### Changed
- [.gitignore](.gitignore): ignores the two 1:10m Natural Earth snapshots and the provisional D16 output.
- `.devtool/features/d16-region-source-upgrade-2026-12-08.md`: progress notes for Leg 1; status stays in-progress because Leg 2 is gated on human review.

### Verified
- `python parse_ne_admin1.py --check` → exit 0, `regions=4590`, `projects=201/201`, both 1:10m snapshot hashes verified.
- Temporary Godot probe on the provisional JSON: 4,590 regions / 201 parents / 8,510 rings, 0 schema/coordinate errors; 21/8,510 direct-triangulation failures (0.25%, 20 tiny islands + Sermersooq) vs 18/2,464 (0.73%) in the current dataset; 1 antimeridian ring (ATA).
- Smoke test exit 0 with the authoritative data still loading `201 countries`, `893 subnational regions`, `174 capital cities`, no `SCRIPT ERROR`.

## [2.0.0-alpha.41] - 2026-12-07

### Added
- **B1 data foundation — `world_stats.json` pipeline** ([generate_world_stats.py](new-game-project/generate_world_stats.py), [assets/data_sources](new-game-project/assets/data_sources)): reproducible Python build from committed raw snapshots (OWID/WPP 2024 population, OWID/EIA oil+coal physical production/reserves, OWID/USGS iron ore, World Bank `NV.IND.MANF.CD`, Natural Earth populated places). Emits [world_stats.json](new-game-project/assets/world_stats.json), [coverage_report.json](new-game-project/assets/coverage_report.json), [region_populations.json](new-game-project/assets/region_populations.json), [region_features.json](new-game-project/assets/region_features.json); `--refresh` re-downloads, `--check` validates offline. Raw snapshots + SHA-256 manifest + CREDITS are committed.
- **V11c region rework — 893 regions (D6/D15)**: hook re-run on the generated population/urban-centre data, then gated regeneration ([regenerate_regions_v11.gd](new-game-project/tools/regenerate_regions_v11.gd)) merged 938 → **893 regions**, zero collapses, SYR 3→3, 12 capital misses fixed by a nearest-region fallback. H1 was refined to **H1c** (region population ≥250k AND a real urban centre ≥250k, Natural Earth) because literal area-share H1 restored 73 of the 84 merges (938→928) and nearly cancelled V11. [region_id_map.json](new-game-project/assets/region_id_map.json) maps old ids to new for save migration. Over-22 countries (USA 26, RUS 25, CHN 23, IND 23) are reported and accepted as a rendering convenience, not a design rule.
- **D7 population live**: real country/region population replaces the cosmetic random stats; tax income is population-based (`GameRules.TAX_PER_CAPITA_PER_SEC` + admin floor, industry multiplier); per-country **manpower** pools (2% of population, floor 100k) gate mobilize and regenerate slowly; casualties from resolved battles and canceled operation branches deplete them; first owner is full efficiency, later captures are occupied (×0.6). Mobilize is centralized in `GameRules.mobilize_country()` for HUD/AI/multiplayer.
- **D8 real endowments**: per-country oil/coal/iron production from the asset replaces the random tick and hardcoded major-producer lists; yields normalize the world's top producer to `RESOURCE_TOP_YIELD_PER_SEC`, aggregate per faction, and still benefit from regional factories and the coal energy bonus.
- **Tools/tests**: [diag_b1_economy.gd](new-game-project/tools/diag_b1_economy.gd) checks coverage/sums, income inequality, mobilize/manpower refusal, occupation discount, battle casualties, and `update_faction_incomes` <2 ms.

### Changed
- `GameState` loads `world_stats.json` before regions, moves the first income pass after subnational data, and keeps population/endowments derived-from-asset (only `manpower` + `home_faction` are saved). Saves are version `1.1`; old saves get full pools/current-owner home and merged-region building remapping instead of silent loss.
- `economy_rule.gd` is now the single accrual path: it applies `faction_incomes` (fixing the old duplicated money formula and the `income × 5.0` resource bug), preserves leftover growth time at higher speeds, and handles desertion + manpower regen.
- `MAX_TROOPS` reconciled to **200** (the de-facto validation/HUD cap) and used by AI/multiplayer; `update_faction_incomes` caches per-country tax/yield rates and stays ~0.1 ms.
- Splits apportion population, endowments and manpower by the actual split area; merge-back sums them and restores the country's base stats on cleanup. HUD shows real population/manpower/treasury, disables Mobilize with a reason, and shows faction manpower in the resource bar.
- `docs/b1-data-sourcing.md` §10 records the implemented sources and corrections (dead WB indicator codes, physical EIA units, 2024 WPP file, coal-reserves source, 18-country iron coverage); `docs/b1-region-merge-analysis.md` §10 records the hook re-run/regeneration; ROADMAP/AGENTS updated.

### Fixed
- Population no longer includes 2100 projections (capped at reference year 2024).
- Region population sums are exact per country after integer rounding (residual assigned to the largest region).
- Pre-merge regional buildings survive the 938→893 change via `region_id_map.json`.

### Verified
- Smoke exit 0 with `Loaded 201 countries`, `Loaded 893 subnational regions`, `Loaded 174 capital cities`, no SCRIPT ERROR.
- `test_game_core` PASS; `diag_b1_economy` PASS; `diag_diplomacy` 106/106 PASS; `diag_regional_buildings` PASS; `diag_b1_save_migration` PASS (removed-region building remap + legacy manpower/home defaults); `diag_split_cleanup_fix` PASS; `diag_split_seam` clean (area ratio 1.0, 0 interior seams); `diag_subnational_chunk_verify` PASS at 893 regions; `render_profile` PROFILE_DONE (C07 income recalc ~0.1 ms, C08 building cache ~1.95 ms, U18 first 2D entry ~405 ms exempt).

## [2.0.0-alpha.40] - 2026-12-07

### Added
- **B1 research deliverables (design-only; no gameplay or asset change):**
  - [docs/b1-data-sourcing.md](docs/b1-data-sourcing.md): modern population/endowment dataset stack — OWID/WPP + World Bank cross-check (population), area-share subnational approximation with WorldPop zonal-stats upgrade path, OWID oil, USGS coal/iron, World Bank manufacturing value added (industry proxy); licensing notes (IEA/GADM rejected), proposed `world_stats.json` schema, coverage-gap override strategy.
  - [docs/b1-region-merge-analysis.md](docs/b1-region-merge-analysis.md) + [tools/analyze_region_merge.gd](new-game-project/tools/analyze_region_merge.gd) (read-only headless analysis): 13-variant gameplay-criteria sweep over the 938 regions with per-country CSV (`b1_merge_analysis.log`). **V11 criteria adopted** (ROADMAP D15): 854 regions today, zero collapses of ≥4-region countries; dataset regeneration gated on the population/site hook re-run (~750–900 band expected).
  - [ROADMAP.md](ROADMAP.md): D15 (V11 adoption), A3 perf-gate exception for the one-time first 2D cold build, A1 completion status recorded.

## [2.0.0-alpha.39] - 2026-12-07

### Fixed
- **3D conquest border seam and stale highlight** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), live-test report): capturing a slice and then merging it back left the interior cut line drawn, and the old outline highlight could linger. Root cause: split pieces were appended as separate polygons, and the cut line's vertex subdivision differs on each side (T-junctions), which the globe's exact edge-key seam scan cannot match — its scan found 3 of 4 interior edges. Fix: `_union_adjacent_polygons()` dissolves split pieces with the native boolean union (`Geometry2D.merge_polygons`) both when a split child grows and when children merge back, so interior seam geometry never exists; polygons that wrap the antimeridian are excluded from unioning (2D boolean ops would corrupt them). Verified with [diag_split_seam.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_split_seam.gd): merged parent is a single polygon, area conserved exactly (ratio 1.0000), `_collect_interior_border_edges` reports 0 seams, and the selection outline rebuilds from the merged shape (956 == 956 outline verts; outline cache cleared on rebuild).
- **Player badge showed raw split codes** ([pentagon_badge.gd](file:///E:/Projects/idk-demo/new-game-project/ui/pentagon_badge.gd)): split countries have codes like `BLR_player`, which the badge drew raw and overflowing the pentagon. It now draws the country part only (`BLR`) and shrinks the font until it fits; the tooltip still shows the full country name.

### Performance
- **2D Plan conquest no longer rebuilds all 201 countries** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd)): new per-country geometry cache (`_country_geo_cache`) keyed by palette id + polygon content, holding each country's Mercator/closed/bounds pick arrays plus pre-baked fill and border-ribbon vertex/index arrays (wrap copies included). A conquest recomputes only the two touched countries and re-assembles the rest with C-level appends; hover/pick dictionaries keep pointing at the cached arrays.
  - Measured: conquest-path rebuild **406 ms → 52 ms** (7.8×; `tools/diag_vector2d_cache_verify.gd`, plus render-profile U19 `warm_us=52 484 / cold_us=408 134`). **Live 2D conquest resolution frame: 57.5 ms** (was a full ~360–410 ms rebuild in that frame).
  - Correctness proven: warm rebuild is byte-identical to a cold rebuild; after a one-country change the incremental rebuild is byte-identical to a cold rebuild of the same state; cache prunes removed countries.
  - The **first 2D entry per session** still pays the one-time cold build (~406 ms, unchanged) — the cache cannot help the initial build; subsequent entries and conquests are warm.
- Verified: smoke exit 0, `test_game_core` PASS, `diag_diplomacy` 106/106 PASS, `diag_globe_cache_verify` PASS, `diag_vector2d_cache_verify` PASS, `diag_split_seam` clean, `diag_mesh_coverage` unchanged.

## [2.0.0-alpha.38] - 2026-12-07

### Performance
- **In-play conquest freeze removed — globe rebuild now streams across frames** ([globe_vector_map.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/globe_vector_map.gd), profiling pass 2026-12-07):
  - Root cause measured with a new breakdown probe ([diag_geo_assembly.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_geo_assembly.gd)): after the alpha.34 chunk cache, the remaining ~102–117 ms cached rebuild was **assembly**, not geometry — index rebasing in GDScript (~60 ms for 497k land + 554k border indices), border/land mesh upload (~31 ms), array appends (~11 ms). It ran synchronously on every split/merge, **including AI-vs-AI conquests** — the "random FPS drop" symptom.
  - `_build_all_country_geometry()` is now a synchronous wrapper over a resumable state machine (`_start_build` → `_build_country` per country → `_build_step` → `_finish_build`), driven by `rebuild_if_needed()` with a **10 ms per-frame budget** (`BUILD_BUDGET_US`). Changes arriving mid-stream (another conquest) restart the build. The **first boot build still drains synchronously** so the globe doesn't pop in behind the menu. The ~31 ms final mesh-upload step is the floor for the last frame.
  - **Measured (live windowed probe, real GPU, 60 FPS stages):** worst conquest frame **141.1 ms → 50.0 ms** (one frame > 33 ms, none > 100 ms; p95 18.1 ms), the first-conquest zoom-stage spike **144.1 ms → 39.6 ms**, and **no frame > 100 ms anywhere** (was 2). Stream runs ~7–9 frames per rebuild; stage averages stay 16.9–17.2 ms.
  - **Verified:** `diag_globe_cache_verify` PASS (incremental == full, 12.3× speedup), `diag_mesh_coverage` unchanged (200/201 at 0.000 %; ATA 98.967 % is the pre-existing polar artifact), smoke exit 0, `test_game_core` PASS, `diag_diplomacy` 106/106 PASS. `render_profile` U15 now drives the stream to completion and reports `streamed_steps` / `worst_step_us`.
- **Known remaining hitch (documented, not changed):** 2D Plan entry/rebuild still costs ~0.36 s in `build_vector_geometry` on first entry and after a conquest while the 2D Plan is open (harness U18/U19 ~363/361 ms). It could take the same per-country cache treatment as the globe.

## [2.0.0-alpha.37] - 2026-12-07

### Fixed
- **Diplomacy card titles now show the faction's current country/leader name** ([diplomacy_panel.gd](file:///E:/Projects/idk-demo/new-game-project/ui/diplomacy_panel.gd)): rows are built in `_ready()` *before* the player claims a country, so titles kept the generic defaults ("Red Alliance", "Green Republic"). Factions are renamed to their starting country at claim time (`claim_starting_country` → `FACTIONS[f]["name"] = country["name"]`, e.g. "Croatia", or the code "KOS" when the country has no name entry) — the title is now refreshed from the live name on every panel refresh, matching the Event Log.
- **Faction Leaderboard hidden while the Diplomacy panel is open** ([hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)): the two panels share the right side of the screen, so leaderboard text bled through the diplomacy card rows. `HUD.set_leaderboard_obscured()` remembers the previous visibility and restores it on close; all panel visibility paths (toggle, game over, menu, selection) now go through one `main.gd` chokepoint, `set_diplomacy_panel_visible()`, so a forced hide can never leave the leaderboard permanently invisible.

### Changed
- **War declarations are real penalties** (`GameRules.DIPLOMACY_CONFIG`, [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd)): a plain declaration now immediately adds **+15 aggression** to the declarer (`aggression_per_war_declaration`) and drops the target's opinion of the declarer by **−45** (`war_declaration_opinion_hit`, was −10). Pact-break declarations keep their existing larger opinion hits and aggression spikes.
- **Verified**: [diag_diplomacy.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_diplomacy.gd) — white-peace expectations updated for the new declaration hit; new checks for −45 opinion and +15 aggression after player and AI declarations. `test_game_core` PASS, smoke test exit 0.

## [2.0.0-alpha.36] - 2026-12-07

### Fixed
- **Diplomacy panel now shows the opinion that actually matters** ([diplomacy_panel.gd](file:///E:/Projects/idk-demo/new-game-project/ui/diplomacy_panel.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd)): playtest feedback said opinion "doesn't change whatever you do" — every player action (donation, war declaration, sanctions) moves the **AI's opinion of the player**, but the panel bars and top-bar tooltips displayed the **player's opinion of the AI**, a direction nothing in the code reads. Both now show each faction's opinion of you ("their view of you"), with a hint line in the panel explaining the direction.

### Changed
- **Opinion tuning so actions stick** (`GameRules.DIPLOMACY_CONFIG`): drift toward 0 slowed **0.4/s → 0.1/s** (a max donation used to decay to zero in ~37 s), donation cap **15 → 25**, threat pressure softened **0.1 → 0.05**/opinion-per-s so donations can offset it.
- **Declines explain themselves**: NAP/alliance/trade declines now log the reason — the opinion gap ("opinion 12, need 20") or the leader rule ("they refuse to ally the strongest military power") — instead of a generic "declined".

### Added
- **White peace — wars are no longer total-or-death** ([game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd) `propose_white_peace`, [diplomacy_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/diplomacy_rule.gd) `apply_white_peace` / `white_peace_refusal_reason`):
  - At war, the diplomacy panel's war button becomes **Propose Peace** — two-step confirm (auto-disarms after 3 s, misclick protection). A signed white peace ends that war pair: status quo (no territory changes), both sides back to Neutral, +5 opinion recovery both ways.
  - AI acceptance model: accepts when at a military disadvantage (self-preservation) or when opinion ≥ `ai_accept_peace_opinion` (+10); otherwise refuses ("they believe they are winning") — a winning war can still be fought to the end.
  - **Losing AIs sue for peace**: a faction at war while outmatched proposes white peace to the player through the existing Accept/Decline popup (45 s per-pair cooldown); AI→AI peace resolves instantly with the same model.
  - `peace_signed` gets a toast (softer tone than war events) and a green event-log entry; `propose_white_peace` added to the server-authoritative MP RPC ([multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd)).
- **Verified**: [diag_diplomacy.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_diplomacy.gd) — **103/103 checks pass** (new §15 white peace: player-proposed accept when losing / refuse when winning / retry cooldown / outside-war rejection, AI-sued peace accepted via the popup; leader-refusal reason check; donation cap updated to 25). `test_game_core` PASS, smoke test exit 0, diplomacy tick **0.097 ms** (unchanged). Docs updated: [rules_pipeline.md](file:///E:/Projects/idk-demo/new-game-project/docs/rules_pipeline.md) §6.
- **Still deferred**: conditional peace/surrender (territory or tribute terms), military access (B2), resource trade (B1), diplomacy depth (B4).

## [2.0.0-alpha.35] - 2026-12-07

### Added
- **Milestone A1 — Diplomacy v1: opinion engine, hybrid war gating, NAP/alliances, money trade, sanctions, diplomacy panel** (ROADMAP A1; kanban card `diplomacy-2026-07-05`):
  - **Hidden opinion engine** ([game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd), [diplomacy_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/diplomacy_rule.gd)): asymmetric opinion per ordered faction pair (−100…+100, the four factions only — neutrals are never diplomatic actors), drifting toward 0 every tick; continuous modifiers for **military threat** (weaker sours on stronger, proportional to troop gap) and **shared enemies** (capped drift toward each other). Visible statuses: Neutral / Hostile (derived from opinion < −50) / At War / NAP / Allied.
  - **Hybrid war rules**: faction-vs-faction attacks now require a declared war — `validate_attack`/`validate_multi_attack` reject with *"Not at war with X — declare war first."*, the AI target filter skips non-war faction targets, and the action button becomes **Declare War** (a diplomatic act, no troops) for undeclared enemies. Neutral countries remain free targets. Wars end only on faction elimination (no peace treaties in v1).
  - **Attacks react to pacts** (`notify_attack_launched`, fired when an operation launches — player or AI): NAP broken → war + −55 opinion + aggression spike; alliance attacked → war + −60 opinion + **the victim's allies are dragged into the war** ("attacking a member declares war on both"); bystander factions sour on aggressors (−5).
  - **Aggression meter + defensive coalitions (banding only)**: unprovoked attacks/pact breaks raise the meter (decays over time); at 50+ a coalition forms against the aggressor from factions below −20 opinion — opinion **lock** + AI attack-priority bonus (+15). No automatic coalition wars (avoids cascade wars, per design decision).
  - **Player action APIs** ([game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd)): `send_money` (donation, capped +15 opinion), `propose_nap`/`propose_alliance`/`propose_trade` (instant resolve vs AI with spam cooldown), `declare_war` (formal pact-break penalties on NAP/allied partners), `impose_sanctions`/`lift_sanctions` (−25% income + −20 opinion; kills trade deals between the pair), `respond_to_proposal`. All tuning constants live in `GameRules.DIPLOMACY_CONFIG` (AGENTS.md §6).
  - **Trade deals**: permanent-until-war/sanctions relationship markers — each active deal adds **+10% gross money income** to both sides (applied in `update_faction_incomes`); cancelled by war, sanctions, or elimination.
  - **AI diplomacy**: proposal waves every 8 s — AI→AI pacts resolve instantly (low-frequency world texture), AI→player proposals arrive as an Accept/Decline popup. Acceptance model: opinion thresholds per pact type + **self-preservation — the AI never allies the military leader**. AI war declarations at opinion ≤ −60 on a 30 s per-faction cooldown; AI respects its own pacts. Opinion-driven targeting tweaks AI attack scores (disliked foes +10, coalition bonus, ally coordination +8).
  - **Diplomacy panel** ([diplomacy_panel.gd](file:///E:/Projects/idk-demo/new-game-project/ui/diplomacy_panel.gd)): per-faction status + bipolar opinion bars, aggression meter, action buttons (send money with $100/250/500 presets, Trade, NAP, Ally, Declare War/At War, Sanctions/Lift), and a colour-coded event log. Opened from a new 🕊️ top-bar button ([hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd)) with per-faction relation icons (⚔ 🤝 📜 😠) and war-level event toasts ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)).
  - **Persistence + minimal multiplayer**: diplomacy state saved/loaded (legacy saves fall back to a fresh engine); server-authoritative `server_request_diplomacy_action` RPC + diplomacy block in `broadcast_game_state` + proposal broadcast ([multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd)). Full MP diplomacy playtesting deferred to A3.
  - **Verified**: [diag_diplomacy.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_diplomacy.gd) — **84/84 checks pass** (drift/locks, donation caps, unprovoked/NAP/alliance reactions, coalition form-lock-dissolve, AI acceptance incl. leader refusal, trade/sanction income wiring, war gating both validators, AI declarations, AI→AI and AI→player proposals, elimination cleanup); diplomacy tick **0.095 ms** (1000-tick harness, well under the 0.5 ms guardrail). `test_game_core` PASS (no regressions), smoke test exit 0, `render_profile` clean (PROFILE_DONE; the recurring `_draw()` harness noise is pre-existing).
  - **Deferred by design**: peace treaties/surrender, military access (B2), resource trade (B1), diplomacy depth (B4), AI-initiated sanctions. Docs updated: [rules_pipeline.md](file:///E:/Projects/idk-demo/new-game-project/docs/rules_pipeline.md) §1/§2 action flow + new §6 Diplomacy.

## [2.0.0-alpha.34] - 2026-12-06

### Fixed
- **Conquest / split globe-rebuild stutter eliminated — ~1.33 s → ~112 ms incremental** ([globe_vector_map.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/globe_vector_map.gd) — `RENDER_PROFILE.md` source 1/5):
  - Every partial-conquest split and every merge-back (player **or** AI) marked the globe geometry dirty and re-emitted land meshes for all 201+ countries in a single frame — a ~1.33 s freeze mid-game, including for AI-vs-AI conquests.
  - `_build_all_country_geometry()` now keeps a **per-country geometry chunk cache** (`_geo_cache`): each country's land + border chunks are baked once, keyed by exact polygon content + the palette id baked into the UVs. A rebuild recomputes only the countries whose polygons actually changed (a split/merge touches two) and re-assembles the cached rest with C-level `append_array` + index offsets; countries erased by a merge-back / new-game restore are pruned from the cache.
  - Measured: incremental rebuild **111.9 ms** vs full **1 120.7 ms** → **10.0×** ([diag_globe_cache_verify.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_globe_cache_verify.gd) — cache-chunk identity, vertex sums, prune 202→201). Harness U15 ~139–165 ms (was ~1 330 ms).
  - Assembly proven byte-identical: `_build_country_chunk()` reproduces the old inline per-country math exactly (git-diff verified), and `diag_mesh_coverage` shows **200/201 countries at 0.000 % missing area** — a misplaced/corrupted triangle would break a country's coverage. (ATA's 98.97 % is a **pre-existing** polar/shoelace artifact — Antarctica wraps the pole, so its lon/lat shoelace area is not the spherical emitted area — confirmed not a regression.)
- **Subnational layers stream instead of freezing — 2D entry ~2.04 s → ~0.55 s, ~1.0 s first-hover freeze gone** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd) — `RENDER_PROFILE.md` sources 2/3):
  - Both 938-region builds were single-frame synchronous stalls: the mercator subdivision-border build (`vector_map_2d._ensure_subnational_built`, ~433 ms — on 2D entry and on every conquest rebuild while the 2D plan is open) and the pixel pick-cache + subdivision-mesh build (`map_2d._ensure_subnational_scaled`, ~942 ms — the **dominant** 2D-entry stall, fired synchronously by the `show_subdivisions` setter on entry, and the ~1 s first-subnational-hover stall after a load / new-game invalidation).
  - Both are now **chunked**: a region queue is processed 24 regions per frame (`SUBNATIONAL_BUILD_CHUNK` / `SUBNATIONAL_SCALED_CHUNK`) driven from `_process`, appending into persistent build arrays and finalizing one batched border mesh when the queue drains. The per-region build logic is extracted verbatim, so the output is identical — only the scheduling changed. The pixel build is driven from `map_2d._process`, which **self-pauses when idle** — so kickoff forces `set_process(true)` and the idle self-pause is skipped while `_sub_scaled_building` (pausing resumes automatically once it finalizes; [diag_subnational_process_verify.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_subnational_process_verify.gd) verifies it streams to completion in 40 real frames, then re-pauses).
  - Measured: vector build 433 ms → **40 chunks × ~11 ms** (max 41 ms, [diag_subnational_chunk_verify.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_subnational_chunk_verify.gd)); pixel build 942 ms → **40 chunks × ~24 ms** (max 80 ms, [diag_subnational_scaled_verify.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_subnational_scaled_verify.gd)). Harness U18 (2D entry) **~545 ms** (was ~2 040 ms windowed); U11 pick query 3–6 µs.
  - *Trade-off:* during the ~1 s streaming window after a trigger, subnational hover picks degrade gracefully (unbuilt regions aren't pickable yet) and subdivision borders appear once the build finalizes — strictly better than the prior multi-hundred-ms freeze.
- **Profiling harness updated** ([render_profile.gd](file:///E:/Projects/idk-demo/new-game-project/tools/render_profile.gd)): U10 now drives the chunked pixel build to completion (reporting chunk count) instead of timing one synchronous call. Full re-run clean — `render_profile4.log`, PROFILE_DONE, 43 benches, no new errors (the recurring "Drawing is only allowed inside `_draw()`" lines are pre-existing harness noise, present since the original profile).

## [2.0.0-alpha.33] - 2026-12-06

### Fixed
- **Redundant ~1.3 s globe rebuild on load / new campaign eliminated** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) — `RENDER_PROFILE.md` source 4):
  - `_sync_split_map_cleanup()` marked both vector maps' geometry dirty **unconditionally**, so every load / new campaign paid the full `_build_all_country_geometry()` rebuild (~1.33 s measured) even when the country set had not changed.
  - The dirty marks now fire only inside the pixel-cache size-mismatch branch — the mismatch *is* the "splits existed" signal, because `restore_base_countries()` erases split children from `GameState.countries` but not from `map_2d`'s caches. Merge-back keeps both caches in sync during play, so skipping there is safe too.
  - Verified with [diag_split_cleanup_fix.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_split_cleanup_fix.gd): no-split state → no dirty mark; split state → `scale_polygons()` resync + dirty mark. Profiling harness re-run shows no regressions (`render_profile3.log`).
- **Dead signal connection removed** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)): `GameState.connect("ready", scale_polygons)` never fired — the signal fires during autoload startup, before `map_2d` exists. Re-scaling is already handled by the count-mismatch path and the incremental cache updates in `split_country_state()` / `merge_back_split_countries()`.

## [2.0.0-alpha.32] - 2026-12-06

### Added
- **Render-effect profiling: harness, live probes, and ranked lag report** ([RENDER_PROFILE.md](file:///E:/Projects/idk-demo/RENDER_PROFILE.md)) — no gameplay code changed.
  - [tools/render_profile.gd](file:///E:/Projects/idk-demo/new-game-project/tools/render_profile.gd): stopwatch harness (AGENTS.md §5 pattern) profiling **45 render effects** — 30 user-triggered (U00–U30: hover/rotate/zoom, label culling, 2D-plan enter/exit/pan, attack/select) and 12 CPU-triggered (C01–C12: growth/AI ticks, vision, building cache, leaderboard, combat overlays). Boots the real `main.tscn`, plays to `playing`, freezes per-frame loops, then times each effect function with `Time.get_ticks_usec()` (best-of-N + average). Verified in headless **and** windowed runs (RTX 4080 SUPER, D3D12) — CPU costs agree within ~35 %.
  - [tools/diag_frame_probe.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_frame_probe.gd) / [tools/diag_frame_probe2.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_frame_probe2.gd): temporary live-window probes (autoload pattern, wiring removed after use) — staged frame-time recording plus focused wall-clock diagnostics of the 2D-entry and split-conquest chains.
  - **Findings — five effects own all perceptible lag** (single-frame synchronous stalls): globe geometry rebuild **~1.33 s** on every split/merge-back in 3D (also fires for AI-vs-AI conquests mid-game); 2D-plan entry **~2.04 s** one-shot; subnational pixel build **~1.00 s** on first hover after load/new-game invalidation; `scale_polygons` **~0.77 s** on load/new campaign with splits — plus a redundant unconditional globe rebuild (**~2.1 s combined**); 2D geometry rebuild **~0.39 s + ~1.1–1.6 s** subnational rebuild on conquest while the 2D plan is open. Everything else measures **≤ ~3 ms per event** (hover chain ~2.3 ms, AI tick ~2.8–4.3 ms, building cache ~2.7 ms).
  - **Methodology notes:** multi-second synchronous stalls do **not** appear in script-visible frame deltas (observed ceiling ~137–141 ms; a 1.94 s wall-clock-measured `enter_2d_plan_mode` stall was invisible to frame-time recording) — wall-clock stopwatches are the reliable instrument; `Input.parse_input_event` KEY_M events do not reach `main._unhandled_input`; draw-callback benches measure CPU-side prep only (headless rejects real draw calls). Raw outputs: `render_profile2.log`, `render_profile_window.log`, `frame_probe2.txt`, `render_profile_live.txt`.

## [2.0.0-alpha.31] - 2026-12-06

### Fixed
- **Merged-back countries no longer show the old split line** ([globe_vector_map.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/globe_vector_map.gd)):
  - After a partial conquest splits a country and a later full conquest calls `merge_back_split_countries()`, the parent keeps both halves as **adjacent polygons** (GDScript has no polygon union). The globe's border pass drew every polygon's outline, so the shared frontline edge was re-emitted as a border and the "split" line stayed visible inside what is now a single country.
  - Country borders now run a per-country **interior-edge scan** (`_collect_interior_border_edges()`): any edge used by 2+ of the country's own polygons is an interior seam and is skipped when emitting border quads. Single-polygon countries skip the scan entirely. Genuine international borders are drawn by each side separately (used once within each country), so they are unaffected; antimeridian-split polygons don't touch, so no false seams.
  - The hover/select highlight outline (`_build_single_outline_mesh()`) applies the same interior-seam skip, so selecting a merged-back country no longer traces the old frontline.
  - Verified with [diag_merge_border.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_merge_border.gd): a two-polygon player country beside an ai_red neighbour — before the fix a vertical seam runs through the middle of the player's territory; after, the player's land is uniform while the international border with the neighbour remains.

## [2.0.0-alpha.30] - 2026-12-06

### Fixed
- **Partial-conquest territory now takes the attacker's colour** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)):
  - When an attack is defended and only part of a country is captured, `split_country_state()` creates a new country for the attacker's share and shrinks the defender's polygons. It marked the 2D Plan (`vector_map_2d`) geometry dirty but **never** the 3D globe, and `trigger_redraw()` only flags globe *colours*. The globe's land geometry therefore stayed stale, so the attacker's freshly split territory was never re-emitted and never rendered in the attacker's colour — only the frontier line showed.
  - `split_country_state()` and `merge_back_split_countries()` now also call `globe_vector_map.mark_geometry_dirty()`, rebuilding the globe's land mesh + palette so the captured share renders in the attacker's colour (and merged-back territory re-renders under the parent). Verified with [diag_split_capture.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_split_capture.gd): before the fix a player-owned region is absent from the globe; after, it renders in the owner colour.

## [2.0.0-alpha.29] - 2026-12-06

### Added
- **Regional Buildings & Facility Icons** ([game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd), [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd), [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd)):
  - **Buildings are now regional, not national.** Fortification, Industry, Radar, and Supply Depots attach to the **938 subnational regions** (e.g. `AFG-1`) instead of the 201 countries. Each region stores its own `{fortification, industrial, radar, logistics}` levels; country-wide effects aggregate upward via a cached `get_country_building_levels()` (fortification/industry/logistics summed, radar tracked as `radar_max` for vision and summed for defense).
  - **Representative icons appear wherever you build.** Every region with facilities drawn gets an emoji marker — 🛡️ fort, 🏭 industry, 📡 radar, 📦 supply depot — rendered as a `Label3D` billboard on the **3D globe** (camera-side + fog-of-war culled, like capitals) and as a gold-outlined pill in the **2D Plan** overlay (anchored from each region's geographic centre, so icons show with Borders on or off).
  - **Region-aware build targeting.** Clicking a country in the 2D Plan (with Borders on) targets the clicked subnational region; the globe and Borders-off clicks target the country's largest primary region (`resolve_build_target()`). The Buildings panel header now names the targeted region, and all five build buttons (Fortify / Industrialize / Mobilize / Radar / Supply Depot) construct into that region. Mobilize stays country-level (troops).
  - **Persistence & migration.** Saves write a `subnational_buildings` map (only non-empty regions); loads restore it, then migrate legacy country-level `*_level` keys from pre-regional saves into the country's primary region. Buildings persist through conquest as infrastructure. `clear_game_state()` resets all regional buildings.
  - **AI builds regionally.** AI fortify/industrialize decisions now pick a specific region of a border/interior country and call the shared `main.on_building_constructed()` hook (refreshes globe icons, marks the 2D Plan dirty, refreshes an open Buildings panel).
  - **Multiplayer syncs regions.** `server_request_economic_action()` validates ownership via the region's parent country and applies facilities regionally; `broadcast_game_state()`/`client_receive_sync()` carry a `regions` payload and refresh building icons on clients.
  - Added [diag_regional_buildings.gd](file:///E:/Projects/idk-demo/new-game-project/tools/diag_regional_buildings.gd), a headless regression probe verifying build-target resolution, per-region construction, country aggregation, building caps, defense multiplier, and state reset.

## [2.0.0-alpha.28] - 2026-12-05

### Fixed
- **Spherical T-Junction Cracks Elimination** ([globe_vector_map.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/globe_vector_map.gd)):
  - Replaced uniform 4-way per-triangle subdivision with deterministic **canonical edge-only subdivision** (`_edge_needs_split()` per edge midpoint, `MAX_TRI_EDGE_DEG = 1.6°`, `MAX_TRI_SUBDIV_DEPTH = 8`) in `_emit_subdivided_tri()`, ensuring adjacent triangles of different spans always share exact midpoints along every interior edge with zero spherical T-junction gaps across Italy, France, Switzerland, Croatia, and other detailed countries.

## [2.0.0-alpha.27] - 2026-12-05

### Changed
- **Subpixel-Perfect Native 3D Vector Globe Renderer** ([globe_vector_map.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/globe_vector_map.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)):
  - Added `GlobeVectorMap` mounted directly on `GlobeMeshInstance`, projecting ear-clipped and spherically subdivided country triangles (`MAX_TRI_EDGE_DEG = 2.6°`, `R_LAND = 1.0014`) and camera-distance-adaptive tangent-plane border ribbons (`MAX_SEG_DEG = 1.8°`, `fwidth()` subpixel AA) onto the 3D sphere so coastlines, country fills, country borders, subnational subdivisions, and hover/selection outlines render vector-sharp at any zoom with zero `8192x4096` texel pixelation.
  - Replaced the pixelated `albedo_texture` globe shader in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) with an analytic Ocean Sphere Vector Shader (deep slate-navy ocean, `fwidth()`-antialiased 15° lat/lon graticule, Rayleigh limb scattering, twilight band, soft `ROUGHNESS = 0.72` / `SPECULAR = 0.14` eliminating white specular glare), while compositing dynamic `overlay_texture` combat sweeps and arrows cleanly on both ocean and land.
  - Disabled static `8192x4096` `MapViewport` redraws and static hover/selection raster draws in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd) (now handled by `GlobeVectorMap` in 0.01ms palette updates).

## [2.0.0-alpha.26] - 2026-12-05

### Changed
- **Original Base Borders & Clipped Consolidated Subdivisions** ([world_regions.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions.json), [world_adjacency.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_adjacency.json), [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json), [consolidate_subdivisions.gd](file:///E:/Projects/idk-demo/new-game-project/tools/consolidate_subdivisions.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd)):
  - Restored [world_regions.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions.json) (`201` countries) and [world_adjacency.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_adjacency.json) strictly from [world_blank.svg](file:///E:/Projects/idk-demo/new-game-project/assets/world_blank.svg) so the initial map renders only the original country boundaries with zero extra groupings.
  - Updated [consolidate_subdivisions.gd](file:///E:/Projects/idk-demo/new-game-project/tools/consolidate_subdivisions.gd) to keep `world_regions.json` untouched while clipping consolidated real administrative subdivisions (`938` regions across `201` countries, `4` residual overlaps) strictly to each country's original outline and absorbing coastal slivers cleanly so toggling **Borders** adds only consolidated internal borders without duplicate coastlines.
  - Gated `SubdivisionBordersMesh`, subnational hover outlines/picking, and subnational map labels strictly behind `Map2D.show_subdivisions` in [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd) (removing automatic zoom-in reveal when **Borders** is OFF).
- **Synchronized & Smooth 3D ↔ 2D Transition** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [camera_controller.gd](file:///E:/Projects/idk-demo/new-game-project/utils/camera_controller.gd)):
  - Replaced hardcoded jump zooms and cursor-offset snapping with exact bidirectional spherical/Mercator scale matching (`_3d_dist_to_2d_zoom()`, `_2d_zoom_to_3d_dist()`, factoring camera FOV, viewport height, and `cos(lat)`) and exact center ray projection (`globe_mesh.to_local()`).
  - Converted 3D camera zoom steps in [camera_controller.gd](file:///E:/Projects/idk-demo/new-game-project/utils/camera_controller.gd) to multiplicative `ZOOM_STEP = 1.18` distance-from-surface scaling matching 2D Plan Mode's `ZOOM_FACTOR`, and added a `0.20s` cubic cross-fade (`tween_method(set_transition_alpha)`) keeping both views aligned before disabling idle 3D SubViewports.
- **3D Globe Render Quality & Bolder Tactical Borders** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [main.tscn](file:///E:/Projects/idk-demo/new-game-project/scenes/main.tscn), [project.godot](file:///E:/Projects/idk-demo/new-game-project/project.godot), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd)):
  - Increased globe sphere tessellation (`192x96` segments), enabled `4x MSAA` 3D anti-aliasing in [project.godot](file:///E:/Projects/idk-demo/new-game-project/project.godot), added subtle 15° ocean graticule + unified `#0f1a29` ocean tone in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), sharpened `globe_shader` texture sampling (`-0.55` LOD bias, tighter `2.8px` relief bevel, `bump_strength = 0.45`, border-crease darkening, land/ocean specular contrast).
  - Increased country and subnational border thickness across both 3D (`1.65 * LINE_SCALE` country, `1.10 * LINE_SCALE` subdivision) and 2D Vector Plan (`1.15 * inv_z` country, `0.78 * inv_z` subdivision, tighter AA feathering) for crisper, bulkier territorial silhouettes.

## [2.0.0-alpha.25] - 2026-12-05

### Changed
- **Real Administrative Regions Unification & Consolidation** ([parse_svg_v2.js](file:///E:/Projects/idk-demo/new-game-project/parse_svg_v2.js), [consolidate_subdivisions.gd](file:///E:/Projects/idk-demo/new-game-project/tools/consolidate_subdivisions.gd), [world_regions.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions.json), [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json), [world_adjacency.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_adjacency.json)):
  - Replaced synthetic Voronoi partitions with **real administrative subdivisions** from `world_subdivisions.svg`, preserving SVG painter's order in `parse_svg_v2.js` and unstacking overlapping layered SVG paths (`TWN`, `MAR`, `LKA`, `KOS`, `BRA-DF`, `ATA`) via `Geometry2D.clip_polygons` (`3,249` raw paths → `2` residual overlaps out of `947` final regions).
  - Rebuilt [world_regions.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions.json) country boundaries directly from the union of unstacked real subdivisions (preserving `CYN`, `KAS`, `SMR`, `SOL`, `VAT`), and regenerated [world_adjacency.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_adjacency.json) so both the global map and subnational borders share the exact same base geometry and coastline detail.
  - Consolidated small adjacent real provinces/counties together (`MIN_TRUE_AREA = 3.5` deg², `SOFT_MAX_MERGED_AREA = 12.0`, `MAX_REGIONS_PER_COUNTRY = 22` mergeable cap) into **`947` real macro-regions** (e.g., `ROU: 3`, `DEU: 4`, `POL: 4`, `JPN: 5`, `ITA: 6`, `ESP: 7`, `TUR: 11`, `CHN: 23`, `USA: 26`, `RUS: 26`; `BEL` and `CHE` remain 1 clean region).

## [2.0.0-alpha.24] - 2026-12-05

### Added
- **Upgraded 3D Globe Visuals, Dual-Layer Atmosphere, Deep Space Skybox & UITheme Globe Labels** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd)):
  - Removed the debug meridian/pole pins (`N`, `S`, `GMT 0`, `90 E`, `90 W`) from the 3D globe.
  - Replaced the blocky skybox shader with a spherical multi-octave deep-space `Starfield` shader featuring circular anti-aliased spectral stars, smooth twinkling, a tilted Milky Way dust nebula aligned with `UITheme` deep-navy hues, and a configured `WorldEnvironment`.
  - Upgraded the atmosphere into an analytic outer halo (`AtmosphereGlow`, `radius = 1.085`, `cull_front`, `blend_add`) with zero hard outer edges plus surface Rayleigh limb scattering, twilight terminator tinting, and deep-ocean depth shading inside `globe_shader`.
  - Increased 3D `Label3D` raster resolution (`CountryLabels`: `font_size = 32`, `pixel_size = 0.00055`; `FloatingLabels`: `font_size = 36`, `pixel_size = 0.00085`) and aligned label tints/outlines with `UITheme`.
  - Replaced the previous screen-space projected `_GlobeCapitalsOverlay` with 3D world-locked `CapitalDots` (`MultiMeshInstance3D` batch on `globe_mesh`, `TRANSPARENCY_ALPHA`, `no_depth_test = true`, `render_priority = 12`, `sorting_offset = 10.0`) and high-DPI `CapitalLabels` (`Label3D` at `font_size = 28`, `pixel_size = 0.00042`, `outline_size = 8`, `no_depth_test = true`, `render_priority = 14`, `sorting_offset = 11.0`) anchored directly onto `globe_mesh` so capitals render above region highlights, stay locked to exact coordinates during camera movement, and hide automatically during 2D/3D transitions, alongside high-DPI `CountryLabels` / `FloatingLabels` (`UITheme` colors/outlines) and `UITheme` pills in `Map2D` and `VectorMap2D`.

### Changed
- **GPU-Batched 2D Vector Plan Renderer & Lazy Subnational Build** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd)):
  - Replaced ~260 individual `MeshInstance2D` fill nodes with a single batched `CountryFillsMesh` (`ArrayMesh` + `512x1` RGBA8 palette texture updated via `ImageTexture.update()` for O(1) faction, fog-of-war, hover, selection, and flash coloring).
  - Replaced CPU-side `draw_polyline` loops over all 201 countries and consolidated subnational borders (previously reaching ~22,400 draw calls and ~430–511 ms frames on zoom/combat) with two batched GPU `ArrayMesh` layers (`CountryBordersMesh` and `SubdivisionBordersMesh`) driven by a custom `canvas_item` vertex-expansion shader (`half_width_world = width / zoom`), achieving constant screen-space border widths with zero CPU redraws on pan or zoom.
  - Replaced hover/selection/combat target outline `draw_polyline` redraws with lazily cached per-country/subdivision border `ArrayMesh` pools and triangulated fill caches (`RenderingServer.canvas_item_add_triangle_array`).
  - Culled world lat/lon graticule lines strictly to the padded visible viewport rectangle, precomputed capital Mercator coordinates, and cached `ThemeDB.fallback_font` string widths in `_VectorPlanTextOverlay`.
  - Deferred initial 2D Mercator geometry construction until first `enter_mode()`, moved subnational border construction to lazy `_ensure_subnational_built()` (triggered only when zoomed in `>= 1.5x` or subdivisions toggled), merged Mercator projection/dedupe/AABB computation into `_convert_poly_to_mercator()`, and added union bounding-box + last-hit fast paths and parent-scoped lookup in `get_country_at_mercator()` / `get_subnational_at_mercator()`.
- **Render-Mode Isolation & Live 2D State Sync** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)):
  - Disabled `VectorMap2D` (`PROCESS_MODE_DISABLED`) at startup and on `exit_mode()`, and fully disabled 3D scene/SubViewport processing (`camera_controller`, `click_area`, `DirectionalLight3D`, `_atmosphere_node`, `_starfield_node`, `CountryLabels`, `FloatingLabels`, `MapViewport`, and `OverlayViewport`) while 2D Plan Mode is active.
  - Wired `vector_map_2d.mark_state_dirty()` into growth ticks, AI operation launches, player `start_operation()`, and non-conquest/reinforcement combat resolutions so troop counts and colors stay synchronized in 2D Plan Mode without waking disabled 3D viewports.

### Fixed
- **Comprehensive Cache Invalidation Audit** ([game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd), [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd), [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd)):
  - Invalidated `GameRules.compiled_neighbors_cache`, `GameRules` vision cache, and `VectorMap2D` geometry in both `split_country_state()` and `merge_back_split_countries()` whenever split countries (e.g. `SAU_ai_green`) are created or merged back; erased stale `_local_pos_cache`, `hovered_country_id`, and `selected_countries_ids` entries on merge.
  - Added `_base_country_geometry` snapshot and `GameState.restore_base_countries()` inside `clear_game_state()` and `load_game_from_slot()` (plus `_sync_split_map_cleanup()` in `Main`) so starting a new campaign or loading a save cleanly removes leftover dynamic split regions, rebuilds `Map2D`/`VectorMap2D` caches, and frees orphan 3D labels.
  - Updated `GameRules._deduct_source_troops()` in `start_multi_operation()` so `GameState.faction_troop_counts` stays synchronized on operation launch, and added `GameRules.invalidate_vision_cache()` + `GameState.update_faction_incomes()` in `MultiplayerManager.client_receive_sync()`, `claim_starting_country()`, `start_selection_phase()`, and `load_game_from_slot()`.
  - Added `countries.has(...)` defensive checks across neighbor dictionary lookups in `AIDecisionRule` (`is_interior_province`, `_run_ai_economy_decisions`, `_run_single_ai_decision`, `find_best_reinforce_target`, `get_graph_distance_to_enemy`) and legacy helpers in `GameRules`.

## [2.0.0-alpha.23] - 2026-12-05

### Changed
- **Unified Same-Base Subnational Borders Generator** ([generate_subdivisions.gd](file:///E:/Projects/idk-demo/new-game-project/tools/generate_subdivisions.gd), [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json)):
  - Replaced the separate-SVG subdivision source (`world_subdivisions.svg`) with a unified generator that derives all subnational regions directly from the global map's exact polygons ([world_regions.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions.json)), guaranteeing 100% identical coastlines, border detail, and outer country boundaries on both the 3D Globe and 2D Vector Plan.
  - Partitioned landmasses `>= 5.5` true deg² using `cos(lat)`-isotropic Lloyd-relaxed Voronoi cells with deterministic shared organic edges (`_apply_organic_edges`) and sequential Clipper subtraction (`Geometry2D.clip_polygons`), merging coastal slivers `< 1.6` deg² and deduplicating overlapping same-country polygons (`NZL`, `ZAF` enclave ring) for **0 overlaps** across all 201 countries.
  - Reduced noisy micro-sections from `2,515` (`1,386` after first pass) down to **`888` clean, balanced regions** (e.g., `ROU: 3`, `DEU: 5`, `GBR: 3`, `ITA: 3`, `POL: 4`, `JPN: 5`, `TUR: 10`, `USA: 14`, `RUS: 19`, `CHN: 12`; small nations like `BEL` and `CHE` remain 1 clean region).

## [2.0.0-alpha.22] - 2026-12-05

### Added
- **Subpixel-Perfect 2D Vector Plan Mode** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [camera_controller.gd](file:///E:/Projects/idk-demo/new-game-project/utils/camera_controller.gd), [bottom_hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/bottom_hud.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd)):
  - Implemented `VectorMap2D` rendering countries and consolidated subnational regions natively in Web Mercator vector coordinates using pre-triangulated `ArrayMesh` fills (`MeshInstance2D`), viewport-culled screen-space constant-width antialiased borders (`1.4 / zoom` and `0.9 / zoom`), lat/lon graticules, combat arrows/pulses, and seamless horizontal Pacific wrapping.
  - Added screen-space `_VectorPlanTextOverlay` for razor-sharp troop badges, capital city markers, and zoom-revealed granular subnational region names.
  - Added seamless zoom-in transition from the 3D Globe into 2D Vector Plan Mode (and zoom-out back to 3D centered on the same coordinates), plus a dedicated `📐 2D Plan` / `3D Globe` slot button in `BottomHUD`, `[M]` keyboard shortcut, and 2D-aware tactical minimap tracking.
- **Subnational Region Consolidation Tool** ([consolidate_subdivisions.gd](file:///E:/Projects/idk-demo/new-game-project/tools/consolidate_subdivisions.gd), [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json)):
  - Built an offline `Geometry2D` Clipper polygon-union consolidation pipeline merging tiny adjacent subdivisions (`true_area < 1.8` deg²) and grouping nearby micro-islands within each parent country, dissolving internal seam borders and consolidating `2,515` raw regions into `1,386` balanced, readable regions (e.g. `ROU: 41 → 7`, `GBR: 79 → 22`, `TUR: 78 → 25`, `JPN: 42 → 10`, `BGR: 27 → 3`, `SRB: 26 → 3`).

### Fixed
- **2D Vector Plan Borders Z-Order & 3D Scene Pausing** ([vector_map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/vector_map_2d.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)):
  - Moved 2D vector borders, subnational borders, hover/selection highlights, and combat arrows onto dedicated child `Node2D` layers (`z_index = 2..4`) above `_mesh_root` (`z_index = 1`) so country fills no longer cover borders.
  - Decoupled static border drawing from camera panning (static borders now redraw only on zoom changes ≥ 5% or `Borders` toggle, keeping panning GPU-cached).
  - Completely disabled 3D globe processing/lighting (`globe_mesh`, `DirectionalLight3D`, `_update_v05_visuals()`, `_update_labels_and_dirty()`) and the 8K/4K `MapViewport` / `OverlayViewport` SubViewports while in 2D Vector Plan Mode, syncing state back on exit.

## [2.0.0-alpha.21] - 2026-12-05

### Added
- **Standardized Reusable UI Theme System** ([ui_theme.gd](file:///E:/Projects/idk-demo/new-game-project/ui/ui_theme.gd), [game_theme.tres](file:///E:/Projects/idk-demo/new-game-project/ui/theme/game_theme.tres), [project.godot](file:///E:/Projects/idk-demo/new-game-project/project.godot)):
  - Created `UITheme` design tokens (glassmorphic naval-slate surfaces, gold/blue/danger semantic borders, typography scale, spacing/radii constants) and generated `res://ui/theme/game_theme.tres` configured globally via `gui/theme/custom`.
  - Registered reusable Godot `Theme` type variations (`GlassPanel`, `ModalPanel`, `CardPanel`, `GoldCardPanel`, `DangerPanel`, `CapsulePanel`, `TopBarPanel`, `ToastPanel`, `PillPanel`, `AccentButton`, `DangerButton`, `SlotButton`, `SlotActiveButton`, `IconButton`, `TitleLabel`, `SectionLabel`, `MutedLabel`, `GoldLabel`, `DangerLabel`) and styled `OptionButton`, `CheckButton`, `CheckBox`, `LineEdit`, `HSlider`, `PopupMenu`, `TooltipPanel`, `ScrollContainer`, and separators uniformly across all screens.
  - Added a quick `🏷️ Labels` cycle slot in [bottom_hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/bottom_hud.gd) to balance the bottom action capsule symmetrically around the central `PentagonBadge`.

### Changed
- **Modernized Menus, Modals & Custom Controls** ([main.tscn](file:///E:/Projects/idk-demo/new-game-project/scenes/main.tscn), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [settings_panel.gd](file:///E:/Projects/idk-demo/new-game-project/ui/settings_panel.gd), [multiplayer_lobby_ui.gd](file:///E:/Projects/idk-demo/new-game-project/ui/multiplayer_lobby_ui.gd), [pentagon_badge.gd](file:///E:/Projects/idk-demo/new-game-project/ui/pentagon_badge.gd), [tooltip_bubble.gd](file:///E:/Projects/idk-demo/new-game-project/ui/tooltip_bubble.gd)):
  - Framed `MainMenu` inside a centered `ModalPanel` (`MenuCard`) with consistent button hierarchy.
  - Restructured `SettingsPanel` with a `ScrollContainer` (`SettingsScroll/RowsVBox`) so all video, gameplay, audio, and pause buttons fit cleanly inside 720p viewports without vertical overflow.
  - Upgraded `SaveLoadOverlay`, `CreditsOverlay`, `AchievementsOverlay`, and `MultiplayerLobbyUI` to use shared `ModalPanel` / `CardPanel` / `AccentButton` / `DangerButton` variations, `z_index = 20`, click-blocking backdrops, scrollable lists, and an inline `ErrorLabel` in the multiplayer lobby.
  - Unified `PentagonBadge`, `TooltipBubble`, and `BottomHUD` custom drawing colors with `UITheme` constants.

### Fixed
- **Eliminated HUD & Overlay Element Overlaps** ([hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [bottom_hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/bottom_hud.gd), [main.tscn](file:///E:/Projects/idk-demo/new-game-project/scenes/main.tscn), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)):
  - Moved `FPSLabel` inside `TopBar`'s right control row (`FPSPill`) so it no longer overlaps `HUDSettingsButton` or `TopRightControls`, and restored the `ResourcesRow` strip inside `TopBar`.
  - Grouped `CountryInfoPanel` and `TargetInfoPanel` inside a dynamic `LeftSidebar` (`VBoxContainer`) positioned dynamically below `TopBar` (`top_bar.size.y + 12`), eliminating overlaps between the two panels and with `TopBar`.
  - Split `BottomHUD` action slots into symmetrical `LeftSlots` and `RightSlots` flanking a dedicated `BadgeSpacer` (`98px`) so `PentagonBadge` no longer covers the center `Buildings` slot, and replaced the `remove_theme_stylebox_override` bug with `SlotButton` / `SlotActiveButton` theme variations.
  - Constrained `StatusPill` strictly left of `PentagonBadge` and `MainActionButton` strictly right of `PentagonBadge` so neither collides with the badge or `TooltipBubble`.
  - Raised `BuildingsPanel` (`BUILDINGS_BOTTOM_CLEARANCE = 156px`) with dynamic viewport height clamping so it no longer overlaps `FlagBadge`, `TooltipBubble`, `StatusPill`, or `MainActionButton`.
  - Adjusted `BottomHUD` max width (`720px`) and `MinimapPanel` clearance (`MINIMAP_BOTTOM_CLEARANCE = 112px`) so the minimap no longer collides with `ActionBar` or `MainActionButton`.
  - Replaced free-floating achievement toasts with a stacked `AchievementToastContainer` anchored below `TopBar` so toasts never cover `TopBar` or stack on top of each other.
  - Removed duplicate `msaa_option.item_selected` signal connection in [settings_panel.gd](file:///E:/Projects/idk-demo/new-game-project/ui/settings_panel.gd).

## [2.0.0-alpha.20] - 2026-12-05

### Fixed
- **Subnational Region Borders Alignment & Parsing** ([parse_svg_v2.js](file:///E:/Projects/idk-demo/new-game-project/parse_svg_v2.js), [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json), [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)):
  - Identified that `assets/world_subdivisions.svg` uses the **Robinson projection** (`1000 × 507.224`, central meridian `~10.04°E`), whereas `parse_svg_v2.js` previously assumed equirectangular coordinates (`lon0 = 0°`), causing subnational borders to misalign with the global map when toggling **Borders**.
  - Implemented cubic-interpolated inverse Robinson projection (`robinsonInverse`) in `parse_svg_v2.js` and regenerated `world_regions_subnational.json` (2,515 regions across 197 global map entities).
  - Replaced the lazy `<g>` regex in `parse_svg_v2.js` with depth-aware group extraction so countries with nested `<g>` elements (`USA`, `GBR`, `CHN`, `AUS`, `PHL`, `IDN`, `ESP`, `MYS`, `AUT`, etc.) are no longer truncated at the first inner `</g>`, skipping lowercase whole-country overlay groups and merging multi-island subdivision groups.
  - Fixed `parsePathD()` in `parse_svg_v2.js` where `M`/`m` commands were overwritten to `L`/`l` before executing, restoring clean subpath handling.
  - Added missing country codes (`KOS`, `SAH`, `PSE`, microstates) and overseas territory parent mappings (`GL` → `DNK`, `GF`/`NC`/`PF` → `FRA`, `PR` → `USA`, `FK` → `GBR`, etc.).
  - Fixed `is_subnational_visible_to_camera()` in `map_2d.gd` (looking up `parent_country` instead of splitting on `"_"`), added triangulation-safe subnational simplification in `scale_polygons()`, and updated `_draw_highlights()` so subnational borders and hover highlights render above hovered/selected country fills.

## [2.0.0-alpha.19] - 2026-12-05

### Changed
- **Godot-Standard Batched GPU Map & Overlay Architecture** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd)):
  - Replaced 1,642 per-polygon fill calls and 1,642 antialiased `draw_polyline()` calls (`~7,538` draw calls / `155 ms` on capture frames) with two batched `MeshInstance2D` `ArrayMesh` layers (`CountryFillsMesh` and `CountryBordersMesh`) driven by a `512×2` `ImageTexture` palette shader (`_palette_tex`). Normal captures and Fog of War updates now update 201 pixels in `< 0.2 ms` CPU time and render in a handful of batched draw calls (`~286` total scene draw calls, `~17 ms` VSync frame).
  - Batched all 3,238 subnational border loops into a single `ArrayMesh` (`SubdivisionBordersMesh`) when `Region Borders` is enabled.
  - Pre-built per-country border ribbon caches (`_country_border_ribbons`) and used `RenderingServer.canvas_item_add_triangle_array()` in `Highlight2D` instead of per-frame CPU `draw_polyline(..., antialiased=true)` calls, cutting multi-op colonization animation draw calls from `~992` down to `~256–276`.
  - Removed morphological `offset_polygon(+2 / -2)` bloat from `merge_polygon_list()` and eliminated redundant geo round-trips in `split_country_state()`, reducing partial conquest split/merge time on large countries like Russia (`RUS`) from `~1,260 ms` down to `< 150 ms`.
- **General Game Engine & Best-Practice Optimizations** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [tooltip_bubble.gd](file:///E:/Projects/idk-demo/new-game-project/ui/tooltip_bubble.gd), [pentagon_badge.gd](file:///E:/Projects/idk-demo/new-game-project/ui/pentagon_badge.gd), [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd), [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd), [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)):
  - Lazy-scaled the 2,515 subnational regions (`_ensure_subnational_scaled()`) only when Region Borders are toggled on, avoiding ~3,238 polygon simplifications/triangulations at startup, and scoped `get_subnational_region_at_pixel()` to the hovered parent country (`subnational_by_parent`).
  - Pooled the faction leaderboard rows in `hud.gd` (eliminating `queue_free()` / `Label.new()` churn on every conquest/tick) and disabled `hud._process()` when the minimap is hidden.
  - Cached `_bubble_style` in `TooltipBubble` instead of allocating a `StyleBoxFlat` on every `_draw()`, and disabled `PentagonBadge._process()` when not transitioning hover scale.
  - Cached `faction_province_counts` and `faction_troop_counts` in `GameState` for $O(1)$ `get_mobilize_cost()`, replaced `Array.pop_front()` in BFS loops with an index cursor, replaced `sort_custom` with a linear $O(N)$ max-score scan in `ai_decision_rule.gd`, removed redundant `update_faction_incomes()` on conquest in `main.gd`, and disabled shadow casting on `AtmosphereGlow` and `Starfield`.
- **Eliminate Capture/Combat Stutters & Freezes** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [sound_manager.gd](file:///E:/Projects/idk-demo/new-game-project/utils/sound_manager.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [operations_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/operations_rule.gd)):
  - Pre-triangulated all country polygons once at startup (`country_polygons_triangles`) and rendered them via `RenderingServer.canvas_item_add_triangle_array()` in `Map2D._draw()`, `AttackRenderer`, and `Highlight2D`, eliminating ~214–420 ms of per-conquest CPU ear-clipping triangulation.
  - Merged Fog-of-War darkening into the primary country fill/border pass in `Map2D._draw()`, cutting polygon/polyline draw calls in half on map redraws.
  - Added bounding-box overlap filtering to `merge_polygon_list()` so isolated islands bypass Clipper `offset_polygon`/`merge_polygons` boolean operations during partial conquests and re-merges, and replaced `find_child("Map2D", ...)` in `operations_rule.gd` with direct scene reference lookup.
  - Added `AudioStreamWAV` caching, pre-generation at startup, and a pooled `AudioStreamPlayer` array with throttling in `SoundManager`, eliminating per-capture/attack GDScript PCM synthesis loops.
  - Added a 20-slot `Label3D` pool for `spawn_floating_text()` with startup glyph/emoji pre-warming (`🛡️`, `🏆`, `"Conquered!"`, digits) and coalesced `hud.update_leaderboard()` calls across simultaneous operations in `process_game_loop()`.
- **Split Static Map & Dynamic Overlay Viewports** ([map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd), [map_2d.tscn](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.tscn), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd)):
  - Moved `AttackRenderer_0..3` and `Highlight2D` out of the 8192×4096 4x MSAA `MapViewport` into a dedicated lightweight 4096×2048 transparent `OverlayViewport` (`msaa_2d = MSAA_DISABLED`), composited over the static base map inside `globe_shader`.
  - Kept `MapViewport` strictly on `SubViewport.UPDATE_ONCE` so the 3,300+ static country, FOW, subdivision, and capital draw calls are never re-rasterized during combat animations, flashes, hovers, or camera movement.
  - Throttled `OverlayViewport` redraws via `UPDATE_ONCE` at `UPDATE_FPS` and avoided calling `r.queue_redraw()` on `AttackRenderer` nodes when their target geometry has not changed.
  - Enabled backface culling in `is_country_visible_to_camera()` / `_refresh_state_caches()` across all zoom levels (including default zoom) using a single local-space dot product, and added a fast-path check for the last hovered country in `get_country_at_pixel()`.
  - Removed unused `h_center` texture fetch in `globe_shader`.
- **3D Globe Labels, Floating Text & Camera Smoothing** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [camera_controller.gd](file:///E:/Projects/idk-demo/new-game-project/utils/camera_controller.gd)):
  - Added camera-hemisphere visibility culling for the 201+ `Label3D` troop nodes and eliminated idle per-frame `_process_dirty_labels()` loops when the camera is stationary.
  - Guarded `spawn_floating_text()` to skip Fog-of-War shrouded or back-hemisphere regions.
  - Switched `camera_controller.gd` smoothing to frame-rate independent exponential damping (`1.0 - exp(-10.0 * delta)`).
- **HUD & AI Decision Pipeline Optimizations** ([main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [bottom_hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/bottom_hud.gd), [pentagon_badge.gd](file:///E:/Projects/idk-demo/new-game-project/ui/pentagon_badge.gd), [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd)):
  - Throttled cooldown HUD refreshes to `0.1s`, removed redundant unconditional `update_hud()` calls on mouse motion, and removed redundant `GameState.update_faction_incomes()` calls from `update_resources_hud()`.
  - Added state-signature diffing to `update_buildings_menu()` so the Construction Hub UI cards are not destroyed and recreated on every cooldown/hover update.
  - Cached flag textures in `PentagonBadge` and skipped redundant style overrides in `BottomHUD`.
  - Replaced per-province/per-neighbor BFS traversals in `ai_decision_rule.gd` with a single lazy multi-source BFS distance map per faction per AI tick.

## [2.0.0-alpha.18] - 2026-08-07

### Added
- **High-Performance Viewport & Combat Culling when Zoomed In**:
  - Implemented a dual-mode culling and cache optimization architecture for Map2D in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd):
    - **Fully Cached Base Map**: Reverted base country fills, borders, FOW, subdivisions, and capitals to draw fully on the 2D texture. This ensures that when the camera rotates, the GPU samples the pre-cached texture with zero redraw overhead, keeping camera dragging at 100+ FPS.
    - **Visibility-Driven Update Mode**: Added checks in `_process()` to detect if any active operations (combat arrows, outlines) or active flashes are visible to the camera. If all active operations are off-screen, the SubViewport update mode drops to `UPDATE_ONCE` (fully cached), preventing the 8K texture from redrawing every frame during off-screen battles.
    - **Pulsing & Arrow Culling**: When combat is visible and the SubViewport is redrawing, it culls all off-screen arrow shafts, heads, combat outlines, and active flashes, rendering only visible animations.
  - Implemented a lightweight math-only visibility check `is_country_visible_to_camera()` using 3D vector dot products (for backface and camera view angle checks) to determine visibility on the sphere without calling the expensive `Camera3D.unproject_position()`.
  - Removed all camera movement-based redraw loops in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) to eliminate all stutters and freezes during drag/zoom.

### Fixed
- **Label 3D Visibility Dot Product Check**:
  - Corrected the visibility dot product check in `_process_dirty_labels()` in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd): changed `world_normal.dot(cam_dir) < 0.25` to `world_normal.dot(cam_dir) > -0.25` so that labels facing the camera are correctly updated immediately rather than being kept dirty.

## [2.0.0-alpha.17] - 2026-07-13

### Added
- **Dedicated Buildings & Upgrades Hub**:
  - Replaced scattered regional upgrade buttons on the bottom action bar with a unified `🏗️ Buildings` slot button.
  - Implemented a floating glassmorphic **Regional Construction Hub** menu attached directly above the UI action bar.
  - Added multi-building cards displaying facility title, level status, bonus stats, color-coded resource costs, and construction buttons.
  - Added support for two new regional facility types:
    - **📡 Radar Station** (Costs $120, 30 Iron, 30 Oil): Boosts early warning surveillance and increases regional defense multiplier (+0.2 per level).
    - **📦 Logistics Supply Depot** (Costs $150, 40 Coal): Optimizes military logistics (-25% troop maintenance & +1 passive growth per level).
  - Integrated full network synchronization for new building types across singleplayer and multiplayer modes.
- **Fog of War & Radar Station Intelligence Mechanics**:
  - Implemented Standard Fog of War visibility masking across the 3D globe and UI panels:
    - Faction-owned territories and adjacent 1-hop border neighbors display exact troop numbers and building statuses.
    - Regions outside vision range display masked troop counts (`???`), shrouded label styling (`Color(0.4, 0.45, 0.55)`), and masked GDP/financial information (`Intel Needed`).
  - Integrated **📡 Radar Station** vision radius expansion:
    - Radar Station Lvl 1 expands intel range to **2 border hops**.
    - Radar Station Lvl 2 expands intel range to **3 border hops**.
  - Programmed immediate globe label updates upon Radar Station completion.
  - Implemented visual 2D Map Texture Fog Shroud rendering in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd): unrevealed countries outside vision range are covered by a semi-transparent darkening/desaturating shroud (`Color(0.05, 0.07, 0.12, 0.62)`), muting their colors and obscuring capital markers, while preserving map layout readability. Added intel mask to flat 2D troop labels to display `???` for unrevealed territories.

### Fixed
- **Input Isolation for Regional Construction Hub**:
  - Intercepted mouse wheel events on `BuildingsPanel` and its inner `ScrollContainer` in [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), marking scroll inputs as handled (`get_viewport().set_input_as_handled()`). This stops mouse wheel scrolling inside the Construction Hub from propagating to `_unhandled_input` and zooming the 3D globe camera underneath.
- **Vision & Neighbor Lookup Caching (Frame Drops & Freezes Elimination)**:
  - Identified that updating 201 country labels repeatedly executed `get_visible_countries()` per country, causing over 40,000 un-cached array/dictionary allocations and neighbor lookups per frame.
  - Implemented `vision_cache` and `compiled_neighbors_cache` in [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd) with automatic dirty invalidation on territory conquests and Radar Station construction.
  - Reduced vision calculation and neighbor resolution time from 40,000+ string operations down to $O(1)$ constant time dictionary lookups, completely eliminating frame drops and micro-stutters.
- **Eliminated CPU Clipper Polygon Merging on Conquests & Attacks**:
  - Identified that whenever a country was conquered or an attack started, `_recalculate_merged_faction_polys()` and `merge_polygon_list()` in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd) executed expensive CPU boolean polygon offsets (`Geometry2D.offset_polygon`) and unions (`Geometry2D.merge_polygons`) across hundreds of high-resolution 8K vertices, causing a **300ms - 800ms main-thread freeze**.
  - Replaced CPU polygon merging with direct polygon fill & border rendering (`draw_polygon` / `draw_polyline`) and direct target polygon passing for attack sweep renderers.
  - Reduced map redrawing time on province conquests down to **< 0.5 milliseconds**, eliminating all conquest lag and stutters.

## [2.0.0-alpha.16] - 2026-07-08

### Changed
- **Increased Maximum Zoom In**:
  - Decreased `min_zoom` limit from `1.6` to `1.15` in `utils/camera_controller.gd` to allow the camera to zoom in significantly closer to the 3D globe, facilitating detailed viewing of smaller territories.
- **Dynamic Rotation Speed Scaling**:
  - Implemented dynamic rotation speed scaling based on zoom level in `utils/camera_controller.gd`. When zoomed in close, the camera rotation speed is dynamically scaled down (up to 30% of normal speed) to prevent overshooting small territories, while maintaining full speed when zoomed out.
- **Enhanced Map Resolution and Sharpness**:
  - Doubled the 2D map viewport texture resolution from `4096x2048` to `8192x4096` in `scenes/map_2d.gd` and `scenes/map_2d.tscn`, providing 4x the pixel density for crisper country shapes and island boundaries when zooming in.
  - Enabled **4X MSAA (Multi-Sample Anti-Aliasing)** in `scenes/map_2d.gd` for the 2D map viewport to eliminate pixelated/jagged edges on vector polygon borders.
  - Scaled all line thicknesses, capital city markers, and font sizes dynamically using a `LINE_SCALE` multiplier to preserve the original visual proportions at the higher resolution.
  - Upgraded the globe material shader in `scenes/main.gd` to sample the viewport texture using anisotropic filtering (`filter_linear_mipmap_anisotropic`), keeping textures sharp at oblique viewing angles.

## [2.0.0-alpha.15] - 2026-07-08

### Added
- **2D Capital City Icon Markers**:
  - Replaced the simple `★` text glyph with a beautiful, glowing 2D golden star marker texture (`capital_marker.png`).
  - Added an automatic image processing pipeline in `scenes/map_2d.gd`: on startup, if the asset `capital_marker.jpg` is present but the transparent `capital_marker.png` does not exist, the game converts the image to RGBA8 format, keys out the dark background based on pixel brightness to make it transparent, and saves it as `capital_marker.png`.
  - Updated `_draw_capital_marker(...)` to load and draw this processed high-quality 2D icon overlay, falling back to the original text glyph if the asset is missing.
  - Adjusted the vertical spacing of the city name labels to center correctly below the new 2D icon markers on the map texture.

## [2.0.0-alpha.14] - 2026-07-07

### Added
- **Capital City Markers on Map**:
  - Created `assets/capital_cities.json` with accurate geographic coordinates (lon/lat) and city names for all 201 countries in the game.
  - Added `GameState.capital_cities` dictionary and `load_capital_cities()` function to load the JSON at startup.
  - Capital markers (gold `★` glyph + city name label with dark drop shadow) appear on hover over any country — drawn on the `highlight_node` layer so they are always crisp on top of the territory fill.
  - Added `show_all_capitals` boolean toggle on `map_2d.gd` (with setter that triggers a redraw). When on, all capitals are rendered on the base map texture at once (muted gold/grey for neutral, bright gold/white for owned territories).
  - Added a `★ Capitals` button (slot index 6) to the bottom HUD action bar that toggles `show_all_capitals` on/off, with the standard gold active-state highlight when enabled.
  - Extracted `_draw_capital_marker(canvas, geo, city_name, star_color, label_color, star_size, label_size)` helper function reused by both the hover and the all-capitals draw paths.
  - Capitals with no meaningful location (e.g. Antarctica, `"N/A"`) are always skipped.

## [2.0.0-alpha.13] - 2026-07-07

### Added
- **Interactive Minimap Navigation**:
  - Implemented click and drag functionality on the Tactical Minimap. Left-clicking or dragging on the minimap now smoothly rotates the 3D globe to center the camera on the corresponding geographic longitude and latitude.
  - Set `mouse_filter = Control.MOUSE_FILTER_STOP` on the minimap texture to block mouse interactions, ensuring clicks on the minimap do not select/attack territories or propagate to the 3D globe underneath.
  - Added a premium, custom-drawn glowing camera focus indicator (yellow inner & outer ring, center dot) overlay on the minimap that matches standard coordinate spaces, representing the real-time target/current camera center direction.

## [2.0.0-alpha.12] - 2026-07-06

### Changed
- **UI Reorganization — Bottom HUD & Top-Right Controls**:
  - Removed speed control buttons (⏸, 1×, 2×, 4×) and the duplicate Settings button from the bottom action bar.
  - Added speed buttons (⏸, 1×, 2×, 4×) to the top-right corner of the HUD, alongside the existing Settings button, visible only during gameplay.
  - Added a 🗺️ Map toggle slot to the bottom action bar (replacing the removed slots), joining Blitz, Borders, Fortify, Industry, and Mobilize.
  - Re-indexed bottom HUD slots: Blitz=0, Borders=1, Fortify=2, Industry=3, Mobilize=4, Map=5.
  - Minimap (Tactical Monitor) is now hidden by default; toggling the Map slot slides it in/out with a smooth cubic-ease tween animation from the bottom-right corner.
  - The Map slot button highlights gold when the minimap is open, matching the style of other active toggles.

## [2.0.0-alpha.11] - 2026-07-06


### Added
- **Sleek Bottom HUD Capsule and Central Flag Badge**:
  - Implemented a premium, capsule-shaped action bar anchored to the bottom-center of the screen.
  - Added 10 equal-width rectangular slots in the Action Bar containing game speed controls, blitzkrieg toggle, subdivision boundaries toggle, fortify/industrialize/mobilize regional actions, and simulation settings.
  - Added stylized, diagonal black accent panels on the far-left and far-right endpoints that visually anchor the HUD to the bottom corners of the screen.
  - Implemented the Central Flag Badge in the horizontal center of the Action Bar, overlapping the top edge and sitting higher than the action slots.
  - Designed the badge as a regular upward-pointing pentagon with a thick, prominent golden border and 3D metallic highlight shading.
  - Created a custom pentagonal UI mask using UV coordinate mapping to crop rectangular country flag assets cleanly into the pentagon shape.
  - Added a tactical fallback rendering mode for the badge using faction colors and the ISO3 country code text when flag assets are missing.
  - Implemented an interactive speech-bubble style tooltip with a downward-pointing pointer arrow that appears directly above the badge when hovered.
  - Linked all bottom HUD buttons and state mirrors dynamically to the existing gameplay, speed, upgrades, and settings systems.
  - Connected the new Main Action Button to programmatically emit the original ActionButton's press signal, restoring complete colonization, reinforcement, and war declaration functionalities.
  - Implemented a persistent country name tooltip that remains visible directly above the badge whenever a region is selected, even while selecting other target provinces.

## [2.0.0-alpha.10] - 2026-07-05

### Added
- **Partial Conquest and Dynamic Split Territories**:
  - Implemented dynamic country splitting when an attack fails to fully conquer a territory.
  - Calculated the partition ratio as the ratio of attacking force to the effective defender strength, stopping the frontline exactly where the attacker's forces were depleted.
  - Synchronized frontline animations with the calculated troop force ratio, causing the combat sweep to slow down and halt exactly at the final split line rather than animating across the entire country and snapping back.
  - Used Godot's built-in Clipper geometry utilities to divide target countries into a defender-controlled portion and a newly formed attacker-controlled dynamic territory.
  - Unified friendly split regions and target countries into a single geometry cache during attacks, completely dissolving the internal black border line (first conquest border) on the map when launching subsequent conquests into the same parent territory.
  - Implemented pixel-space polygon merging directly inside `_build_scaled_cache_for_country` prior to generating bounds and closed border loops. This welds adjacent dynamic split segments of a country into single continuous polygons during cache generation, completely eliminating internal borders for base map drawing, hover outlines, and selection highlights.
  - Increased the morphological pixel merge offset in `merge_polygon_list` from 0.5 to 2.0 pixels to robustly bridge and dissolve any sub-pixel simplification gaps that accumulate between adjacent dynamic split regions of the same country.
  - Dynamically generated names for partially conquered territories using the grammatical adjective of the attacking faction's starting/home country (e.g., Turkey -> "Turkish Syria"), preventing duplicate split regions (like "Syrian Iraq" and "Turkish Iraq") when attacking from previously conquered provinces.
  - Modified the adjacency logic in `state/game_rules.gd` to dynamically manage split countries, enabling them to inherit parent neighbors, share borders with each other, and support full combat, pathfinding, and AI interaction.
  - Implemented dynamic re-merging of split child territories back into the parent country when a faction successfully completes the conquest of the remaining territory, cleaning up obsolete nodes and labels automatically.
  - Added dynamic 3D globe label spawning and deletion in `scenes/main.gd` to mirror geometry splits and merges in real-time.

## [2.0.0-alpha.9] - 2026-07-05

### Added
- **Fluid Frontline and Dynamic Border Conquest**:
  - Implemented dynamic polygon splitting in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd) for countries under active attack.
  - Replaced the static, instant territory color changes with a fluid frontline sweeping across the country's geometry during the invasion phase.
  - Implemented a custom 2D CanvasItem shader to partition country geometries into attacker, defender, and pulsing gold-to-orange-red frontline zones on the GPU in real-time.
  - Eliminated CPU-bound geometry intersection bottlenecks (`Geometry2D.intersect_polygons`) during the animation loop, reducing CPU frame overhead to absolute zero and unlocking locked 60+ FPS during multi-front attacks.
  - Cached static attack direction vectors and vertex projection bounds (`_cached_dir`, `_cached_min_proj`, `_cached_max_proj`) directly on the operation dictionary on the first frame of the attack. On subsequent frames, values are retrieved in O(1) dictionary lookups, completely eliminating the loop over country vertices on the main thread and preventing stutters.
  - Allocated a pool of helper render nodes equipped with the shader material to independently draw up to 4 concurrent active battles.
  - Implemented a static base-map rendering cache for faction territory polygons, checked via country ownership hashing. Polygons are only merged and rebuilt when a country changes hands or starts/finishes being under attack, completely bypassing Clipper merge/offset operations in frame updates.
  - Implemented dynamic SubViewport update throttling by setting `render_target_update_mode` to `UPDATE_ONCE` for static changes (hovers, selections) and `UPDATE_ALWAYS` only during active operations or flashing animations. This reduces idle CPU/GPU rendering overhead to absolutely 0%.
  - Integrated the campaign arrowheads to point directly at the advancing frontline, moving in perfect synchronization.
  - Implemented dynamic faction border merging by grouping and combining adjacent country polygons owned by the same active faction inside map_2d.gd, utilizing a 0.5-pixel morphological grow-and-shrink offset to bridge sub-pixel simplification gaps, completely removing internal/conquered borders while preserving individual neutral country boundaries.

## [2.0.0-alpha.8] - 2026-07-05

### Removed
- **Historical starting scenarios**:
  - Removed "World War II (1942)", "Cold War (1962)", and "Cold War (1985)" scenarios from [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) and [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd).
  - Cleaned up the campaign selection menu and the scenario options row in the multiplayer lobby UI ([multiplayer_lobby_ui.gd](file:///E:/Projects/idk-demo/new-game-project/ui/multiplayer_lobby_ui.gd)) to start the Standard Campaign immediately without prompt.
  - Removed WWII and Cold War campaign achievements and save metadata mappings from [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd).

## [2.0.0-alpha.7] - 2026-07-05

### Added
- **Procedural 3D Beveled Borders (Sharp & Clean Faction Colors)**:
  - Removed wide, muddy 2D soft shadow layers from [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd) to prevent dark, dirty margin overlaps that compromised small countries' visual clarity.
  - Rendered a single crisp, thin border crease of width `1.5` at `0.75` alpha, leaving the rest of the land colors completely clean, bright, and vibrant.
  - Adjusted the height sampling step size `eps` to `3.0` pixels inside the Globe shader in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd). This allows the shader to act as a smooth box-filter, procedurally generating a clean, smooth 3-pixel-wide 3D bevel directly from the thin crease on the color texture without requiring any pre-drawn shadows.
  - Enabled antialiasing (`antialiased = true`) on all `draw_polyline` calls (including borders, highlights, subdivisions, and march shafts) to dramatically improve quality, removing jagged edges and pixelation on close-up views.
  - Reduced the polyline simplification epsilon to `0.15` pixels in `simplify_polyline()` calls inside `scale_polygons()` to retain fine details of organic country boundaries.
  - Added normal mapping (bump mapping) inside the Globe fragment shader in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd). The shader calculates height gradients in real-time by sampling neighboring pixels on the map texture, detecting the darkness of the border shadows.
  - Implemented continuous coastal height smoothing by replacing the hard ocean threshold with a smooth `ocean_mask` factor based on `smoothstep(0.012, 0.024, dist_to_ocean)`.
  - Implemented a gradient magnitude clamp (`grad_len > 0.25`) to limit normal perturbation, completely preventing jagged spikes, needles, and aliasing artifacts on sharp UI elements, text, and selection outlines.
  - Developed a mathematically normalized height calculation function `get_height()` inside the shader that scales the luminance of the pixel relative to the base color of the faction. This ensures that the 3D relief bulge is perfectly uniform for all factions (including Neutral) and handles dynamic flashes/highlights seamlessly.
  - Perturbed both the view-space normal (for specular highlights/built-in PBR shading) and world-space normal (for the custom day/night transition lighting) of the 3D sphere.
  - Set the material's `ROUGHNESS` to `0.45` (softened from `0.35`) and `METALLIC` to `0.08` to create a glossy, high-quality relief finish while softening specular highlights over normal map transitions.

## [2.0.0-alpha.6] - 2026-07-05

### Optimized
- **Single-Pass Dynamic Map Rendering and Coordinate Caching**:
  - Refactored operation highlights drawing in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/map_2d.gd#L503) from multiple separate lookup loops into a single-pass iteration over active operations.
  - Implemented automatic caching of static path coordinates (`_cached_path_pixels`), segment lengths (`_cached_segment_lengths`), and total path lengths (`_cached_total_length`) directly on the operation source dictionaries upon first lookup.
  - Optimized path interpolation via `interpolate_path_pixels_cached()` using the cached segment metrics, eliminating redundant vector distance calculations and coordinate scaling calculations on every frame.
  - Cached force label string conversions and string metric calculations (`_cached_force_string` and `_cached_force_string_size`) to avoid repeated text-shaping lookups inside the draw loop.
  - Collected conflict countries and campaign arrows into structured draw lists during the single-pass iteration, deferring actual canvas draws to maintain correct layering/Z-ordering (draw fills first, then outlines, then lines, then arrows, and text on top).
- **SVG Map Polygon Simplification**:
  - Implemented Ramer-Douglas-Peucker simplification using `Geometry2D.simplify_polyline` with an epsilon of `1.0` pixel for both countries and subnational subdivisions in `scale_polygons()`.
  - Dramatically reduced the vertex count of complex border polygons (e.g. Russia, Canada, USA, Greece) by 4x to 10x with zero visible degradation on the 3D globe.
  - Substantially accelerated the CPU triangulation of filled polygons and thick border line generation inside `draw_polygon` and `draw_polyline` calls.
- **Batch Campaign Arrow Shaft Rendering**:
  - Replaced the loop containing multiple sequential `draw_line()` calls for drawing partial campaign arrow paths with a single `draw_polyline()` call of compiled points, reducing rendering command submission overhead.
- **SubViewport Dynamic Highlight Redraw Throttling**:
  - Implemented an animation framerate throttle at 20 FPS (`UPDATE_FPS`) inside `map_2d.gd`'s `_process()` to limit the SubViewport redrawing frequency during continuous march and border-pulsing animations.
  - Avoids high-frequency GPU mipmap chain generation calls for the 4096x2048 world map texture, significantly reducing CPU/GPU overhead and pipeline stalls.
  - Removed redundant every-frame `queue_redraw()` call from `process_game_loop` in `main.gd` to let the map handle redraw timing internally.
  - Retained immediate full-framerate responsiveness for discrete user actions like country selections and mouse hover outlines.
- **Reactive 3D Country Labels Visibility Culling**:
  - Implemented visibility culling for 3D `Label3D` country troop labels in `main.gd` using a fast 3D vector dot product: `world_normal.dot(cam_dir) < 0.25`.
  - Deferred updating label text and modulate parameters for labels located on the back-side of the rotating 3D globe until they rotate into view, completely resolving the periodic main thread stutters that occurred during every 1-second growth tick (which otherwise rebuilt 200+ text meshes in a single frame).
  - Optimized property changes by checking if `text` or `modulate` values actually changed before writing them to the label properties.
- **Node Reference Caching**:
  - Cached references to the atmospheric glow mesh, starfield background mesh, and viewport camera at startup in `main.gd`, eliminating expensive string-based scene tree lookups (`get_node_or_null()`, `has_node()`) inside the every-frame `_process()` loop.

## [2.0.0-alpha.5] - 2026-07-05

### Refactored
- **Pipeline Factory Architecture for Game State and Rules**:
  - Restructured rules and game mechanics from a monolithic [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd) file into modular subclasses under a new nested directory [state/rules/](file:///E:/Projects/idk-demo/new-game-project/state/rules/).
  - Created [base_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/base_rule.gd) defining the common interface for all pipeline rules.
  - Created [rule_data_context.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/rule_data_context.gd) to act as a secure boundary for rule state access, requiring rules to explicitly declare data dependencies (`countries`, `cooldowns`, `entrenched`, `stockpiles`, etc.) and restricting mutable state changes via a transaction-safe mutation API.
  - Created [pipeline.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/pipeline.gd) to manage the list of active rules and sequentially execute them in a single unified tick loop.
  - Split all core mechanics into dedicated rule classes:
    - [cooldown_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/cooldown_rule.gd): Decays active country action cooldowns.
    - [entrenchment_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/entrenchment_rule.gd): Decays active country combat entrenchment states.
    - [operations_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/operations_rule.gd): Validates, Snakifies, and Resolves overtime march operations and combat resolution.
    - [economy_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/economy_rule.gd): Runs money/resource ticks, calculates troop/state maintenance costs, and handles random desertion math when in deficit.
    - [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd): Evaluates tactical decisions, upgrade triggers, and Joint vs. Single attacks for AI factions.
  - Updated [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd) to act as a backwards-compatible Facade/API wrapper, forwarding all property accesses and function calls to the new pipeline rules.
  - Optimized rules execution performance via a **Single-Pass State Scanner** implemented in [rule_data_context.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/rule_data_context.gd). It scans the 201-country list once per frame update to cache province/troop counts and filters tactical candidate countries, allowing both [economy_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/economy_rule.gd) and [ai_decision_rule.gd](file:///E:/Projects/idk-demo/new-game-project/state/rules/ai_decision_rule.gd) to run in $O(1)$ lookup time instead of repeating expensive full-dataset scans.

## [2.0.0-alpha.4] - 2026-07-03

### Fixed
- **Multiplayer & Singleplayer starting-country selection broken** ([multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd)):
  - `server_request_starting_claim` was annotated with `call_local` but used `multiplayer.get_remote_sender_id()` to look up the claiming player. When the host (server) fires an RPC on itself, `get_remote_sender_id()` returns `0`, which was never present in the `players` dict — causing the host's own claim to be silently rejected. Added a fallback: if `peer_id == 0`, use `multiplayer.get_unique_id()` (peer 1 for the server).
  - `client_receive_sync`, `client_visualize_starting_claim`, and `client_transition_to_play` were marked `@rpc("authority", "reliable")` without `call_local`. This meant the host's own map, HUD, and transition visuals never updated when those RPCs were broadcast, so the host always stayed visually stuck in the neutral/selection state. Changed all three to `@rpc("authority", "call_local", "reliable")` so the host's local handlers fire alongside the remote clients'.
- **Hardcoded 'player' faction issues & broken economic actions in Multiplayer** ([multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd), [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd), [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd), [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd), [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd)):
  - Fixed client's selected faction lobby sync by making `client_receive_lobby_state` run locally (`call_local`). Without this, the host's local faction stayed stuck on `"player"` (Blue) regardless of selection.
  - Replaced hardcoded `"player"` faction strings in `game_rules.gd` (difficulty attack/defense biases, Blitzkrieg checks, economy logs) and `hud.gd` (Combined Forces view, Upgrade panel validation, resource panel updates, button clicked handlers) with `MultiplayerManager.is_faction_human(...)` or `MultiplayerManager.local_faction`. This ensures difficulty, bonuses, and UI update correctly for any human player faction.
  - Implemented client-to-server RPC synchronization for economic upgrades via a new `server_request_economic_action` RPC in `multiplayer_manager.gd` and routed HUD buttons to it when multiplayer is active, resolving authoritative state desyncs for client builds.
  - Renamed "Player (Blue)" in the multiplayer lobby UI dropdown to "Blue" to clear up user confusion regarding which faction is the player.
- **Multiplayer attack starting visualization crash** ([multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd)):
  - Fixed a crash in `client_visualize_operation_started` (throwing `Invalid access to property or key 'code' on a base object of type 'String'`) when colonizing or attacking. `server_request_action` was passing the client's raw input `sources` (an Array of Strings) instead of the server-validated, dictionary-populated `op["sources"]` (an Array of Dictionaries) when calling `broadcast_operation_started`.


## [2.0.0-alpha.3] - 2026-07-03


### Added
- **High-Level Networked Multiplayer**:
  - Implemented LAN/IP-based networked multiplayer using Godot 4's built-in `MultiplayerAPI` and `ENetMultiplayerPeer`.
  - Added a dedicated [MultiplayerManager](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd) autoload to coordinate server-client connections, message routing, and state replication.
  - Implemented client action requests via RPCs: when clients click to attack/reinforce, they send requests to the server, which validates and executes them authoritatively.
  - Set up full authoritative state synchronization (`countries` owner/troops/structures, `faction_stockpiles`, `faction_incomes`, `cooldowns`, `entrenched_countries`, and `active_operations`) broadcasted from host to all clients on game updates and periodic growth ticks.
  - Synchronized all audio-visual combat feedback (beep tones, capture sounds, floating text indicators, pulsing conflict borders) via server-driven RPCs.
- **Dynamic Factions & AI Handover**:
  - Generalized hardcoded `"player"` faction checks inside [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) to `MultiplayerManager.local_faction`. This lets players claim any of the four competing factions: Player (Blue), Red Alliance, Green Republic, or Yellow Empire.
  - Programmed AI handover: any faction claimed by a connected human player has its AI loops (economic and tactical combat) automatically disabled, while unclaimed factions are driven by the server's AI.
- **Dynamic Faction Renaming (Standard & Historical)**:
  - Dynamically renames factions in the Standard Campaign to match their claimed/assigned starting countries (e.g. "Russian Federation", "Republic of Romania", "United States of America") for both players and AI.
  - Added historical coalition renaming inside historical scenario setups (e.g. "NATO / Allies", "Warsaw Pact", "Soviet Union", "Axis Powers", etc.).
  - Synchronizes dynamic faction names over the network from host to clients inside `broadcast_game_state`'s `sync_data`.
  - Added formal full country names for "RUS" (Russian Federation) and "ROU" (Republic of Romania) in `COUNTRY_NAMES` in [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd).
- **Multiplayer Lobby UI**:
  - Created a programmatic [MultiplayerLobbyUI](file:///E:/Projects/idk-demo/new-game-project/ui/multiplayer_lobby_ui.gd) overlay with Host/Join options, player list tracking, faction dropdowns, and ready state indicators.
  - Added a "Host / Join Multiplayer" option to the campaign selection menu.
  - Provided campaign scenario selectors (Standard, Cold War 1962, Cold War 1985, WW2) in the lobby (controlled by the Host).
- **Interactive Multiplayer Starting Country Selection**:
  - Implemented interactive, click-to-choose starting country selection for all connected human players in multiplayer standard campaigns.
  - Added RPC routing (`server_request_starting_claim`, `client_visualize_starting_claim`, and `client_transition_to_play`) inside [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd) to coordinate starting claims.
  - The server tracks human claims, broadcasts claim status beeps/animations to all players, dynamically renames their factions, and launches the play loop once all connected players have claimed their regions.

### Fixed
- **Root Directory Cleanup**:
  - Deleted the outdated duplicate [map_2d.tscn](file:///E:/Projects/idk-demo/new-game-project/map_2d.tscn) file in the project root. This resolves the dependency loading error where Godot scanned the old scene and complained about a missing `res://map_2d.gd`.
- **Lobby Screen Alignment and Transition**:
  - Set [MultiplayerLobbyUI](file:///E:/Projects/idk-demo/new-game-project/ui/multiplayer_lobby_ui.gd)'s layout preset to fill the parent screen (`PRESET_FULL_RECT`), centering the inner panel layout perfectly on the screen instead of clipping in the top-left corner.
  - Linked transition logic to hide the Main Menu panel when displaying the multiplayer screen, and show the Main Menu again when closing the lobby or disconnecting from a server.
- **Starting Faction Claim Fix**:
  - Rewrote the starting country spawning algorithm in [main.gd](file:///E:/Projects/idk-demo/new-game-project/scenes/main.gd) to exclude the player's selected faction (or any faction claimed by human players in multiplayer) from random AI spawning. This resolves duplicate faction ownership and game breaks when choosing a starting faction other than the default Blue one.
  - Changed `GameState.FACTIONS` from a `const` dictionary to a `var` to support dynamic runtime renaming, and wired name resets to defaults in `clear_game_state()` in [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd).
- **Host RPC Execution & Visualization Sync**:
  - Implemented sender peer ID remapping (mapping `0` to the host's unique ID `1`) in all server request RPCs in [multiplayer_manager.gd](file:///E:/Projects/idk-demo/new-game-project/state/multiplayer_manager.gd) (`server_request_register`, `server_request_faction`, `server_request_ready`, `server_request_action`, and `server_request_starting_claim`). This resolves silent early-returns when the host makes local network requests (like ready toggle, changing faction, starting claims, or attacking).
  - Added `"call_local"` annotation to client play transitions and visualization RPCs (`client_visualize_operation_started`, `client_visualize_combat_event`, `client_visualize_operation_canceled`, `client_visualize_economic_action`, and `client_transition_to_play`). This resolves the screen freeze where the host was stuck in starting selection, and enables combat sound effects, capture animations, and floating damage texts on the host's device.
- **Removed Faction/Color AI Biases**:
  - Removed all hardcoded color-specific AI behavior biases (such as `"ai_red"` being aggressive, and `"ai_yellow"` being defensive/reinforcement-heavy) from [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd). This unifies the decision-making logic, ensuring all computer-controlled factions play with a symmetrical, consistent AI model. This also aligns with the dynamic country renaming feature, as hardcoded behavior roles no longer make sense when factions take on names of different starting countries.

## [2.0.0-alpha.2] - 2026-07-02

### Added
- **Troop & State Maintenance Costs**:
  - Implemented continuous troop maintenance and state maintenance costs to prevent infinite troop accumulation and balance the economy.
  - Set the maintenance check/deduction interval to **every 1.0 second** (instead of 5.0 seconds) to provide real-time economic ticks.
  - Set the troop maintenance rate to **$0.05 per troop per second**.
  - Set the state maintenance rate to **$1.00 per province every 5 seconds** (equivalent to **$0.20 per province per second**).
  - Deducted total troop and state maintenance costs from each faction's treasury balance during the periodic 1-second ticks in [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_rules.gd).
- **Troop Desertion Mechanic**:
  - Implemented a strategic penalty where factions with negative treasury balances have their money capped at $0 and experience troop desertion.
  - Troops desert at a rate of **1 troop per $0.10 of deficit** on each growth tick, selected randomly from eligible provinces (preserving at least 1 troop per province).
  - Integrates visual updates to the 3D globe troop labels immediately when desertions occur.
- **HUD Net Income Refresh & Dual Maintenance Display**:
  - Updated `update_faction_incomes` in [game_state.gd](file:///E:/Projects/idk-demo/new-game-project/state/game_state.gd) to calculate net money income per second: `(gross province income * coal bonus) - troop maintenance - state maintenance`.
  - Modified the HUD resource tracker in [hud.gd](file:///E:/Projects/idk-demo/new-game-project/ui/hud.gd) to refresh faction incomes before rendering, guaranteeing accurate real-time net treasury flow (+/- per second) is always displayed.
  - Added dedicated **Troop Maint** and **State Maint** labels to the **Regional Profile** panel (and Combined Forces View) to show the breakdown of per-second costs of the selected region's forces and territory administration (e.g. `Troop Maint: -$0.50/s` and `State Maint: -$0.20/s`).

### Changed
- **Modular Directory Reorganization**:
  - Migrated game scripts and scenes from the project root into logical subdirectory modules:
    * `scenes/`: Contains `main.tscn`, `main.gd`, `map_2d.tscn`, and `map_2d.gd`.
    * `state/`: Contains `game_state.gd` and `game_rules.gd`.
    * `ui/`: Contains `hud.gd` and `settings_panel.gd`.
    * `utils/`: Contains `sound_manager.gd` and `camera_controller.gd`.
  - Updated `project.godot` autoload settings (`GameState`, `GameRules`, `SoundManager`) and the primary startup scene path to point to the new modular locations.
  - Corrected `ext_resource` linkages inside `main.tscn` and `map_2d.tscn` to load files cleanly from their new module folders.
  - Removed outdated script UIDs from `map_2d.tscn` to avoid stale caching of old paths.

## [2.0.0-alpha.1] - Game Plan II (Subnational Regions & 1985 Campaign)

### Added
- **Cold War (1985) Campaign Scenario**:
  - Implemented a new historical WW3/Cold War starting scenario set in the year 1985 as the first available campaign selection in the menu.
  - Divided countries into NATO/Allies (Player Faction), Warsaw Pact/Soviet Bloc (Red Alliance), Socialist Powers (Green Republic), and Non-Aligned/Neutrals (Yellow Empire) with historically appropriate starting troop counts.
  - Linked the 1985 campaign resolution to the "NATO Triumph" achievement.
- **Subnational Regions Sourcing, Sizing & Extraction**:
  - Sourced and downloaded a high-resolution, equirectangular world administrative subdivisions SVG.
  - Developed [parse_svg_v2.js](file:///E:/Projects/idk-demo/new-game-project/parse_svg_v2.js) featuring a robust SVG path tokenizer with cubic Bezier interpolation (`C`/`c`/`S`/`s` support), region centroid precalculations, 2-to-3 letter ISO mappings, and border-outline filtering.
  - Whitelisted only the 201 countries from the original game, filtering out 117 minor island territories and microstates.
  - Implemented area threshold filtering: automatically discards any sub-regions smaller than `0.2` square degrees (filtering out city-enclaves, small municipalities, and minor islands), while always preserving the largest region/mainland per country.
  - Generated the final subnational database [world_regions_subnational.json](file:///E:/Projects/idk-demo/new-game-project/assets/world_regions_subnational.json) containing 2,161 major administrative regions.
- **High-Resolution Globe Map Scaling**:
  - Expanded the SubViewport flat map rendering texture dimensions in [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/map_2d.gd) from `2048`x`1024` to `4096`x`2048` to allow ultra-sharp region border rendering when zooming in on the 3D globe.
  - Adjusted the polygon offset cleaning fallback to `0.1` pixels to prevent triangulation warnings at the higher map resolution.
- **GUI Region Borders Toggle & Hover Highlights**:
  - Created a CheckButton `🌐 Region Borders` inside the BottomBar HUD panel in [hud.gd](file:///E:/Projects/idk-demo/new-game-project/hud.gd), allowing players to show/hide subnational boundaries dynamically.
  - Programmed subnational outlines and highlights scaling inside [map_2d.gd](file:///E:/Projects/idk-demo/new-game-project/map_2d.gd), drawing faint regional outlines on the globe only when toggled ON.
  - Added subnational hover hit detection and white hover overlays. Updates the top HUD bar and regional profile panel to display the subnational region name (e.g. "California (USA)") when hovering in region borders view.
- **Resource & Money Economy System**:
  - Introduced four new faction-wide variables: **Money (Budget)**, **Coal**, **Iron**, and **Oil** to `game_state.gd`.
  - Configured starting Money balance equal to **0** for all active factions.
  - **Eliminated passive troop growth** entirely from the gameplay loop. Factions must actively recruit/mobilize forces.
  - **Passive Money Generation**: Money grows passively at a rate of **+5 money per province every 5 seconds**. Cleaned up tick execution (nested timers removed) so it occurs exactly on the 5-second interval loop, and scaled daily Coal, Iron, and Oil incomes by `5.0` to match the 5-second interval.
  - Linked Coal status to Money generation (surplus Coal gives `+25%` Money bonus, deficit halves output).
  - Integrated resource stockpiles and country-level upgrades directly into the JSON save/load system.
  - **AI Coordinated Joint Attacks & Economy**: Programmed AI factions to evaluate and execute coordinated **Joint Attacks** (multi-source attacks) to break through heavily-defended border provinces. They also manage upgrades asynchronously, building fortifications on border fronts and industrializing interior safe regions.
- **Top Resources Bar & Regional Upgrade UI**:
  - Implemented a resources bar at the top of the HUD displaying Treasury, Iron, Coal, and Oil balances along with net per-second incomes in real-time.
  - Linked the **GDP** label on the Country Profile panel to the active faction's Money balance. It starts at **$0** and grows dynamically based on the faction's passive income.
  - **HUD Selection Lock**: When a single country is selected, the main profile panel is locked to it and does not update/flicker when the mouse hovers over other countries.
  - **Combined Forces View**: When multiple regions are selected (via Shift-click) for a coordinated Joint Attack, the main profile panel automatically updates to a `"Combined Forces"` state, displaying the combined total troop count, sum of population, and the player faction's Treasury budget (under GDP).
  - **Target Info Panel**: Created a secondary warning-red styled panel (`TargetInfoPanel`) at the top-left (with a vertical offset of `450` to prevent overlapping with the main profile panel) that dynamically displays the pending target country's stats (Name, Owner, Forces, GDP/Money) only when the player selects an enemy or neutral country to prepare an attack or reinforcement.
  - Expanded the regional profile panel in [hud.gd](file:///E:/Projects/idk-demo/new-game-project/hud.gd) with a **"REGIONAL ACTIONS"** actions list containing three upgrade buttons:
    1. **Fortify** (Costs $150, 50 Iron): Increases the country's defense multiplier by `+0.5` per level (max 4 levels, up to `+2.0` bonus). Factorized into combat resolution math.
    2. **Industrialize** (Costs $200, 50 Coal, 50 Iron): Increases all resource production rates in that country by `+50%` per level.
    3. **Mobilize** (Costs dynamic Money): Instantly recruits `+10` troops to the selected region.
  - **Dynamic Mobilization Cost**: The cost of mobilization starts at **50 Money** for 10 troops and increases dynamically as you expand:
    * Grows by **+5 Money for every province conquered** (currently owned provinces - 1).
    * Grows by **+5 Money if the faction's total army size is over 500**.
  - Programmed dynamic button state updates: upgrades are shown only for player-owned regions and automatically gray out if the player cannot afford their resource costs.
- **Floating Text Economy Notifications**:
  - Implemented rising visual text animations that float directly over the 3D globe coordinates of the target country whenever a region is upgraded or mobilized.
  - Displays `+10 Troops` (in the owner's faction color), `🛡️ Fortified Lvl X` (in light blue), or `🏭 Factory Built` (in orange/gold) for both the player and competing AI actions.

## [1.0.0] - Release Version (Save/Load Campaign System)

### Added
- **Multi-Slot Save/Load System**:
  - Implemented 5 local save game slots stored persistently under the standard `user://saves/` filesystem partition using structured JSON serialization.
  - Keeps track of all region ownerships, troop strengths, active cooldown states, timers, and Settings configs.
- **Cinematic Campaign Metadata**:
  - Saves file metadata including the system date and time, the active historical scenario (Standard, WWII, Cold War), the number of player-conquered regions, and the total player troop count.
  - Programmed a Slots Dialog listing all metadata dynamically next to slot actions, complete with "Empty Slot" detection.
- **Save/Load Slot Manager Dialog**:
  - Created a programmatic slots dialog container overlay, featuring detailed panels for slot actions ("Save", "Load", "Delete"), complete with visual overlays and dark backdrop fade.
- **Pause Menu Options Integration**:
  - Expanded the in-game Settings Panel to serve as a comprehensive Pause Menu. When a campaign is in progress, the panel dynamically reveals "Save Campaign", "Load Campaign", and "Quit to Main Menu" buttons.
- **Main Menu Load Entry**:
  - Added a dedicated "Load Campaign" button directly to the VBox list in the Main Menu, enabling immediate resumption of any of the 5 saved campaigns.
- **Cinematic Rotating Main Menu Globe Backdrop**:
  - Activated Y-axis planet rotation (0.04 rad/sec) when on the main menu, dynamically showing the atmospheric glow, night-side boundary, and twinkling glowing city lights clusters.
  - Reduced Main Menu background ColorRect opacity to 45% to reveal the rotating globe majestically behind the menu buttons.
  - Added smooth cubic-ease camera/globe resets (1.5s duration) when launching a campaign (standard or historical) to dynamically align the prime meridian (GMT 0) facing the player for starting region selection.
- **Upgraded Settings Panel Options**:
  - Integrated a programmatic **Window Mode** toggle supporting Windowed, Borderless Windowed, and Fullscreen modes.
  - Added a **Resolution Selector** featuring standard resolution options (1280x720, 1600x900, 1920x1080, 2560x1440), dynamically disabled when in Fullscreen/Borderless modes.
  - Saved and restored window modes and resolution preferences automatically on startup using the local config settings.
- **Persistent Achievements System**:
  - Implemented 8 distinct milestone-based achievements (First Conquest, Rising Power, Continental Power, Lightning Strike, Entrenched Fortress, Allied Victory, NATO Triumph, World Conqueror).
  - Saved unlocks persistently using a local file (`user://achievements.cfg`).
  - Added an "Achievements" button to the Main Menu displaying a custom, glassmorphic achievement viewer (listing unlocked and locked achievements with checkmarks/trophies and description details).
  - Spawns a gold-bordered glassmorphic achievement toast notification that slides down from the top with custom victory synth chimes.
- **Glassmorphic Credits Screen**:
  - Added a "Credits" button to the Main Menu.
  - Clicking shows a dedicated credits list detailing development teams, game engines, physics library, and special thanks.

### Fixed
- **Pause Menu Overlay Cluttering**:
  - Resolved UI overlapping issues by hiding the Pause/Settings Panel when opening the Save/Load Slots dialog.
  - Programmed the Cancel/Close actions on the Slots dialog to automatically reopen the Pause Menu if triggered in-game, maintaining a clean UI flow.
- **Achievement Toast Adjustments**:
  - Replaced raw position setting with explicit Control anchors and offsets (anchored top-center, offset width 340, offsets relative to center). This guarantees the achievement toast slides down perfectly centered and is fully visible under all window dimensions.
  - Increased screen duration (stay-on-screen interval) from 3 seconds to 6 seconds so players have ample time to read the achievement name and descriptions.

## [0.5.0] - Visual & UX Improvements (Starfield, Atmospheric Glow, Night Shader, Minimap, Conflict Borders, Optimizations)

### Added
- **Atmospheric Fresnel Glow**:
  - Implemented a translucent atmospheric glow surrounding the 3D globe using a custom fresnel shader. The glow intensity dynamically scales with the directional light angle (brighter on the day side, fainter/cooler on the night side).
- **Infinite Starfield Background**:
  - Added a procedural starfield shader on a large skybox sphere. The starfield features twinkling multi-colored stars (warm oranges and cool blues) and stays locked to the camera position to maintain a sense of infinite distance.
- **Night-Side Globe Shader & Glowing City Lights**:
  - Replaced the StandardMaterial3D on the globe with a custom spatial shader that transitions smoothly from day to night based on the DirectionalLight3D orientation.
  - Landmasses on the night-side display procedurally generated glowing golden city light clusters with a subtle twinkle effect, visible only in the dark.
- **Minimap (2D Flat Tactical Monitor)**:
  - Added a real-time flat minimap overlay on the bottom-right corner of the HUD utilizing the MapViewport texture. The minimap features a glassmorphic frame titled "TACTICAL MONITOR" and visualizes global control and troop movements in real-time.
- **Animated Conflict Borders**:
  - Programmed pulsing, faction-colored borders for countries involved in active attacks or reinforcements. The border colors match the attacking faction and pulse dynamically using a sine wave function to highlight active warzones.
- **Performance Optimizations (High FPS)**:
  - Bypassed expensive procedural noise calculations in the globe shader for fragments on the day-side (which covers at least half the globe), resulting in substantial GPU gains.
  - Reverted hover-triggered map redraws. The base `Map2D` viewport texture is now kept completely static and only redraws when country ownership shifts (combat conquest resolution), ensuring fluid 60+ FPS performance during mouse movement.

### Fixed
- **Float-to-Int Formatting Crash on Conquest**:
  - Fixed a GDScript runtime crash that froze the game tick loop and locked active operation arrows on screen when a territory was conquered. The crash occurred because `ceil()` operations returned floats for the conquered country's remaining troops, which then failed formatting against strict `%d` integer specifiers in the HUD's leaderboard and profile panels. Both code paths (instant and overtime) now cast remaining army strength to `int`, and the HUD has built-in `int()` safeguards.
- **Staged Operation Reinforcement Interruption Hang**:
  - Resolved a logical lockup where a staged multi-source joint attack (such as a Germany/Luxembourg joint assault on Belgium) would freeze indefinitely and lock visual campaign arrows if one of the indirect reinforcement paths was interrupted by an enemy conquest. Canceled/interrupted reinforcement operations now dynamically notify their target staging attacks, removing themselves from the wait list and allowing the direct assault to proceed without the cut-off forces.

## [0.4.0] - Map & Data (Adjacency, Island Connections, Scenarios, Flavor Panel)

### Added
- **Precalculated Adjacency Database**:
  - Implemented `generate_adjacency.js` Node.js script that parses the SVG coordinates to find countries with touching/overlapping borders (threshold < 0.15 degrees) and writes them to a static JSON database `world_adjacency.json`.
  - Updated `GameRules` to load `world_adjacency.json` directly at startup, reducing neighbor cache initialization time from 367ms to 1ms.
- **Island Chains & Naval Connections**:
  - Incorporated explicit symmetrical naval routes in the adjacency database for island nations (such as UK, Japan, Philippines, Indonesia, Australia, Madagascar, Cuba, Cyprus, Iceland) to ensure full global connectivity and playability.
- **Country Flavor Panel**:
  - Generated realistic, deterministic population and GDP data for all 201 countries at load time in `GameState`.
  - Created a glassmorphic Country Info Panel in the bottom-left/top-left HUD that reveals the hovered or selected country's name, owner (with faction-themed color), active forces, population, and GDP.
- **Historical Starting Scenarios**:
  - Added a select campaign overlay in the main menu to choose between "Standard Campaign", "World War II (1942)", and "Cold War (1962)".
  - Built pre-allocated starting scenario mappings for WW2 and the Cold War with historically themed alliances and troop counts, jumping directly into active gameplay.

## [0.3.8] - Coordinated Attack Bugfix & AI Balance Adjustments

### Added
- **Reinforcement Troop Capacity Limit (200 Cap)**: Implemented a strict capacity limit of 200 troops per province for all reinforcements (both Player and AI):
  - **AI Decision Block:** The AI will never choose to reinforce a neighboring province that already has >= 200 troops. If all available frontline targets are at capacity, the reinforcement operation is bypassed entirely.
  - **Combat/Operation Resolution:** Reinforcements resolving in a target province (via standard direct or overtime operations) are capped at a maximum final strength of 200.
  - **Player Validation:** Added a validation check (`validate_attack` / `validate_multi_attack`) that prevents the player from reinforcing any province already at or above 200 troops, displaying an informative error message in the HUD status line.
- **Faction AI Doctrines Integration**: Fully balanced and integrated the Red Alliance, Green Republic, and Yellow Empire AI strategies in the decision pipeline:
  - **Red Alliance (`ai_red`)**: Now highly aggressive and reckless, willing to attack even with a slight troop disadvantage (`local_advantage = -2`), receives a `+20.0` score bonus to prioritize attacks over reinforcements, and their attacks march 50% faster (`duration *= 0.67`). Additionally, they completely ignore the 2-front war vulnerability penalty and receive an extra `+15.0` targeting bonus when attacking rival AI or player territories rather than neutral provinces, ensuring they maintain active frontlines. Furthermore, when bordering multiple different rival factions, they will calculate their global territory counts and concentrate fire on the globally weaker rival first (receiving an extra `+25.0` score bonus on those targets) to eliminate them and secure that front.
  - **Yellow Empire (`ai_yellow`)**: Now extremely cautious, requiring a massive troop advantage to attack (`local_advantage = 12`) to prevent them from looking overly aggressive due to high troop counts.
  - **Green Republic (`ai_green`)**: Corrected AI reinforcement speed bonus to apply during single-source decisions (`duration *= 0.67`).

### Fixed
- **Staged Coordination Double Reinforcement**: Resolved a bug where indirect reinforcement troops that successfully completed their staging march to a direct border territory were visualized a second time. Their troop counts are now correctly merged directly into the direct source's active attack force in the staging operation, avoiding duplicate campaign arrows and keeping army values accurate.

## [0.3.7] - Blitz Attack Doctrine & Faction Strategies

### Added
- **HUD Blitz Attack Toggle**: Added a premium-styled checkbutton toggle in the bottom control panel of [hud.gd](file:///E:/Projects/idk-demo/new-game-project/hud.gd) (labeled "⚡ Blitz Attack") that changes coordinated attack behavior.
- **Staged vs. Combined Launch**: Toggling "Blitz Attack" ON causes coordinated attacks to immediately pool direct and indirect forces for an instant combined march (Option 3). Leaving it OFF uses standard Staged Coordination, where indirect forces must arrive at the border first before the main strike begins (Option 2).
- **Faction Strategies**: Programmed faction doctrines in [game_rules.gd](file:///E:/Projects/idk-demo/new-game-project/game_rules.gd).
  - **Red Alliance** (`ai_red`): Always uses the Blitzkrieg Combined Launch (Option 3).
  - **Green Republic** (`ai_green`): High troop mobility causes their path-based reinforcements to travel 50% faster.
  - **Yellow Empire** (`ai_yellow`): Defensively focused, gaining a passive +25% defense bonus on all territories. Their AI scoring prioritizes reinforcing borders (+15 score) and penalizes aggressive attacks (-12 score).

## [0.3.6] - Pathfinding Reinforcements & Coordinated Indirect Attacks

### Added
- **Connected Friendly Path Reinforcements**: Reinforcements are no longer restricted to adjacent regions. Players can reinforce distant friendly provinces provided there is a contiguous path of friendly-owned regions connecting them.
- **Snaking Operational Arrows**: Drawn lines representing reinforcement progress now bend and snake step-by-step along the exact friendly path of intermediate provinces rather than drawing a straight line across enemy territory.
- **Supply-Line Interruption**: Reinforcement operations traveling along a path will be immediately canceled/interrupted if an enemy captures any of the intermediate provinces or the target province along the path before arrival.
- **Coordinated Indirect Attacks**: Enabled attacks from non-adjacent provinces when coordinated with bordering provinces. If you select A (adjacent to enemy target C) and B (adjacent to A, but not bordering C) to launch an attack on C, B's troops will automatically be redirected to launch a reinforcement operation on A to support the campaign, drawing a blue helper arrow from B to A and a red attack arrow from A to C.

## [0.3.5] - Codebase Modularity Refactoring

### Added
- **SoundManager Singleton**: Created [sound_manager.gd](file:///E:/Projects/idk-demo/new-game-project/sound_manager.gd) as an autoload singleton to encapsulate all procedural synth beep generation and sound effects triggers (`play_click_sound`, `play_attack_sound`, `play_capture_sound`, `play_victory_sound`, `play_defeat_sound`), fully decoupling audio code from scene coordination.
- **Camera Controller Component**: Extracted right-click dragging, scroll wheel zoom, and rotational smoothing logic from [main.gd](file:///E:/Projects/idk-demo/new-game-project/main.gd) into a dedicated [camera_controller.gd](file:///E:/Projects/idk-demo/new-game-project/camera_controller.gd) script attached directly to `CameraGimbalY` in [main.tscn](file:///E:/Projects/idk-demo/new-game-project/main.tscn).
- **HUD View Controller**: Extracted leaderboard rendering, speed buttons, and label updates (e.g., country description, game phase status messages) into a dedicated [hud.gd](file:///E:/Projects/idk-demo/new-game-project/hud.gd) script attached directly to `UI/HUD` in [main.tscn](file:///E:/Projects/idk-demo/new-game-project/main.tscn).

### Changed
- **Controller Decoupling**: Streamlined [main.gd](file:///E:/Projects/idk-demo/new-game-project/main.gd) to act solely as a scene coordinator/controller. The file size was reduced from 1,183 lines to 493 lines.
- **Clean Compilation**: Fixed all compiler warnings, including shadowing properties (`position`, `owner`) and unused variables.

### Fixed
- **Reinforcement Targeting**: Corrected selection logic in [main.gd](file:///E:/Projects/idk-demo/new-game-project/main.gd) so clicking a friendly adjacent province while having a selection is treated as targeting for reinforcement (displaying the "Reinforce" button) rather than resetting the selection.

## [0.3.4] - AI Pathfinding Reinforcements Bug Fix

### Changed
- **Path-Based Strategic Reinforcements**: Replaced geographic straight-line distance to nearest enemy with step-based graph distance (BFS shortest path) along the land connectivity graph for determining reinforcement targets.
- **Reinforcement Loop Prevention**: Solved the infinite reinforcement looping (stacking 180+ troops) in Central America and other narrow/coastal areas where land-disconnected but geographically close enemies (e.g., across the sea like Jamaica) caused adjacent friendly provinces to reinforce each other back and forth.
- **Tie-Breaker Logic**: Added geographic distance as a fallback tie-breaker when multiple valid neighbors share the same minimum graph distance to a reachable enemy.

## [0.3.3] - AI Strategic Reinforcements

### Added
- **AI Strategic Reinforcements**: The AI now detects "safe" interior provinces (those completely surrounded by friendly territories of the same faction) and dispatches reinforcements to neighbors closer to frontlines.
- **Flow Propagation Logic**: Interior troops flow step-by-step from deep inner territory towards active boundaries (enemy or player-controlled regions) based on geographic proximity to non-friendly borders.
- **Audio & Visual Indicators**: Added soft sound beeps and custom status bar text for AI reinforcement dispatches and completions (e.g. "Red Alliance reinforced France with 24 troops").

## [0.3.2] - Performance Optimization & Bug Fixes

### Added
- **Pixel-Space Polygon Cleaning**: Added `clean_pixel_polygon()` to clean scaled polygons in pixel space, deduplicating points that collapse to within `0.2` pixels. This resolves Godot's internal `"Invalid polygon data, triangulation failed"` error.

### Changed
- **Removed Redundant CPU Triangulations**: Removed expensive, repetitive calls to `Geometry2D.triangulate_polygon()` in the render pathway (`_draw()` and `_draw_highlights()`). By utilizing Godot's native optimized polygon drawing directly, game performance is massively improved (eliminating drops to 4-5 fps during combat operations and hovered boundaries).

## [0.3.1] - Defended Province Cooldown

### Added
- **Defended Province Cooldown**: Introduced a 3.0-second cooldown (`DEFENDED_COOLDOWN`) for territories that successfully defend against an attack.
  - While on cooldown, the territory is immune to further enemy attacks from both the Player and AI factions.
  - Friendly reinforcements can still target the territory.
  - The AI respects this cooldown and will not select it as an attack target.
  - The player HUD displays the remaining cooldown time and displays appropriate validation error messages if an attack is attempted.

### Fixed
- **Triangulation Errors**: Resolved the C++ engine rendering errors (`Invalid polygon data, triangulation failed`) caused by drawing non-triangulable country polygons.
  - Skipped sub-pixel polygons (islands under 0.5 pixels in width or height) during polygon scaling to prevent degenerate vertices.
  - Implemented `split_polygon_at_meridian` which detects polygons crossing the 180° meridian (e.g. Fiji and Kiribati) and splits them into separate, non-wrapping East/West polygons.
  - Added safe triangulation checks `Geometry2D.triangulate_polygon` to all `draw_polygon` calls in `map_2d.gd` to prevent passing invalid polygon data to Godot's rendering server.

## [0.3.0] - AI Improvements

### Added
- **Intelligent AI Targeting Pipeline**: Replaced random neighbor attacks with a comprehensive candidate scoring system.
  - **Weak-Neighbor Prioritization**: AI evaluates and prioritizes attacking countries with lower effective troop defense.
  - **Blob Strategy**: AI favors targets adjacent to multiple of its own territories, creating tighter, contiguous faction boundaries.
  - **2-Front War Avoidance**: AI evaluates surrounding threats to source countries, reducing aggressiveness if an attack would leave the source vulnerable to a second enemy front.
- **Difficulty Configurations (Easy / Normal / Hard)**:
  - **Easy**: Slower AI checking interval (0.8s), high attack strength threshold, and AI avoids player regions, focusing on neutral colonization.
  - **Normal**: Standard AI checking interval (0.4s), balanced thresholds, and standard behavior.
  - **Hard**: Faster AI checking interval (0.2s), lower attack thresholds, and AI biases attacks toward player-held regions.
- **Settings Panel Integration**: Added an option to set the Difficulty in the persistent settings panel, saved locally in `user://video_prefs.cfg`.

---

## [0.2.0] - Gameplay Polish

### Added
- **Army Strength Labels**: Floating text labels showing army strengths displayed over each country in 3D.
- **Troop Count Overlay**: Troop counts drawn directly onto the 2D equirectangular map texture.
- **Attack Animation**: Pulsing/flashing visual feedback on targeted territories during an attack.
- **Audio Effects**: Integrated sound effects for menu click, launching attacks, capturing territories, and winning or losing.
- **Province Conquest Cooldowns**: Implemented mechanics to prevent rapid spamming of attacks.
- **Speed Control HUD**: Added UI controls for pausing and adjusting game speed (1x, 2x, 4x).
- **Dynamic Context Buttons ("Declare War" & "Colonise")**: Added context-sensitive HUD action buttons ("Declare War" for enemy targets, "Colonise" for neutral territories, "Reinforce" for player territories) to trigger operations rather than executing them instantly.
- **Operational Campaign Arrows**: Implemented moving operational arrows drawn from the center of selected source countries to target countries on the 2D map texture, complete with arrowhead directionality, progress-based rendering, and floating troop count labels.
- **Defense Multipliers & Entrenchment**: Implemented a defense boosting system where neutral territories and regions under active attack receive a `1.2x` base defense multiplier. Successfully defending against an attack rewards the territory with an "Entrenched" status, increasing its defense multiplier to `1.5x` (shown with a 🛡️ icon on the HUD).
- **Coordinated Multi-Source Operations**: Added ability to hold the `Shift` key to select multiple friendly source countries to coordinate a combined campaign (attack, reinforcement, or colonisation) targeting a single adjacent territory, pooling their collective forces.
- **In-Game Settings Panel**: Created a persistent settings interface (`settings_panel.gd`) allowing configuration of sound volume, FPS limits (30, 60, 120, 144, 240, Unlimited), VSync toggle, and troop label rendering preferences (3D Billboards, 2D Flat Map, or Disabled). Preferences are saved locally to `user://video_prefs.cfg`.
- **HUD Faction Leaderboard**: Added a dynamically sorted leaderboard panel in the top-right corner of the HUD that summarizes territory counts and total active troops for each faction, updated periodically and on every conquest.
- **Floating Combat Popups**: Spawns animated floating text indicators (e.g., troop loss in red, reinforcements in blue, and `"Conquered!"` in faction color) that float upward and fade out when operations begin or resolve.
- **Visual Cooldown States**: Modulates 3D billboard labels of countries to a darker, semi-translucent styling (60% opacity) while they are on cooldown to visually indicate they cannot execute new operations.
- **Adjusted Passive Growth**: Implemented passive growth that triggers every 5.0 seconds, adding `+5` troops to all non-neutral territories up to a maximum cap of `100` troops per region.
- **AI Turn Pacing**: Paced AI decisions to evaluate a single candidate territory every 0.4 seconds rather than checking all territories concurrently, spreading CPU usage and combat events smoothly.
- **Invasion Interruption**: Allowed active operation branches to be cancelled (losing their marching troops) if their source country is conquered by an enemy before the operation reaches its destination.

---

## [0.1.0] - MVP (Minimum Viable Product)

### Added
- **3D Rotating Globe**: Projected a 4096×2048 equirectangular map onto a 3D SphereMesh.
- **Interactivity**: Globe camera rotation/dragging (right-click) and zoom (scroll wheel).
- **Country Highlighting**: Hover highlight (white border) and select highlight (gold border).
- **SVG Pipeline**: Node.js parser (`parse_svg.js`) converting Wikimedia SVG to `world_regions.json`.
- **Hit Detection**: 3D Raycast to geographic lon/lat mapped to 2D polygons for point-in-polygon country lookup.
- **Faction System**: Defined 4 factions (Player, Red Alliance, Green Republic, Yellow Empire) and Neutral states.
- **Game Flow**:
  - Menu phase.
  - Starting selection phase (player claims a starting country).
  - Combat loop: Attack (sends 50% troops) / Reinforce (adds to friendly country).
  - Troop growth (+1 troop per second for occupied territories).
  - AI turns running every second (simple random neighbor attack logic).
  - Win/loss checking.
- **HUD**: Dynamic labels showing current country information, owner, and troop counts.

