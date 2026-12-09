# D16 Leg 2g — raw admin-1 adoption (4,591 regions) — gated write report

**Status: AUTHORITATIVE WRITE COMPLETE — all gates PASS; commit awaiting human permission.**
Date: 2026-12-09. Direction approved by the human: adopt the raw Natural Earth admin-1 map
Region Studio renders, maximum detail, no value-equalization, no merging, optimization deferred.
This **supersedes leg 2f** (the 1,980-region candidate gated write); leg 2f was not run.

## Result at a glance

| Item | Value |
|---|---|
| Regions | **4,591** = 4,590 Natural Earth admin-1 atoms + `KAZ-17` Baikonur |
| Countries | **201** |
| Rings / points | **8,511 / 1,285,398** — exact parity with the Region Studio bundled map (alpha.56) |
| Schema | exact `{id, name, parent_country, center_2d, polygons}`; no `tags`/`logistics_penalty` |
| Keyhole hosts | **41 regions** carry **44** keyholed holes; 0 host-ring changes; 44/44 excluded |
| Save migration | 1,086/1,086 current regions + **4,752/4,752** legacy ids resolve; 0 lost/unmapped |
| Population | region / country / hook sums all **8,151,314,661** (unchanged) |
| `world_adjacency.json` | **unchanged** (201 countries, same SHA-256) |
| A3 120 ms gate | **PASS** — worst observed vector **97.6 ms**, pixel **117.2 ms** (six runs) |

## Files and hashes (SHA-256, working-tree LF bytes)

Baseline = pre-write working tree (the 1,086-region dataset). The installer copied it to
`d16_leg2g_out/baseline/` before the first write and never overwrites that baseline.

| File | Baseline | New (installed = sealed) | Size (new) |
|---|---|---|---|
| `assets/world_regions_subnational.json` | `49259364642049990A14529AE45CAEF64644791E1932FC4CA989E531EA063890` | **`F4EAC406CDBD727F3B71302AAA1AF9E9A93E749E38C9AA54BA3D697BE58BFB0C`** | 55,136,308 |
| `assets/region_id_map.json` | `0BEF7D5957E2C51507BB6E85CD453872A98F4D58CE8A2F162C7489A04FBDACBB` | **`B6ED77420464A67C46EE1FD15C4E8A62C09917C66A01EB1AB8F0204A07CD7087`** | 97,388 |
| `assets/world_stats.json` | `44FA36619C8A9E3DE1E647D5D6FD506EB87D9CF7B644E7525619234FD4B78FED` | **`4778067D334B69775BF54627CFAEE93B4ADD498D7A074B822165A056539F203E`** | 1,845,508 |
| `assets/coverage_report.json` | `6C9191CFF130CCDA6F18C05EF0D1BCCDD435F0D6907218C0A21DFAB79FA59E4C` | **`B231E27C0ADAA255F3957088C0F62142326DF3A7DA2FCAB4B2D09B3E46149B84`** | 106,590 |
| `assets/region_populations.json` | `C44310081E4CFA92740876C4B235BBC8FB394426D44F13EA84467981983CE567` | **`ACAFBF2BEB23E440E51C989F723D23789998F05243CF9FF2538B9554973D77BF`** | 89,520 |
| `assets/region_features.json` | `807B711E83817290DA8EDF45CD255F263DA232437B1D578D46D93E8B38ED80DB` | **`46A75BDA6010860C3B25B933187360D7763281D43CAEEED76C9FCACF0911C18`** | 291,767 |

Unchanged assets (verified before seal and after install):

| File | SHA-256 |
|---|---|
| `assets/world_adjacency.json` | `0CBC81ED791FDDB3D0266DF2E218A5ADDC1341E98F4A23EDBD8392B54C349134` |
| `assets/capital_cities.json` | `ED66868E4898804256DA61B91713F0F30B90ED13539B1825E98CF198AA1FB125` |
| `assets/world_regions.json` | `811E1C8E9157C6393EFD8D3A3363BC4ADC2B82D83D163687523318BECCE2C0EE` |

