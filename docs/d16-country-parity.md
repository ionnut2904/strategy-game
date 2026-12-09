# D16 leg 2h — country geometry parity (2026-12-09)

## Why

The 2D Plan's state borders come from the adopted Natural Earth admin-1 dataset
(`world_regions_subnational.json`, 4,591 regions / 1,285,398 points), but the country land and
country borders still came from `world_regions.json` (201 countries, 98,738 points, SVG-
derived). At regional zoom the two layers visibly diverged: the 3D country border (and the 2D
Plan country ribbon) cut across or ran outside the state-border linework. This leg makes the
country layer the **union of the same admin-1 regions**, so a country outline and its internal
state borders are the same linework.

## Dataset

`assets/world_regions.json` (schema `{id, polygons}`, 201 ids):

| | old | new |
|---|---:|---:|
| countries | 201 | 201 |
| rings | 1,642 | **4,202** |
| points | 98,738 | **520,913** |
| bytes | 7,448,477 | **31,678,240** |
| total lon/lat area | 12,817.30 deg² | **12,820.10 deg² (+0.0218%)** |
| SHA-256 | `811E1C8E…CEE2C0EE` | `6D14C08D…34D45370` |

Build: for each parent country, `unary_union` of its subnational regions, topology-preserving
clean for DNK, `geometry_rings(..., HOLE_MODE_DROP)`, coordinates at 5 decimals, ids sorted,
2-space JSON + LF. Holes are dropped exactly like the previous country layer (Lesotho, San
Marino, Vatican, Monaco render on top as their own countries); 4 holes dropped. Country area
gains slightly from the old duplicate/degenerate rings (NZL) and shared-edge rounding.

Special cases:

- **ATA (Antarctica)** keeps the authored country geometry; its polar ring spans the
  antimeridian and is not safe to dissolve in lon/lat. Its 3D mesh-coverage shortfall
  (`5,986.47 deg²`) is **pre-existing** and identical before/after this leg.
- **DNK (Greenland)** — the union's main ring (15,552 points, 648 deg²) is valid in shapely
  but rejected by Godot's ear-clipping triangulator; without a fix the 3D land mesh would
  drop ~648 deg². A **targeted 0.002° topology-preserving clean of DNK only** (12,736 points
  on that ring, ~0.2 km) makes it triangulable; every other country keeps its exact union.
  `diag_country_ring_tri.gd` reports 21 empty rings after the clean: ATA (pre-existing) + 20
  sub-pixel islands (area 0). `diag_mesh_coverage.gd` reports only ATA.

## Renderers

**3D (`globe_vector_map.gd`)** — reads `GameState.countries` unchanged; the full union is
used. The existing streamed in-play rebuild and the one-time boot build remain. Full boot
measured **357–388 ms**; land verts 560,924 / indices 1,774,227 / border verts 1,033,072.

**2D Plan (`vector_map_2d.gd`)** — the country layer is full detail for all 201 base
countries, with the expensive triangulation precomputed offline:

- **`assets/world_country_2d.bin`** (22.0 MB) stores each base country's full-detail fill
  triangles, Mercator pick rings and wrap offsets. It carries the source-content SHA per
  country; a changed/split country never reuses stale geometry.
- Runtime: the fill/pick/hover rings are **520,683 Mercator points** (full union) and the
  fill mesh is **2,646,837 indices**; `COUNTRY_2D_TOTAL_POINT_CAP = 3600` is only the fallback
  for **dynamically split/merge children** whose geometry is not in the static cache.
- The build is still streamed: one or more countries per frame (8 ms budget), then an
  **assembly split into fill arrays (65–79 ms), border chunks by country (8–15 ms/frame) and
  the final swap (37–39 ms)**. The previous finished map stays visible until the swap.
- The visible country border/hover uses the full rings. The always-on **dark base border**
  is the only part under a **60k per-country budget** (RUS/USA/GBR/UKR full; CAN 60k of
  67.8k); it is drawn at **0.70** screen-relative half-width under the state border's 0.78,
  so it cannot form a wider dark fringe around the full admin-1 line. A conversion check
  verifies the country polygons and the union of the installed regions are geometrically
  identical (symmetric difference 0, Hausdorff distance 0 for RUS/GBR/UKR/CAN/USA/HRV; GEOS
  drops a few collinear vertices, which does not change the line).
- Live conquests rebuild the touched countries synchronously for an immediate palette swap;
  a change that lands during a stream is replayed after the current assembly
  (`_country_rebuild_pending`) instead of being dropped. A dataset reload always
  resets/restreams the sub layer, even mid-stream.

**2D texture (`map_2d.gd`)** — the 8,192×4,096 palette layer used by the 3D globe still uses
`COUNTRY_TEXTURE_POINT_CAP = 2000`; this cap does not affect the 2D Plan vector fill. Degenerate
rings that neither triangulate nor offset keep their outline but are not added to the fill
mesh (25 rings, `tri_empty=0`, no `Invalid polygon data` errors).

## Measurements (authoritative data)

