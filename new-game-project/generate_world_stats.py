#!/usr/bin/env python3
"""Generate assets/world_stats.json and the B1 region hook files.

Milestone B1 (ROADMAP.md): real ~2020s population per country/region and
oil/coal/iron/industry endowments (D7/D8/D9). The script is a pure function of
committed raw snapshots under assets/data_sources/raw/ so regeneration is
offline and deterministic. Use --refresh to re-download the snapshots.

Outputs (all under assets/):
  world_stats.json        canonical country/region data (generated; do not edit)
  coverage_report.json    per-country missing fields, years, overrides, warnings
  region_populations.json hook consumed by tools/analyze_region_merge.gd
  region_features.json    hook with urban_center_pop (H1c) and sites (H2)

Run from new-game-project/:
  python generate_world_stats.py            # build from committed snapshots
  python generate_world_stats.py --refresh  # re-download snapshots, then build
  python generate_world_stats.py --check    # build in memory + validate only
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import math
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

try:
    import requests
except ImportError:  # pragma: no cover - refresh is optional
    requests = None

ROOT = Path(__file__).resolve().parent
ASSETS = ROOT / "assets"
DATA_SOURCES = ASSETS / "data_sources"
RAW = DATA_SOURCES / "raw"
COUNTRIES_PATH = ASSETS / "world_regions.json"
REGIONS_PATH = ASSETS / "world_regions_subnational.json"
OVERRIDES_PATH = DATA_SOURCES / "manual_overrides.json"
MANIFEST_PATH = RAW / "MANIFEST.json"

SCHEMA_VERSION = 1
POPULATION_REFERENCE_YEAR = 2024

# ISO-3 aliases used by the upstream feeds.
CODE_ALIASES = {
    "OWID_KOS": "KOS",
    "ESH": "SAH",
    "XKX": "KOS",
}

# OWID / World Bank snapshots. `filename` is the committed snapshot name.
SOURCES: dict[str, dict[str, Any]] = {
    "population": {
        "filename": "owid_population_unwpp2024.csv",
        "url": "https://ourworldindata.org/grapher/population-with-un-projections.csv",
        "citation": "UN World Population Prospects 2024 (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "oil_production": {
        "filename": "owid_oil_production_eia_m3.csv",
        "url": "https://ourworldindata.org/grapher/fossil-fuels.csv?fuel=oil&metric=production_physical&per_capita=total",
        "citation": "U.S. Energy Information Administration (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "oil_reserves": {
        "filename": "owid_oil_reserves_eia_m3.csv",
        "url": "https://ourworldindata.org/grapher/fossil-fuels.csv?fuel=oil&metric=reserves&per_capita=total",
        "citation": "U.S. Energy Information Administration (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "coal_production": {
        "filename": "owid_coal_production_eia_t.csv",
        "url": "https://ourworldindata.org/grapher/fossil-fuels.csv?fuel=coal&metric=production_physical&per_capita=total",
        "citation": "U.S. Energy Information Administration (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "coal_reserves": {
        "filename": "owid_coal_reserves_eia_t.csv",
        "url": "https://ourworldindata.org/grapher/fossil-fuels.csv?fuel=coal&metric=reserves&per_capita=total",
        "citation": "U.S. Energy Information Administration (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "iron_ore_production": {
        "filename": "owid_iron_ore_production_usgs_t.csv",
        "url": "https://ourworldindata.org/grapher/minerals.csv?measure=absolute&metric=production&mineral=iron_ore&type=mine__crude_ore",
        "citation": "USGS Mineral Commodity Summaries 2026 (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "iron_ore_reserves": {
        "filename": "owid_iron_ore_reserves_usgs_t.csv",
        "url": "https://ourworldindata.org/grapher/minerals.csv?measure=absolute&metric=reserves&mineral=iron_ore&type=mine__crude_ore",
        "citation": "USGS Mineral Commodity Summaries 2026 (via Our World in Data)",
        "license": "CC BY 4.0",
    },
    "worldbank_population": {
        "filename": "worldbank_population.json",
        "url": "https://api.worldbank.org/v2/country/all/indicator/SP.POP.TOTL?format=json&date=2015:2025&per_page=20000",
        "citation": "World Bank World Development Indicators SP.POP.TOTL",
        "license": "CC BY 4.0",
    },
    "worldbank_mfg_va": {
        "filename": "worldbank_mfg_va.json",
        "url": "https://api.worldbank.org/v2/country/all/indicator/NV.IND.MANF.CD?format=json&date=2015:2025&per_page=20000",
        "citation": "World Bank World Development Indicators NV.IND.MANF.CD",
        "license": "CC BY 4.0",
    },
    "worldbank_mfg_share": {
        "filename": "worldbank_mfg_share.json",
        "url": "https://api.worldbank.org/v2/country/all/indicator/NV.IND.MANF.ZS?format=json&date=2015:2025&per_page=20000",
        "citation": "World Bank World Development Indicators NV.IND.MANF.ZS",
        "license": "CC BY 4.0",
    },
}

CITIES_FILENAME = "natural_earth_cities.csv"
CITIES_URL = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_10m_populated_places.geojson"
CITIES_CITATION = "Natural Earth 1:10m populated places (public domain)"
CITIES_LICENSE = "Public domain"

# Unit conversions declared in one place (AGENTS.md §6: no magic numbers).
M3_TO_BBL = 6.28981
# Industry index is an ordinal 0..1 proxy: MVA per capita of US$10k+ = 1.0.
INDUSTRY_MVA_PER_CAPITA_FULL = 10_000.0

POP_HOOK_MIN = 250_000
URBAN_CENTER_MIN = 250_000

FIELDS = [
    "population",
    "oil.production_bbl_per_year",
    "oil.reserves_bbl",
    "coal.production_tonnes_per_year",
    "coal.reserves_tonnes",
    "iron_ore.production_tonnes_per_year",
    "iron_ore.reserves_tonnes",
    "manufacturing_value_added_usd",
]


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8-sig") as f:
        return json.load(f)


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    # sort_keys keeps regeneration diffs small and deterministic.
    text = json.dumps(data, indent=2, sort_keys=True, ensure_ascii=False)
    # Force LF: the repo stores these assets with eol=lf and world_stats records the region
    # file's SHA-256, so platform-newline translation would make the committed hash drift.
    with path.open("w", encoding="utf-8", newline="\n") as f:
        f.write(text + "\n")


def read_csv_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def fetch(url: str, timeout: int = 180) -> tuple[bytes, str, int]:
    if requests is None:
        raise RuntimeError("requests is required for --refresh (python -m pip install requests)")
    last_error: Exception | None = None
    for attempt in range(3):
        try:
            response = requests.get(
                url,
                timeout=timeout,
                headers={"User-Agent": "Mozilla/5.0 (compatible; strategy-game-b1-data/1.0)"},
            )
            response.raise_for_status()
            return response.content, response.url, response.status_code
        except Exception as exc:  # noqa: BLE001 - retry then surface
            last_error = exc
            time.sleep(1.0 + attempt)
    raise RuntimeError(f"download failed after retries: {url}: {last_error}")


def refresh_sources() -> None:
    """Download every source into assets/data_sources/raw/ and write MANIFEST.json."""
    RAW.mkdir(parents=True, exist_ok=True)
    manifest: list[dict[str, Any]] = []
    retrieved_at = utc_now()

    for key, source in SOURCES.items():
        print(f"REFRESH|{key}|{source['url']}")
        content, final_url, status = fetch(source["url"])
        path = RAW / source["filename"]
        path.write_bytes(content)
        manifest.append(
            {
                "key": key,
                "filename": source["filename"],
                "url": source["url"],
                "final_url": final_url,
                "http_status": status,
                "bytes": len(content),
                "sha256": sha256_bytes(content),
                "retrieved_at": retrieved_at,
                "citation": source["citation"],
                "license": source["license"],
            }
        )
        time.sleep(0.3)

    # Natural Earth: download the full 10m GeoJSON once, then commit only the
    # reduced city CSV so the repository stays small. The CSV is the snapshot.
    print(f"REFRESH|cities|{CITIES_URL}")
    content, final_url, status = fetch(CITIES_URL)
    geo = json.loads(content.decode("utf-8"))
    city_rows: list[dict[str, Any]] = []
    for feature in geo.get("features", []):
        geometry = feature.get("geometry") or {}
        if geometry.get("type") != "Point":
            continue
        coords = geometry.get("coordinates") or []
        if len(coords) < 2:
            continue
        props = feature.get("properties") or {}
        try:
            pop_max = float(props.get("POP_MAX") or 0)
        except (TypeError, ValueError):
            pop_max = 0.0
        if pop_max <= 0:
            continue
        city_rows.append(
            {
                "name": props.get("NAME") or "",
                "adm0_a3": props.get("ADM0_A3") or "",
                "lon": round(float(coords[0]), 6),
                "lat": round(float(coords[1]), 6),
                "pop_max": int(pop_max),
            }
        )
    city_rows.sort(key=lambda r: (r["adm0_a3"], -r["pop_max"], r["name"]))
    buffer = io.StringIO()
    writer = csv.DictWriter(buffer, fieldnames=["name", "adm0_a3", "lon", "lat", "pop_max"])
    writer.writeheader()
    writer.writerows(city_rows)
    city_bytes = buffer.getvalue().encode("utf-8")
    (RAW / CITIES_FILENAME).write_bytes(city_bytes)
    manifest.append(
        {
            "key": "cities",
            "filename": CITIES_FILENAME,
            "url": CITIES_URL,
            "final_url": final_url,
            "http_status": status,
            "bytes": len(city_bytes),
            "sha256": sha256_bytes(city_bytes),
            "retrieved_at": retrieved_at,
            "citation": CITIES_CITATION,
            "license": CITIES_LICENSE,
            "derived_from_bytes": len(content),
            "derived_from_sha256": sha256_bytes(content),
            "derivation": "point features with POP_MAX>0 -> name,adm0_a3,lon,lat,pop_max",
        }
    )

    write_json(
        MANIFEST_PATH,
        {
            "generated_at": retrieved_at,
            "sources": manifest,
        },
    )
    print(f"REFRESH|written|{MANIFEST_PATH}")


def latest_series(
    rows: list[dict[str, str]],
    value_column: str,
    codes: set[str],
    year_column: str = "Year",
) -> dict[str, tuple[int, float]]:
    """Return code -> (latest year, value) for codes in our 201 list."""
    out: dict[str, tuple[int, float]] = {}
    for row in rows:
        raw_code = (row.get("Code") or "").strip()
        code = CODE_ALIASES.get(raw_code, raw_code)
        if code not in codes:
            continue
        raw_value = (row.get(value_column) or "").strip()
        if not raw_value:
            continue
        try:
            value = float(raw_value)
        except ValueError:
            continue
        try:
            year = int((row.get(year_column) or "0").strip())
        except ValueError:
            year = 0
        previous = out.get(code)
        if previous is None or year > previous[0]:
            out[code] = (year, value)
    return out


def population_series(rows: list[dict[str, str]], codes: set[str]) -> dict[str, tuple[int, float]]:
    """OWID population: 2024 uses the projected column, older years the historical one."""
    out: dict[str, tuple[int, float]] = {}
    for row in rows:
        raw_code = (row.get("Code") or "").strip()
        code = CODE_ALIASES.get(raw_code, raw_code)
        if code not in codes:
            continue
        raw_value = (row.get("Population (Projected)") or "").strip() or (row.get("Population") or "").strip()
        if not raw_value:
            continue
        try:
            value = float(raw_value)
        except ValueError:
            continue
        try:
            year = int((row.get("Year") or "0").strip())
        except ValueError:
            year = 0
        if year > POPULATION_REFERENCE_YEAR:
            continue
        previous = out.get(code)
        if previous is None or year > previous[0]:
            out[code] = (year, value)
    return out


def worldbank_latest(path: Path, codes: set[str]) -> dict[str, tuple[int, float]]:
    data = read_json(path)
    if not isinstance(data, list) or len(data) < 2 or not isinstance(data[1], list):
        raise ValueError(f"unexpected World Bank JSON shape: {path}")
    out: dict[str, tuple[int, float]] = {}
    for row in data[1]:
        raw_code = (row.get("countryiso3code") or "").strip()
        code = CODE_ALIASES.get(raw_code, raw_code)
        if code not in codes:
            continue
        value = row.get("value")
        if value is None:
            continue
        try:
            year = int(row.get("date") or 0)
            numeric = float(value)
        except (TypeError, ValueError):
            continue
        previous = out.get(code)
        if previous is None or year > previous[0]:
            out[code] = (year, numeric)
    return out


def shoelace(poly: list[list[float]]) -> float:
    total = 0.0
    count = len(poly)
    for i in range(count):
        x1, y1 = poly[i][0], poly[i][1]
        x2, y2 = poly[(i + 1) % count][0], poly[(i + 1) % count][1]
        total += x1 * y2 - x2 * y1
    return total / 2.0


def true_area(polygons: list[list[list[float]]]) -> float:
    """Cos-latitude corrected area in deg^2 (same convention as the merge tool)."""
    area = 0.0
    usable = [p for p in polygons if len(p) >= 3]
    for poly in usable:
        area += abs(shoelace(poly))
    if not usable:
        return 0.0
    largest = max(usable, key=len)
    centroid_lat = sum(pt[1] for pt in largest) / len(largest)
    return area * max(0.15, math.cos(math.radians(centroid_lat)))


def point_in_polygon(x: float, y: float, poly: list[list[float]]) -> bool:
    inside = False
    count = len(poly)
    j = count - 1
    for i in range(count):
        xi, yi = poly[i][0], poly[i][1]
        xj, yj = poly[j][0], poly[j][1]
        if ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi + 1e-30) + xi):
            inside = not inside
        j = i
    return inside


def bbox_of(polygons: list[list[list[float]]]) -> tuple[float, float, float, float] | None:
    xs: list[float] = []
    ys: list[float] = []
    for poly in polygons:
        for point in poly:
            xs.append(point[0])
            ys.append(point[1])
    if not xs:
        return None
    return min(xs), min(ys), max(xs), max(ys)


def point_segment_distance(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    dx = bx - ax
    dy = by - ay
    if dx == 0.0 and dy == 0.0:
        return math.hypot(px - ax, py - ay)
    t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)
    t = max(0.0, min(1.0, t))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def polygon_distance(px: float, py: float, polygons: list[list[list[float]]]) -> float:
    best = float("inf")
    for poly in polygons:
        count = len(poly)
        for i in range(count):
            ax, ay = poly[i][0], poly[i][1]
            bx, by = poly[(i + 1) % count][0], poly[(i + 1) % count][1]
            best = min(best, point_segment_distance(px, py, ax, ay, bx, by))
    return best


def assign_cities_to_regions(
    cities: list[dict[str, Any]],
    regions: dict[str, dict[str, Any]],
) -> tuple[dict[str, list[dict[str, Any]]], dict[str, Any]]:
    """Assign each city point to the containing region; nearest within 1 deg fallback."""
    prepared: dict[str, dict[str, Any]] = {}
    for code, region in regions.items():
        bbox = bbox_of(region["polygons"])
        if bbox is None:
            continue
        prepared[code] = {
            "bbox": bbox,
            "polygons": region["polygons"],
        }

    by_region: dict[str, list[dict[str, Any]]] = {code: [] for code in regions}
    stats = {"cities_total": len(cities), "cities_assigned": 0, "cities_nearest": 0, "cities_unassigned": 0}
    for city in cities:
        lon = float(city["lon"])
        lat = float(city["lat"])
        hit = None
        for code, entry in prepared.items():
            min_x, min_y, max_x, max_y = entry["bbox"]
            if not (min_x <= lon <= max_x and min_y <= lat <= max_y):
                continue
            for poly in entry["polygons"]:
                if len(poly) >= 3 and point_in_polygon(lon, lat, poly):
                    hit = code
                    break
            if hit:
                break
        if hit is None:
            # Coastal simplification can leave a city point just outside its polygon.
            candidates: list[tuple[float, str]] = []
            for code, entry in prepared.items():
                min_x, min_y, max_x, max_y = entry["bbox"]
                if not (min_x - 1.0 <= lon <= max_x + 1.0 and min_y - 1.0 <= lat <= max_y + 1.0):
                    continue
                distance = polygon_distance(lon, lat, entry["polygons"])
                if distance <= 1.0:
                    candidates.append((distance, code))
            if candidates:
                candidates.sort(key=lambda item: (item[0], item[1]))
                hit = candidates[0][1]
                stats["cities_nearest"] += 1
            else:
                stats["cities_unassigned"] += 1
                continue
        else:
            stats["cities_assigned"] += 1
        by_region[hit].append(city)
    return by_region, stats


def build(regions_path: Path, countries_path: Path, deterministic: bool) -> tuple[dict[str, Any], dict[str, Any]]:
    country_codes = set(read_json(countries_path).keys())
    region_data = read_json(regions_path)
    overrides = read_json(OVERRIDES_PATH) if OVERRIDES_PATH.exists() else {}

    # ---------------------------------------------------------------- sources
    population_rows = read_csv_rows(RAW / SOURCES["population"]["filename"])
    population = population_series(population_rows, country_codes)
    wb_population = worldbank_latest(RAW / SOURCES["worldbank_population"]["filename"], country_codes)

    oil_prod = latest_series(read_csv_rows(RAW / SOURCES["oil_production"]["filename"]), "Oil", country_codes)
    oil_res = latest_series(read_csv_rows(RAW / SOURCES["oil_reserves"]["filename"]), "Oil", country_codes)
    coal_prod = latest_series(read_csv_rows(RAW / SOURCES["coal_production"]["filename"]), "Coal", country_codes)
    coal_res = latest_series(read_csv_rows(RAW / SOURCES["coal_reserves"]["filename"]), "Coal", country_codes)
    iron_prod = latest_series(read_csv_rows(RAW / SOURCES["iron_ore_production"]["filename"]), "Iron ore (crude ore) production", country_codes)
    iron_res = latest_series(read_csv_rows(RAW / SOURCES["iron_ore_reserves"]["filename"]), "Iron ore (crude ore) reserves", country_codes)

    mva = worldbank_latest(RAW / SOURCES["worldbank_mfg_va"]["filename"], country_codes)
    mva_share = worldbank_latest(RAW / SOURCES["worldbank_mfg_share"]["filename"], country_codes)

    # ---------------------------------------------------------------- regions geometry
    regions: dict[str, dict[str, Any]] = {}
    by_parent: dict[str, list[str]] = {}
    for code, raw_region in region_data.items():
        parent = raw_region.get("parent_country", "")
        if not parent or parent not in country_codes:
            continue
        polygons = [p for p in raw_region.get("polygons", []) if len(p) >= 3]
        if not polygons:
            continue
        regions[code] = {
            "parent": parent,
            "polygons": polygons,
            "area_deg2": true_area(polygons),
            "center_2d": raw_region.get("center_2d", [0.0, 0.0]),
        }
        by_parent.setdefault(parent, []).append(code)

    region_area_total: dict[str, float] = {}
    for parent, region_codes in by_parent.items():
        region_area_total[parent] = sum(regions[code]["area_deg2"] for code in region_codes)

    # ---------------------------------------------------------------- cities
    cities = read_csv_rows(RAW / CITIES_FILENAME)
    city_list: list[dict[str, Any]] = []
    for row in cities:
        try:
            lon = float(row["lon"])
            lat = float(row["lat"])
            pop_max = float(row["pop_max"])
        except (KeyError, TypeError, ValueError):
            continue
        if pop_max <= 0:
            continue
        city_list.append({"name": row.get("name", ""), "lon": lon, "lat": lat, "pop_max": pop_max})
    by_region, city_stats = assign_cities_to_regions(city_list, regions)

    # ---------------------------------------------------------------- country data
    countries_out: dict[str, Any] = {}
    coverage_countries: dict[str, Any] = {}
    overrides_applied: list[dict[str, Any]] = []
    warnings: list[str] = []

    def apply_override(code: str, field: str, value: Any) -> tuple[Any, int | None]:
        entry = overrides.get(code, {}).get(field)
        if not isinstance(entry, dict):
            return value, None
        if "source_url" not in entry:
            raise ValueError(f"override {code}.{field} is missing source_url")
        overrides_applied.append(
            {
                "code": code,
                "field": field,
                "value": entry.get("value"),
                "year": entry.get("year"),
                "source_url": entry.get("source_url"),
                "note": entry.get("note", ""),
            }
        )
        return entry.get("value"), int(entry["year"]) if entry.get("year") is not None else None

    for code in sorted(country_codes):
        missing_fields: list[str] = []
        years: dict[str, int | None] = {}

        pop_value = population.get(code)
        pop_year: int | None = None
        pop_source = "OWID/WPP 2024"
        if pop_value is not None:
            pop_year, pop_raw = pop_value
            pop = float(pop_raw)
            pop_source = f"OWID/WPP {pop_year}"
        else:
            pop, pop_year = apply_override(code, "population", None)
            pop_source = "manual override"
            if pop is None:
                missing_fields.append("population")
                pop = 0.0
        pop_int = int(round(pop))
        years["population"] = pop_year

        def series_value(series: dict[str, tuple[int, float]], field: str, fallback: Any = None):
            item = series.get(code)
            if item is not None:
                return item[1], item[0]
            overridden, override_year = apply_override(code, field, fallback)
            return overridden, override_year

        oil_prod_value, oil_prod_year = series_value(oil_prod, "oil.production_bbl_per_year", None)
        oil_prod_bbl = round(float(oil_prod_value) * M3_TO_BBL) if oil_prod_value is not None else 0
        if oil_prod_value is None:
            missing_fields.append("oil.production_bbl_per_year")
        years["oil.production_bbl_per_year"] = oil_prod_year

        oil_res_value, oil_res_year = series_value(oil_res, "oil.reserves_bbl", None)
        oil_res_bbl = round(float(oil_res_value) * M3_TO_BBL) if oil_res_value is not None else None
        if oil_res_value is None:
            missing_fields.append("oil.reserves_bbl")
        years["oil.reserves_bbl"] = oil_res_year

        coal_prod_value, coal_prod_year = series_value(coal_prod, "coal.production_tonnes_per_year", None)
        coal_prod_t = round(float(coal_prod_value)) if coal_prod_value is not None else 0
        if coal_prod_value is None:
            missing_fields.append("coal.production_tonnes_per_year")
        years["coal.production_tonnes_per_year"] = coal_prod_year

        coal_res_value, coal_res_year = series_value(coal_res, "coal.reserves_tonnes", None)
        coal_res_t = round(float(coal_res_value)) if coal_res_value is not None else None
        if coal_res_value is None:
            missing_fields.append("coal.reserves_tonnes")
        years["coal.reserves_tonnes"] = coal_res_year

        iron_prod_value, iron_prod_year = series_value(iron_prod, "iron_ore.production_tonnes_per_year", None)
        iron_prod_t = round(float(iron_prod_value)) if iron_prod_value is not None else 0
        if iron_prod_value is None:
            missing_fields.append("iron_ore.production_tonnes_per_year")
        years["iron_ore.production_tonnes_per_year"] = iron_prod_year

        iron_res_value, iron_res_year = series_value(iron_res, "iron_ore.reserves_tonnes", None)
        iron_res_t = round(float(iron_res_value)) if iron_res_value is not None else None
        if iron_res_value is None:
            missing_fields.append("iron_ore.reserves_tonnes")
        years["iron_ore.reserves_tonnes"] = iron_res_year

        mva_value, mva_year = series_value(mva, "manufacturing_value_added_usd", None)
        if mva_value is None:
            missing_fields.append("manufacturing_value_added_usd")
            mva_usd = None
            industry_index = None
        else:
            mva_usd = float(mva_value)
            per_capita = mva_usd / pop if pop > 0 else 0.0
            industry_index = round(max(0.0, min(1.0, per_capita / INDUSTRY_MVA_PER_CAPITA_FULL)), 4)
        years["manufacturing_value_added_usd"] = mva_year

        mva_share_value = mva_share.get(code)
        mva_share_pct = round(float(mva_share_value[1]), 2) if mva_share_value is not None else None

        cross_check = wb_population.get(code)
        if pop > 0 and cross_check is not None and cross_check[1] > 0:
            delta_pct = (pop - cross_check[1]) / cross_check[1] * 100.0
            if abs(delta_pct) > 5.0:
                warnings.append(f"{code}: OWID population differs from World Bank by {delta_pct:+.1f}%")

        countries_out[code] = {
            "population": pop_int,
            "population_year": pop_year,
            "population_source": pop_source,
            "oil": {
                "production_bbl_per_year": int(oil_prod_bbl),
                "reserves_bbl": int(oil_res_bbl) if oil_res_bbl is not None else None,
            },
            "coal": {
                "production_tonnes_per_year": int(coal_prod_t),
                "reserves_tonnes": int(coal_res_t) if coal_res_t is not None else None,
            },
            "iron_ore": {
                "production_tonnes_per_year": int(iron_prod_t),
                "reserves_tonnes": int(iron_res_t) if iron_res_t is not None else None,
            },
            "manufacturing_value_added_usd": round(mva_usd, 2) if mva_usd is not None else None,
            "manufacturing_value_added_year": mva_year,
            "manufacturing_share_pct": mva_share_pct,
            "industry_index": industry_index,
        }
        coverage_countries[code] = {
            "missing": missing_fields,
            "years": years,
        }

    # ---------------------------------------------------------------- region data
    regions_out: dict[str, Any] = {}
    region_populations: dict[str, int] = {}
    region_features: dict[str, Any] = {}
    region_warnings: list[str] = []

    for parent in sorted(by_parent.keys()):
        region_codes = sorted(by_parent[parent])
        country = countries_out[parent]
        country_pop = int(country["population"])
        area_total = region_area_total.get(parent, 0.0)

        city_totals: dict[str, float] = {}
        urban_center: dict[str, float] = {}
        for code in region_codes:
            city_totals[code] = sum(float(city["pop_max"]) for city in by_region.get(code, []))
            urban_center[code] = max((float(city["pop_max"]) for city in by_region.get(code, [])), default=0.0)

        city_sum = sum(city_totals.values())
        scale = 1.0
        if city_sum > country_pop and city_sum > 0:
            scale = country_pop / city_sum
            city_sum = float(country_pop)
            region_warnings.append(f"{parent}: city population exceeded country total; scaled by {scale:.4f}")
        residual = max(0.0, country_pop - city_sum)

        raw_pops: dict[str, float] = {}
        for code in region_codes:
            area_share = (regions[code]["area_deg2"] / area_total) if area_total > 0 else 0.0
            raw_pops[code] = city_totals[code] * scale + residual * area_share

        # Integer rounding must not break the country sum invariant: put the
        # remainder into the country's largest region.
        rounded = {code: int(round(value)) for code, value in raw_pops.items()}
        difference = country_pop - sum(rounded.values())
        if difference != 0 and region_codes:
            largest = max(region_codes, key=lambda c: regions[c]["area_deg2"])
            rounded[largest] += difference

        for code in region_codes:
            population_value = max(0, rounded[code])
            region_populations[code] = population_value
            area_share = (regions[code]["area_deg2"] / area_total) if area_total > 0 else 0.0
            region_urban = int(round(urban_center[code] * scale))
            regions_out[code] = {
                "parent_country": parent,
                "population": population_value,
                "population_share": round(population_value / country_pop, 6) if country_pop > 0 else 0.0,
                "area_deg2": round(regions[code]["area_deg2"], 4),
                "urban_center_pop": region_urban,
                "resource_share": {
                    "oil": round(area_share, 6) if country["oil"]["production_bbl_per_year"] > 0 else 0.0,
                    "coal": round(area_share, 6) if country["coal"]["production_tonnes_per_year"] > 0 else 0.0,
                    "iron_ore": round(area_share, 6) if country["iron_ore"]["production_tonnes_per_year"] > 0 else 0.0,
                },
                "resource_hints": {
                    "oil": int(area_share >= 0.25) * 2 if country["oil"]["production_bbl_per_year"] > 0 else 0,
                    "coal": int(area_share >= 0.25) * 2 if country["coal"]["production_tonnes_per_year"] > 0 else 0,
                    "iron_ore": int(area_share >= 0.25) * 2 if country["iron_ore"]["production_tonnes_per_year"] > 0 else 0,
                },
            }
            region_features[code] = {
                "urban_center_pop": region_urban,
                # H2 stays inert until real geo-coded mine/industry sites exist.
                "sites": 0,
            }

    # ---------------------------------------------------------------- meta / coverage
    # Derive reference years from the parsed series (max year actually used).
    reference_years: dict[str, int | None] = {}
    for key, series in (
        ("population", population),
        ("oil_production", oil_prod),
        ("oil_reserves", oil_res),
        ("coal_production", coal_prod),
        ("coal_reserves", coal_res),
        ("iron_ore_production", iron_prod),
        ("iron_ore_reserves", iron_res),
        ("worldbank_mfg_va", mva),
        ("worldbank_mfg_share", mva_share),
    ):
        reference_years[key] = max((item[0] for item in series.values()), default=None)
    reference_years["oil_production_bbl"] = reference_years["oil_production"]
    reference_years["oil_reserves_bbl"] = reference_years["oil_reserves"]

    manifest = read_json(MANIFEST_PATH) if MANIFEST_PATH.exists() else {"sources": []}
    generated_at = (
        str(max((entry.get("retrieved_at", "") for entry in manifest.get("sources", [])), default=""))
        if deterministic
        else utc_now()
    )

    region_basis = {
        "file": regions_path.name,
        "count": len(region_data),
        "sha256": sha256_bytes(regions_path.read_bytes()),
        "area_note": "cos-latitude corrected shoelace, largest-polygon centroid",
    }

    world_max_production = {
        "oil_bbl_per_year": max((c["oil"]["production_bbl_per_year"] for c in countries_out.values()), default=0),
        "coal_tonnes_per_year": max((c["coal"]["production_tonnes_per_year"] for c in countries_out.values()), default=0),
        "iron_ore_tonnes_per_year": max((c["iron_ore"]["production_tonnes_per_year"] for c in countries_out.values()), default=0),
    }
    world_total_production = {
        "oil_bbl_per_year": sum(c["oil"]["production_bbl_per_year"] for c in countries_out.values()),
        "coal_tonnes_per_year": sum(c["coal"]["production_tonnes_per_year"] for c in countries_out.values()),
        "iron_ore_tonnes_per_year": sum(c["iron_ore"]["production_tonnes_per_year"] for c in countries_out.values()),
    }

    stats = {
        "meta": {
            "schema_version": SCHEMA_VERSION,
            "generated_at": generated_at,
            "reference_year": reference_years.get("population"),
            "reference_years": {key: value for key, value in reference_years.items() if value is not None},
            "sources": {
                key: {
                    "citation": source["citation"],
                    "license": source["license"],
                    "url": source["url"],
                }
                for key, source in SOURCES.items()
            }
            | {
                "cities": {
                    "citation": CITIES_CITATION,
                    "license": CITIES_LICENSE,
                    "url": CITIES_URL,
                }
            },
            "region_basis": region_basis,
            "world_max_production": world_max_production,
            "world_total_production": world_total_production,
            "units": {
                "population": "persons",
                "oil.production_bbl_per_year": "barrels per year",
                "oil.reserves_bbl": "barrels",
                "coal.production_tonnes_per_year": "metric tonnes per year",
                "coal.reserves_tonnes": "metric tonnes",
                "iron_ore.production_tonnes_per_year": "metric tonnes (crude ore) per year",
                "iron_ore.reserves_tonnes": "metric tonnes (crude ore)",
                "manufacturing_value_added_usd": "current US$ (per-country year in manufacturing_value_added_year)",
                "industry_index": "ordinal 0..1, MVA per capita / 10000",
                "region.area_deg2": "cos-latitude corrected square degrees",
            },
            "conversions": {
                "oil_m3_to_bbl": M3_TO_BBL,
                "industry_mva_per_capita_full": INDUSTRY_MVA_PER_CAPITA_FULL,
            },
            "coverage_report": "coverage_report.json",
            "hooks": {
                "population": "region_populations.json",
                "features": "region_features.json",
                "population_hook_min": POP_HOOK_MIN,
                "urban_center_min": URBAN_CENTER_MIN,
            },
            "notes": [
                "Region populations are city-seeded (Natural Earth POP_MAX) plus an area-share residual; country sums are exact.",
                "urban_center_pop is the largest assigned city's POP_MAX; H1c requires population >= 250k AND urban_center_pop >= 250k.",
                "resource_share distributes a country's production across its regions by area; economy aggregates per country in B1.",
                "sites is 0 for every region in B1: no geo-coded mine/industry site dataset yet (H2 stays inert).",
            ],
        },
        "countries": countries_out,
        "regions": regions_out,
    }

    coverage = {
        "generated_at": generated_at,
        "schema_version": SCHEMA_VERSION,
        "summary": {
            "countries_expected": len(country_codes),
            "countries_present": len(countries_out),
            "regions_expected": len(region_data),
            "regions_present": len(regions_out),
            "countries_with_population": sum(1 for c in countries_out.values() if c["population"] > 0),
            "regions_with_population": sum(1 for r in regions_out.values() if r["population"] > 0),
            "cities": city_stats,
        },
        "reference_years": stats["meta"]["reference_years"],
        "field_coverage": {
            field: {
                "countries_with_value": sum(
                    1
                    for code in country_codes
                    if _field_present(stats, code, field)
                ),
                "countries_missing": sorted(
                    code for code in country_codes if not _field_present(stats, code, field)
                ),
            }
            for field in FIELDS
        },
        "countries": coverage_countries,
        "overrides_applied": overrides_applied,
        "warnings": warnings + region_warnings,
        "city_assignment": city_stats,
    }

    return stats, coverage


def _field_present(stats: dict[str, Any], code: str, field: str) -> bool:
    country = stats["countries"].get(code)
    if country is None:
        return False
    if "." not in field:
        return country.get(field) is not None
    first, second = field.split(".", 1)
    node = country.get(first)
    if not isinstance(node, dict):
        return False
    return node.get(second) is not None


def validate(stats: dict[str, Any], coverage: dict[str, Any], countries_path: Path, regions_path: Path) -> list[str]:
    errors: list[str] = []
    country_codes = set(read_json(countries_path).keys())
    region_data = read_json(regions_path)
    stats_countries = stats.get("countries", {})
    stats_regions = stats.get("regions", {})

    if set(stats_countries.keys()) != country_codes:
        errors.append(f"country key mismatch: missing={sorted(country_codes - set(stats_countries))} extra={sorted(set(stats_countries) - country_codes)}")
    if set(stats_regions.keys()) != set(region_data.keys()):
        errors.append(f"region key mismatch: missing={len(set(region_data) - set(stats_regions))} extra={len(set(stats_regions) - set(region_data))}")

    regions_by_parent: dict[str, list[str]] = {}
    for code, region in stats_regions.items():
        parent = region.get("parent_country", "")
        if parent not in stats_countries:
            errors.append(f"region {code} has unknown parent {parent}")
        regions_by_parent.setdefault(parent, []).append(code)

    for code, country in stats_countries.items():
        population = country.get("population")
        if not isinstance(population, int):
            errors.append(f"{code}: population is not an int")
            continue
        if population < 0:
            errors.append(f"{code}: negative population")
        region_codes = regions_by_parent.get(code, [])
        if not region_codes:
            errors.append(f"{code}: no regions")
            continue
        region_sum = sum(stats_regions[region_code]["population"] for region_code in region_codes)
        if region_sum != population:
            errors.append(f"{code}: region sum {region_sum} != country population {population}")
        for field in ("oil", "coal", "iron_ore"):
            node = country.get(field, {})
            for key, value in node.items():
                if value is not None and value < 0:
                    errors.append(f"{code}.{field}.{key}: negative value")
    for code, region in stats_regions.items():
        if region.get("population", 0) < 0:
            errors.append(f"region {code}: negative population")
        if region.get("urban_center_pop", 0) < 0:
            errors.append(f"region {code}: negative urban center")
        if not (0.0 <= region.get("population_share", 0.0) <= 1.000001):
            errors.append(f"region {code}: population_share out of range")

    if coverage.get("summary", {}).get("regions_present") != len(region_data):
        errors.append("coverage summary region count mismatch")
    return errors


def print_summary(stats: dict[str, Any], coverage: dict[str, Any], errors: list[str]) -> None:
    summary = coverage.get("summary", {})
    print(
        "STATS|countries=", summary.get("countries_present"),
        "|regions=", summary.get("regions_present"),
        "|countries_with_population=", summary.get("countries_with_population"),
        "|regions_with_population=", summary.get("regions_with_population"),
        sep="",
    )
    print(
        "STATS|population_hook_min=", POP_HOOK_MIN,
        "|urban_center_min=", URBAN_CENTER_MIN,
        "|reference_years=", json.dumps(stats["meta"].get("reference_years", {}), sort_keys=True),
        sep="",
    )
    print(
        "STATS|h1c_regions=",
        sum(
            1
            for region in stats["regions"].values()
            if region["population"] >= POP_HOOK_MIN and region["urban_center_pop"] >= URBAN_CENTER_MIN
        ),
        "|h1_regions=",
        sum(1 for region in stats["regions"].values() if region["population"] >= POP_HOOK_MIN),
        sep="",
    )
    for warning in coverage.get("warnings", [])[:20]:
        print("COVERAGE|WARN|" + warning)
    if len(coverage.get("warnings", [])) > 20:
        print(f"COVERAGE|WARN|... {len(coverage['warnings']) - 20} more")
    for error in errors:
        print("COVERAGE|ERROR|" + error)
    print("COVERAGE|" + ("PASS" if not errors else "FAIL"))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh", action="store_true", help="re-download raw snapshots before building")
    parser.add_argument("--check", action="store_true", help="build in memory and validate; write nothing")
    parser.add_argument("--deterministic", action="store_true", help="use the manifest timestamp instead of now")
    parser.add_argument("--countries", type=Path, default=COUNTRIES_PATH)
    parser.add_argument("--regions", type=Path, default=REGIONS_PATH)
    parser.add_argument("--out-dir", type=Path, default=ASSETS,
                        help="output directory (default: assets/); use a scratch dir for candidate datasets")
    args = parser.parse_args()

    if args.refresh:
        refresh_sources()

    required = [RAW / source["filename"] for source in SOURCES.values()] + [RAW / CITIES_FILENAME]
    missing = [str(path) for path in required if not path.exists()]
    if missing:
        print("STATS|MISSING_RAW|" + "|".join(missing))
        print("Run: python generate_world_stats.py --refresh")
        return 1

    stats, coverage = build(args.regions, args.countries, args.deterministic)
    errors = validate(stats, coverage, args.countries, args.regions)
    print_summary(stats, coverage, errors)

    if args.check:
        return 0 if not errors else 1

    if errors:
        print("STATS|REFUSING_TO_WRITE|validation failed")
        return 1

    out_dir: Path = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)
    write_json(out_dir / "world_stats.json", stats)
    write_json(out_dir / "coverage_report.json", coverage)
    write_json(out_dir / "region_populations.json", {code: region["population"] for code, region in stats["regions"].items()})
    write_json(out_dir / "region_features.json", {code: {"urban_center_pop": region["urban_center_pop"], "sites": 0} for code, region in stats["regions"].items()})
    print("STATS|WROTE|" + ",".join(str(out_dir / name) for name in ("world_stats.json", "coverage_report.json", "region_populations.json", "region_features.json")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