Non-authoritative audit artifacts in `d16_leg2g_out/` (not installed):

| File | SHA-256 | Notes |
|---|---|---|
| `reverse_owner_v12.json` | `427DC174C411B2DF5F2C4E9D2D37F2847404B99562950C1B53FA7DBF9DEB349C` | 4,591 new→old owners (4,414 max-overlap / 176 nearest-geometry / 1 nearest-centre) |
| `leg2g_audit.json` | `0C943ED78B8561AE89D7632EF18FEE7DBDCB8E3BD942A704AE85B18EB4427FE0` | counts, centres, save-map and staged hashes |
| `install_manifest.json` | `36368AF0E629AA9DBDC8E69EB0091FFFBB97AE76D3F4DDB56EBF03ED9551C8D6` | seal hashes + untouched-asset hashes |
| `baseline/*` | baseline table above | permanent pre-raw baseline for re-runs |

The staged and installed bytes are **identical** (the installer verifies each SHA-256 after
copying). The LF line endings were forced in both writers (`save_json`,
`generate_world_stats.write_json`) so the committed blob hash, the working-tree hash and
`world_stats.meta.region_basis.sha256` (now `f4eac406…`) all agree; the repo stores these
assets with `eol=lf`, and CRLF output would have made all three drift.

## What changed in the generator

`new-game-project/tools/regenerate_regions_v12.py` gained a raw mode; the leg-2e merge mode is
untouched.

- **`--keep-all`** — emits every one of the 4,590 source atoms as its own region: no
  `merge_country()`, no value-equalization, no metro rule, no simplification. Schema conversion,
  keyhole-host locking and the Vatican tiny-feature floor are kept. Adds `KAZ-17` from
  `map-editor/data/baikonur_region.json`.
- **`--write-staging`** — writes `d16_leg2g_out/world_regions_subnational.json`,
  `region_id_map.json`, `reverse_owner_v12.json`, `leg2g_audit.json`; never writes assets.
- **`--seal-staging`** — verifies the staged subnational (counts, schema, centres, 44/44 keyhole
  exclusion), the id map (4,752 live targets), the stats/hooks (4,591 entries, population sums,
  `region_basis` SHA), and the untouched assets; writes `install_manifest.json`.
- **`--install-authoritative`** — refuses on any hash drift, backs up the current files, copies the
  six sealed files into `assets/`, verifies post-copy hashes and restores on failure.
- **Baseline pinning** — after the first install, the generator reads
  `d16_leg2g_out/baseline/` (the pre-raw 1,086 dataset) for the save map, so re-running it can
  never silently rebuild the migration map raw→raw.
- The Godot wrapper `regenerate_regions_v12.gd` passes `--keep-all`, `--write-staging`,
  `--seal-staging` and `--install-authoritative` through.
- `generate_world_stats.py` now writes LF JSON (hash stability, see above).
- `tools/diag_b1_economy.gd` expected region count updated 1,086 → 4,591 (test tooling only).

Geometry decisions for raw mode: source rings are emitted verbatim (5-decimal rounding, open-ring
normalisation); the only geometry substitution is **VAT-1**, which keeps the already-authoritative
repaired 6-point ring (the tiny-feature floor) so the point total still matches Region Studio.
92 source centres sat outside their own rings (multi-atoll regions etc.); they were replaced by an
even-odd point inside the output rings (0 bad centres). `ATA-1`'s polar ring cannot be unioned in
lon/lat 2D, so its overlap geometry is absent and the save map uses the nearest-centre fallback.

## Save migration (legacy → raw)

The old 1,086 regions are a **subset** of the new id space (every current id is a source atom), so
current saves resolve directly; the map is a fallback/forward-compatibility layer.

- **Forward:** 1,086/1,086 current regions mapped by max-overlap to a raw region (0 nearest
  fallbacks). 3,505 raw regions have **no forward owner** because the old dataset is coarser.