| path | result |
|---|---|
| cache load | **19–27 ms** (201 countries) |
| streamed 2D country build | 39–40 frames, **max 69.6–113 ms**, avg ~20 ms |
| assembly fill / border steps / swap | **65–79 ms / 8–17 ms per frame / 37–62 ms** |
| 2D Plan cold (sync diagnostic) | **0.91–1.10 s**; 520,683 merc points / 2,646,837 indices; worst country **57–101 ms** |
| 2D texture cold | **1.04–1.14 s**, `tri_empty=0` |
| 3D full boot | **357–388 ms** (was 109–114 ms on the coarse layer) |
| live 2D conquest (sync) | ~270 ms (full-detail fill + 60k base border; old capped path ~121 ms) |

Every streamed/assembly frame is under the 120 ms gate. The 3D boot is a one-time cost;
in-play 3D rebuilds use the pre-existing stream budget. The sync conquest is the diagnostic
path; it is the next optimization target if the live hitch matters.

## Gates

- smoke `--quit-after 130`: exit 0, `Loaded 201 countries / 4,591 subnational regions / 174
  capital cities`, `COUNTRY2D|CACHE` 201 countries, no `SCRIPT ERROR`,
  `TRIANGULATION_FAILED` or `Invalid polygon data`.
- A3 chunk budget: **PASS** — vector max 100.1 ms, pixel max 105.2 ms (gate 120).
- `diag_mesh_coverage`: only ATA (pre-existing 5,986.47 deg²); no new missing country.
- `diag_split_seam`: PASS — area ratio 1.0, 0 interior seams, selection outline consistent.
- `diag_b1_save_migration`: PASS — removed-region remap, legacy defaults.
- `diag_b1_economy`: PASS — region sums, income, manpower/mobilize, tick.
- `diag_vector2d_cache_verify`: PASS — cold 1.10 s / warm 253 ms / conquest 270 ms; warm ==
  cold byte-identical, a real content change rebuilds, prune correct.
- `diag_2d_sub_conquest_visible`: **32/32 PASS**, including dataset reload during the startup
  country stream.
- `diag_country_parity_probe.gd` / `diag_country_ring_tri.gd`: the timing/ring gates above.

## Adjacency decision (deferred)

The new geometry's proximity graph has **390 pairs vs the shipped 383**: 7 added, 0 removed —
`BHR-QAT`, `ESP-GBR`, `GRD-VCT`, `ITA-VAT`, `KNA-NLD`, `NIC-SLV`, `RUS-USA`. The country swap
is visual; `RUS-USA` (Diomede islands) is balance-sensitive, and adding pairs changes AI
targeting/ops reachability. `world_adjacency.json` is therefore **unchanged** (same SHA-256,
enforced by the install manifest). Regenerate it in a separate gameplay-reviewed leg:
`d16_country_adjacency.py` (scratch) produced the diff; a reviewed generator can reuse
`generate_adjacency.js` or a Python equivalent.

## Regeneration / install / rollback

```powershell
# dry-run (validates, prints, writes nothing)
python new-game-project/tools/rebuild_country_geometry.py
# stage  -> d16_country_out/world_regions.json + country_audit.json
python new-game-project/tools/rebuild_country_geometry.py --write-staging
# seal   -> d16_country_out/install_manifest.json (target + untouched adjacency hash)
python new-game-project/tools/rebuild_country_geometry.py --seal-staging
# install (requires the workspace sandbox escalation; backs up the current file)
python new-game-project/tools/rebuild_country_geometry.py --install-authoritative
# after any country data / projection change: rebuild the full-detail 2D Plan cache
& $g --headless --path new-game-project -s res://tools/build_country_2d_cache.gd
# -> d16_country_2d_out/world_country_2d.bin; install to new-game-project/assets/
```

The first install pins the pre-change authored file at
`d16_country_out/baseline/world_regions.json` (ATA source + rollback). The install refuses if
the staged hash drifted, the target is not `world_regions.json`, or
`world_adjacency.json` changed. To roll back, copy that baseline over the asset (the generated
data is deterministic).

## Files

- `new-game-project/assets/world_regions.json` — new country union.
- `new-game-project/assets/world_country_2d.bin` — offline full-detail 2D country fill/pick
  cache (201 countries, 22.0 MB, per-country source SHA).
- `new-game-project/scenes/vector_map_2d.gd` — full-detail cache path, streamed country build,
  phased assembly, 20k dark-base-border budget, dynamic-child fallback, pending-rebuild
  scheduler.
- `new-game-project/scenes/map_2d.gd` — 2,000 texture cap, degenerate-ring fill skip.
- `new-game-project/tools/rebuild_country_geometry.py` — gated country data build/install.
- `new-game-project/tools/build_country_2d_cache.gd` — full-detail 2D cache builder.
- `new-game-project/tools/diag_country_parity_probe.gd`,
  `new-game-project/tools/diag_country_ring_tri.gd` — gates.
- `assets/world_adjacency.json` — unchanged by design.
