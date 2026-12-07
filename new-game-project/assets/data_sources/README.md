# B1 data sources

Generated/committed raw snapshots and manual overrides for `assets/world_stats.json`.

- `raw/` — downloaded source snapshots plus `MANIFEST.json` (URL, retrieval time, SHA-256).
- `manual_overrides.json` — reviewed values for entities no source covers.
- `CREDITS.md` — attribution and licenses.

Do not hand-edit `assets/world_stats.json`, `coverage_report.json`,
`region_populations.json`, or `region_features.json`; regenerate with:

```powershell
python generate_world_stats.py
```