- **Reverse owner:** all **4,591** raw regions have an owner — 4,414 by max-overlap, 176 by nearest
  geometry, 1 by nearest centre (`ATA-1`). This is the reverse max-overlap/nearest policy the gate
  asks for; `KAZ-17` is a concrete case (the old Qyzylorda ring excludes the lease hole, so overlap
  is 0 and the nearest-owner policy assigns `KAZ-3`). The old 1,086 dataset also has real coverage
  gaps (e.g. only 4 small LVA urban polygons; 103 of the 119 raw LVA atoms have no old overlap), so
  the nearest path is not only about boundary slivers.
- **Legacy ids:** 4,752/4,752 entries resolve to a live region, 0 unmapped. 4,590 are identity
  (the atom exists), the remaining 162 pre-V11-only ids map to their current successor. This changes
  3,504 values versus the old map (which pointed atoms at their merged region); the old merged
  target is exactly what the legacy path still resolves to when the atom is absent.

The game code was not changed: `load_game_from_slot()` already keeps a saved id that exists and
otherwise consults `region_id_map`. The probe below proves the path end-to-end.

## Gates (all run after the final install)

| # | Gate | Result |
|---|---|---|
| 1 | Python checker, authoritative file | **PASS** — 4,591 regions / 201 countries / 0 bad schema / 0 bad centres / 44 keyholed / 44 excluded |
| 2 | Godot validator, authoritative file | **PASS** — 4,591 / 201 / missing 0 / bad_schema 0 / bad_center 0 / rings 8,511 / points 1,285,398 / keyholed 44 / excluded 44 |
| 3 | A3 120 ms chunk budget, authoritative | **PASS** — see performance table; worst observed vector 97.6 ms, pixel 117.2 ms |
| 4 | Smoke `--quit-after 120` | **exit 0** — `Loaded world stats: 201 countries, 4591 regions`, `Loaded region id map with 4752 entries`, `Loaded 201 countries`, `Loaded 4591 subnational regions`, `Loaded 174 capital cities`; no `SCRIPT ERROR`, no `TRIANGULATION_FAILED` |
| 5 | Save migration `diag_b1_save_migration.gd` | **SAVEMIG_PASS failures=0** (7/7 checks; removed id remapped to live `ARE-8`; legacy manpower/home defaults) |
| 6 | Hooks/stats rebuild | **PASS** — `STATS\|countries=201\|regions=4591`, `COVERAGE\|PASS`; 4,591 entries in `region_populations.json` and `region_features.json`; population 8,151,314,661 in all three sums; 4,572 regions with population, 19 zero; `region_basis.sha256` = installed subnational hash |
| 7 | `world_adjacency.json` unchanged | **PASS** — `0CBC81ED…` before and after, 201 countries |
| 8 | Keyhole gate | **PASS** — 44/44 keyholed holes excluded in lon/lat **and** pixel; 44 slits verified; 0 keyhole-ring triangulation failures; 41 host regions emitted verbatim (0 ring changes); 66 sub-pixel holes filled by the documented fallback |
| 9 | Raw-ring failures retained/reported | **21** source-inherited lon/lat triangulation failures retained (list below) — not dropped, not repaired |
| 10 | Alpha.51 split/merge crash fix, tested with this write | **SPLITOPS_PASS** `checks=18 failures=0`; `SEAM_DONE` (split 1→2, merge 2→1, area ratio 1.0, 0 interior seam edges) |
| 11 | `diag_b1_economy.gd` | **B1ECON_PASS failures=0** (now expects 4,591; incomes update 0.084–0.1 ms) |
| 12 | `diag_vector2d_cache_verify.gd` | **V2DCACHE_PASS** — cold 526.4 ms, warm 43.7 ms, conquest 46.7 ms, cold-after-change 533.4 ms, speedup 11.3× |
| 13 | Region Studio parity | **PASS** — 4,591 regions / 8,511 rings / 1,285,398 points; `KAZ-17` Baikonur present at the hole centre; VAT-1 is the single documented geometry exception |

## Performance detail (A3)

`diag_d16_chunk_budget.gd` on the authoritative dataset, six runs total (three before the LF
re-install, three after; identical content, only line endings changed):

