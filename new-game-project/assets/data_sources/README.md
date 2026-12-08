# B1 data sources

Generated/committed raw snapshots and manual overrides for `assets/world_stats.json`.

- `raw/` — downloaded source snapshots plus `MANIFEST.json` (URL, retrieval time, SHA-256).
- `manual_overrides.json` — reviewed values for entities no source covers.
- `CREDITS.md` — attribution and licenses.
- `provisional/` — D16 leg-1 Natural Earth admin-1 output (`parse_ne_admin1.py`), generated,
  **non-authoritative**, gitignored. It is not loaded by the game; the authoritative 893-region
  dataset remains `assets/world_regions_subnational.json` until Leg 2's gated regeneration.

Do not hand-edit `assets/world_stats.json`, `coverage_report.json`,
`region_populations.json`, or `region_features.json`; regenerate with:

```powershell
python generate_world_stats.py
```

D16 survey/provenance: `docs/b1-d16-leg1-survey.md` at the repo root.