| Run | Vector chunks | Vector max | Pixel chunks | Pixel max |
|---|---:|---:|---:|---:|
| pre-LF 1 | 138 | 89.2 ms | 61 | **117.2 ms** |
| pre-LF 2 | 138 | 91.9 ms | 61 | 95.8 ms |
| pre-LF 3 | 138 | 87.2 ms | 61 | 103.3 ms |
| final 1 | 138 | 96.6 ms | 61 | 99.5 ms |
| final 2 | 138 | **97.6 ms** | 61 | 109.8 ms |
| final 3 | 138 | 87.7 ms | 61 | 107.5 ms |
| **Gate** | | **< 120 → PASS** | | **< 120 → PASS** |

Worst observed: vector **97.6 ms** (headroom 22.4 ms), pixel **117.2 ms** (headroom **2.8 ms**).
The pixel path is therefore compliant but tight on this machine; the heaviest single-region
diagnostic is CAN-5 at 152.7 ms, which is outside the streamed-chunk gate (a lone ring heavier than
the frame budget always runs whole, by design).

**Why this differs from the leg-2e candidate probe (10.3 / 7.1 ms):** that probe replaces
`GameState.subnational_regions` with plain JSON arrays instead of the `PackedVector2Array` rings
`GameState.load_subnational_regions()` builds. The streamed builders then skip/convert the ribbon
phase, so the candidate probe under-measures. The authoritative probe is the real gate. This is a
pre-existing probe defect; it was not used to justify the pass.

Deferred per the human: optimization beyond the 120 ms gate, and reducing the region count. If a
slower machine trips the gate, the cheap knobs are `SUBNATIONAL_FRAME_POINT_BUDGET` (~22k → ~18k)
or a per-ring cap, not a dataset change.

## Raw-ring triangulation failures (retained and reported)

The source inherits 21 rings where `Geometry2D.triangulate_polygon` returns empty in lon/lat.
All are retained verbatim. 20 are sub-pixel islands; one is the 4,534-point DNK-8 Sermersooq ring
(107.7794°²), which a 0.0005° topology-preserving simplify removes (4,356 points) but which is not
applied because it would break raw/Region Studio parity. None of the 21 is a keyhole ring, and the
shipped subnational render paths do not triangulate subnational fills (3D globe and 2D Plan draw
border ribbons; only hovered 2D fills use `draw_colored_polygon`), so there is no runtime
`TRIANGULATION_FAILED`.

| Region | Ring | Points | Area (deg²) |
|---|---:|---:|---:|
| ATG-2 Redonda | 0 | 9 | 0.000031 |
| BRA-21 Espírito Santo | 2 | 8 | 0.000020 |
| **DNK-8 Sermersooq** | 0 | **4,534** | **107.779400** |
| FRA-114 Tuamotu Archipelago | 27 | 5 | 0.000022 |
| GBR-1 Anguilla minor Island | 2 | 8 | 0.000024 |
| GBR-20 Paget Parish | 1 | 4 | 0.000033 |
| GBR-269 Pitcairn Islands | 3 | 8 | 0.000062 |
| JPN-35 Tokyo | 15 | 7 | 0.000308 |
| JPN-46 Okinawa Prefecture | 20 | 4 | 0.000019 |
| KIR-2 Kiribati minor island | 2 | 7 | 0.000017 |
| MDV-1 Haa Alif Atoll | 3 | 10 | 0.000021 |
| MDV-1 Haa Alif Atoll | 11 | 6 | 0.000029 |
| MDV-10 Alif Dhaal Atoll | 5 | 8 | 0.000025 |
| MDV-10 Alif Dhaal Atoll | 6 | 10 | 0.000025 |
| MDV-3 Shaviyani Atoll | 1 | 11 | 0.000021 |
| MDV-9 Alif Alif Atoll | 2 | 6 | 0.000019 |
| PHL-27 Batanes | 3 | 3 | 0.000028 |
| PHL-27 Batanes | 4 | 4 | 0.000051 |
| RUS-72 Krasnoyarsk Krai | 40 | 9 | 0.001988 |
| USA-51 Mississippi | 1 | 5 | 0.000115 |
| USA-70 Alaska | 149 | 3 | 0.000108 |

The prompt expected "16 sub-pixel raw-ring failures"; that number came from the merged 1,980
candidate, where merging changed which rings survive (its merged geometry selected/reordered rings,
so cases such as JPN-28, USA-24 and USA-35 appear there). Raw mode keeps the source's full set:
**20 sub-pixel rings + DNK-8**. Dropping the sub-pixel specks would erase Monaco/Gibraltar/Macau-
class rings, so they are retained as agreed.

For completeness, the keyhole probe also reports **126 pixel-path empty/failures** out of 7,867
probed rings (largest CAN-5 6,971→3,234 px). These are source-inherited, not keyholes, and are not
gated: the pixel path keeps the ring's border ribbon and bounds/pick entry even when its fill
triangulation is empty, and this matches the pre-adoption source count exactly.

## Caveats / deferred

1. **Performance margin** — compliant but only 2.8 ms of headroom in the worst run. Optimization is
   explicitly deferred; the human decides if it should be pulled forward.
2. **Tags/logistics metadata omitted** in raw mode (`overseas`, `exclave`, `tiny_island`,
   `hinterland`, `metro`, `logistics_penalty`). They were metadata-only in leg 2e and no game code
   reads them; omitting them keeps the raw map byte-faithful apart from VAT-1. Deferred with the
   optimization/curation work.
3. **VAT-1** is the only substituted geometry (existing authoritative 6-point ring); totals match.
4. **DNK-8** non-sub-pixel triangulation failure is source-inherited and reported, not fixed.
5. **The 3D-globe subnational border build is not streamed** (`globe_vector_map.gd::
   _ensure_subnational_built`); it was already a one-shot build at 1,086 regions and was not
   re-measured here. The A3 gate above is the two streamed Plan builders the prompt specifies.
   A follow-up can extend streaming to the globe toggle if that one-time build ever exceeds
   120 ms.
6. The 1,980 leg-2e candidate in `d16_v12_candidate/` is now superseded reference material; it was
   not promoted.

## Reproduction

```powershell
$env:PYTHONDONTWRITEBYTECODE = '1'
# 1. raw build -> staging (no assets written)
python new-game-project/tools/regenerate_regions_v12.py --keep-all --write-staging
# 2. hooks/stats from the staged geometry (LF output)
cd new-game-project
python generate_world_stats.py --regions ..\d16_leg2g_out\world_regions_subnational.json --out-dir ..\d16_leg2g_out\stats
cd ..
# 3. seal (hash + invariant gate)
python new-game-project/tools/regenerate_regions_v12.py --seal-staging
# 4. install (needs sandbox escalation; verifies hashes, backs up, restores on failure)
python new-game-project/tools/regenerate_regions_v12.py --install-authoritative
# 5. gates
$g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
& $g --headless --path new-game-project --quit-after 120
& $g --headless --path new-game-project -s res://tools/diag_d16_chunk_budget.gd
& $g --headless --path new-game-project -s res://tools/diag_ne_admin1_keyhole.gd -- --regions=res://assets/world_regions_subnational.json --holes=res://assets/data_sources/provisional/ne_admin1_keyhole_report.json --label=authoritative
$env:APPDATA = 'E:\Projects\idk-demo\.appdata'
& $g --headless --path new-game-project -s res://tools/diag_b1_save_migration.gd
& $g --headless --path new-game-project -s res://tools/diag_split_merge_operations.gd
& $g --headless --path new-game-project -s res://tools/diag_split_seam.gd
& $g --headless --path new-game-project -s res://tools/diag_b1_economy.gd
& $g --headless --path new-game-project -s res://tools/diag_vector2d_cache_verify.gd
```

## Commit state

The six asset files, the generator/wrapper, `generate_world_stats.py`, the economy-probe count and
this report are ready to commit. **No commit or push has been made** — human permission is the last
gate. `d16_leg2g_out/`, `d16_v12_candidate/`, `map-editor/` and the pre-existing uncommitted
CHANGELOG alpha.54–56 entries are working-tree material from earlier legs and are not part of this
write unless the human says otherwise.
