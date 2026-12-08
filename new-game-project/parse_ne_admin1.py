#!/usr/bin/env python3
"""parse_ne_admin1.py — D16 Leg 1 Natural Earth admin-1 parser.

Parses Natural Earth 1:10m admin-1 states/provinces (public domain) into the
project's geographic lon/lat region schema:

    {
      "XXX-n": {
        "id": "XXX-n",
        "name": "<Natural Earth name>",
        "parent_country": "XXX",
        "center_2d": [lon, lat],
        "polygons": [ [[lon, lat], ...], ... ]
      }
    }

This is a PROVISIONAL parser: it is deliberately not wired into game loading.
The default output path is uncommitted and non-authoritative; Leg 2 (merge
criteria + gated regeneration) decides the final region set.

Source snapshots live in assets/data_sources/raw/.  The 1:10m admin-1 file is
~40.7 MB and is kept uncommitted (gitignored) with its URL and SHA-256 in
raw/MANIFEST.json.  The 1:50m admin-1 file is a 294-feature cartographic subset
covering only 9 countries, so it cannot satisfy the 201-country coverage rule;
it is committed for comparison but is not a valid source for the game.

Usage (from new-game-project/):
    python parse_ne_admin1.py                 # build + write provisional JSON
    python parse_ne_admin1.py --check         # validate only, no writes
    python parse_ne_admin1.py --scale 50m     # survey/debug; coverage check fails
    python parse_ne_admin1.py --hole-mode drop --out <path>

Conventions: 5 decimal places, lon/lat degrees (+Y = north), rings are not
closed (the renderers close them), inner rings (enclave holes) are dropped by
default.  See docs/b1-d16-leg1-survey.md for the hole survey and the keyhole
recommendation for Leg 2.
"""

import argparse
import collections
import hashlib
import json
import math
import re
import sys
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent
RAW_DIR = PROJECT_ROOT / "assets" / "data_sources" / "raw"
MANIFEST_PATH = RAW_DIR / "MANIFEST.json"
COUNTRY_PATH = PROJECT_ROOT / "assets" / "world_regions.json"
PROVISIONAL_DIR = PROJECT_ROOT / "assets" / "data_sources" / "provisional"
DEFAULT_OUT = PROVISIONAL_DIR / "ne_admin1_regions.json"
DEFAULT_HOLE_MODE = "drop"
COORD_DECIMALS = 5
VALID_SCALES = ("10m", "50m")
REGION_ID_RE = re.compile(r"^[A-Z]{3}-\d+$")

# Natural Earth admin-0 units that are territories/dependencies of a project
# country.  Keys are NE ADM0_A3; values are the project ISO-3 code.  This mirrors
# the TERRITORY_PARENTS policy of parse_svg_v2.js (dependencies were merged into
# their parent in the existing dataset), extended to the Australian/other
# dependencies that the old SVG did not contain.
DEPENDENCY_PARENT = {
    "ABW": "NLD", "AIA": "GBR", "ALD": "FIN", "ASM": "USA", "ATC": "AUS",
    "ATF": "FRA", "BES": "NLD", "BLM": "FRA", "BMU": "GBR", "CLP": "FRA",
    "COK": "NZL", "CSI": "AUS", "CUW": "NLD", "CYM": "GBR", "FLK": "GBR",
    "FRO": "DNK", "GGY": "GBR", "GIB": "GBR", "GLP": "FRA", "GRL": "DNK",
    "GUF": "FRA", "GUM": "USA", "HKG": "CHN", "HMD": "AUS", "IMN": "GBR",
    "IOA": "AUS", "IOT": "GBR", "JEY": "GBR", "MAC": "CHN", "MAF": "FRA",
    "MNP": "USA", "MSR": "GBR", "MTQ": "FRA", "MYT": "FRA", "NCL": "FRA",
    "NFK": "AUS", "NIU": "NZL", "PCN": "GBR", "PRI": "USA", "PYF": "FRA",
    "REU": "FRA", "SGS": "GBR", "SHN": "GBR", "SJM": "NOR", "SPM": "FRA",
    "SXM": "NLD", "TCA": "GBR", "TKL": "NZL", "UMI": "USA", "VGB": "GBR",
    "VIR": "USA", "WLF": "FRA",
}

# NE ADM0_A3 values whose ISO_A3 is the project code (or a project alias).
CODE_ALIASES = {
    "SDS": "SSD",  # S. Sudan: NE ADM0_A3=SDS, ISO_A3=SSD
    "PSX": "PSE",  # Palestine: NE ADM0_A3=PSX, ISO_A3=PSE
}

# Units present in NE admin-1 that have no project counterpart.  They are
# excluded from the region output (they are not one of the 201 countries and
# would require a political/ownership decision).  Each exclusion is reported.
EXCLUDED_CODES = {
    "TUV": "Tuvalu is absent from the project's 201-country list; adding it is a country-list decision, not D16.",
    "ESB": "Dhekelia — UK sovereign base area on Cyprus; no project country code.",
    "WSB": "Akrotiri — UK sovereign base area on Cyprus; no project country code.",
    "USG": "USNB Guantanamo Bay — lease; no project country code.",
    "KAB": "Baikonur — lease (Kazakhstan/Russia); no project country code.",
    "PGA": "Spratly Islands — disputed, no project country code.",
}

GEOMETRY_TYPES = ("Polygon", "MultiPolygon")


def load_json(path):
    with open(path, "r", encoding="utf-8") as handle:
        return json.load(handle)


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_manifest():
    if not MANIFEST_PATH.exists():
        return {}
    try:
        manifest = load_json(MANIFEST_PATH)
    except (OSError, json.JSONDecodeError):
        return {}
    return {entry.get("filename"): entry for entry in manifest.get("sources", []) if entry.get("filename")}


def map_parent(adm0_a3, project_codes):
    """Return (project_code, rule) or (None, reason). Never guesses."""
    if not adm0_a3:
        return None, "missing adm0_a3"
    if adm0_a3 in EXCLUDED_CODES:
        return None, "excluded"
    if adm0_a3 in CODE_ALIASES:
        return CODE_ALIASES[adm0_a3], "alias"
    if adm0_a3 in DEPENDENCY_PARENT:
        return DEPENDENCY_PARENT[adm0_a3], "dependency"
    if adm0_a3 in project_codes:
        return adm0_a3, "identity"
    return None, "unmapped"


def feature_name(props):
    for key in ("name_en", "name", "name_local"):
        value = (props.get(key) or "").strip()
        if value:
            return value
    note = (props.get("note") or "").strip()
    if note:
        return note
    return "%s minor unit (%s)" % (props.get("adm0_a3", "???"), props.get("adm1_code", "?"))


def ring_is_usable(ring):
    """At least 3 distinct vertices and non-zero shoelace area."""
    if len(ring) < 3:
        return False
    if len({(point[0], point[1]) for point in ring}) < 3:
        return False
    area = polygon_signed_area(ring)
    return abs(area) > 1e-12


def polygon_signed_area(ring):
    total = 0.0
    count = len(ring)
    for index in range(count):
        x1, y1 = ring[index]
        x2, y2 = ring[(index + 1) % count]
        total += x1 * y2 - x2 * y1
    return total * 0.5


def strip_ring(ring):
    """Remove the GeoJSON closing vertex, consecutive duplicates, and round."""
    points = []
    for point in ring:
        lon = round(float(point[0]), COORD_DECIMALS)
        lat = round(float(point[1]), COORD_DECIMALS)
        if lon == 0.0:
            lon = 0.0
        if lat == 0.0:
            lat = 0.0
        if not points or points[-1] != [lon, lat]:
            points.append([lon, lat])
    if len(points) > 1 and points[0] == points[-1]:
        points.pop()
    # Rounding can create a duplicate immediately before the first point.
    while len(points) > 1 and points[-1] == points[0]:
        points.pop()
    return points


def geometry_rings(geometry, hole_mode):
    """Flatten a Polygon/MultiPolygon into schema rings; return (rings, holes_dropped)."""
    rings = []
    holes_dropped = 0
    if geometry.get("type") == "Polygon":
        polygons = [geometry.get("coordinates", [])]
    elif geometry.get("type") == "MultiPolygon":
        polygons = geometry.get("coordinates", [])
    else:
        return rings, holes_dropped
    for polygon in polygons:
        if not polygon:
            continue
        outer = strip_ring(polygon[0])
        if ring_is_usable(outer):
            rings.append(outer)
        if hole_mode == "drop":
            holes_dropped += max(0, len(polygon) - 1)
        else:
            raise ValueError("unsupported hole mode: %s" % hole_mode)
    return rings, holes_dropped


def ring_area(ring):
    area = abs(polygon_signed_area(ring))
    mean_lat = sum(point[1] for point in ring) / len(ring)
    return area * math.cos(math.radians(mean_lat))


def center_of_largest_ring(rings):
    """Area centroid of the largest ring; vertex mean for dateline-spanning rings."""
    largest = max(rings, key=ring_area)
    xs = [point[0] for point in largest]
    # Antarctica's polar ring spans the -180..180 seam. Its shoelace centroid is
    # the dateline, not the continent; use the vertex mean there.
    if max(xs) - min(xs) > 180.0:
        lon = sum(xs) / len(xs)
        lat = sum(point[1] for point in largest) / len(largest)
    else:
        signed = polygon_signed_area(largest)
        if abs(signed) < 1e-12:
            lon = sum(xs) / len(xs)
            lat = sum(point[1] for point in largest) / len(largest)
        else:
            cx = 0.0
            cy = 0.0
            count = len(largest)
            for index in range(count):
                x1, y1 = largest[index]
                x2, y2 = largest[(index + 1) % count]
                cross = x1 * y2 - x2 * y1
                cx += (x1 + x2) * cross
                cy += (y1 + y2) * cross
            factor = 1.0 / (6.0 * signed)
            lon = cx * factor
            lat = cy * factor
    lon = ((lon + 180.0) % 360.0) - 180.0
    return [round(lon, COORD_DECIMALS) or 0.0, round(lat, COORD_DECIMALS) or 0.0]


def admin1_path(scale):
    return RAW_DIR / ("ne_%s_admin_1_states_provinces.geojson" % scale)


def admin0_path(scale):
    return RAW_DIR / ("ne_%s_admin_0_countries.geojson" % scale)


def build_dataset(scale, hole_mode):
    project = load_json(COUNTRY_PATH)
    project_codes = set(project)
    source_path = admin1_path(scale)
    if not source_path.exists():
        raise FileNotFoundError(
            "missing %s; download it from the URL in raw/MANIFEST.json "
            "(it is too large to commit)" % source_path
        )
    geojson = load_json(source_path)
    features = geojson.get("features", [])

    stats = {
        "scale": scale,
        "source": source_path.name,
        "features": len(features),
        "polygons": 0,
        "rings": 0,
        "holes_dropped": 0,
        "features_with_holes": 0,
        "named": 0,
        "unnamed": 0,
        "degenerate_rings_dropped": 0,
        "unmapped_features": 0,
        "unmapped_codes": collections.Counter(),
        "mapped_codes": collections.Counter(),
        "per_country": collections.Counter(),
        "features_by_rule": collections.Counter(),
    }
    resolved = []
    for feature in features:
        properties = feature.get("properties", {})
        geometry = feature.get("geometry") or {}
        if geometry.get("type") not in GEOMETRY_TYPES:
            stats["degenerate_rings_dropped"] += 1
            continue
        adm0_a3 = properties.get("adm0_a3")
        parent, rule = map_parent(adm0_a3, project_codes)
        if parent is None:
            if rule == "excluded":
                continue
            stats["unmapped_features"] += 1
            stats["unmapped_codes"][str(adm0_a3)] += 1
            continue
        rings, holes_dropped = geometry_rings(geometry, hole_mode)
        stats["holes_dropped"] += holes_dropped
        if holes_dropped:
            stats["features_with_holes"] += 1
        if not rings:
            stats["degenerate_rings_dropped"] += 1
            continue
        name = feature_name(properties).strip()
        if (properties.get("name") or "").strip() or (properties.get("name_en") or "").strip():
            stats["named"] += 1
        else:
            stats["unnamed"] += 1
        stats["features_by_rule"][rule] += 1
        stats["mapped_codes"][adm0_a3] += 1
        stats["per_country"][parent] += 1
        stats["polygons"] += 1 if geometry.get("type") == "Polygon" else len(geometry.get("coordinates", []))
        stats["rings"] += len(rings)
        sort_key = str(properties.get("adm1_code") or properties.get("ne_id") or properties.get("gn_id") or "")
        resolved.append({
            "parent": parent,
            "sort_key": sort_key,
            "name": name,
            "center": center_of_largest_ring(rings),
            "polygons": rings,
            "adm1_code": properties.get("adm1_code"),
            "adm0_a3": adm0_a3,
        })

    resolved.sort(key=lambda item: (item["parent"], item["sort_key"], item["name"]))
    regions = {}
    counters = collections.Counter()
    for item in resolved:
        counters[item["parent"]] += 1
        region_id = "%s-%d" % (item["parent"], counters[item["parent"]])
        regions[region_id] = {
            "id": region_id,
            "name": item["name"],
            "parent_country": item["parent"],
            "center_2d": item["center"],
            "polygons": item["polygons"],
        }
    stats["regions"] = len(regions)
    stats["missing_projects"] = sorted(project_codes - set(counters))
    stats["extra_projects"] = sorted(set(counters) - project_codes)
    stats["regions_per_country"] = counters
    return regions, stats


def validate(regions, stats, project_codes):
    errors = []
    warnings = []
    if not regions:
        errors.append("no regions produced")
        return errors, warnings
    seen_ids = set()
    for region_id, region in regions.items():
        if set(region) != {"id", "name", "parent_country", "center_2d", "polygons"}:
            errors.append("%s has unexpected schema keys: %s" % (region_id, sorted(region)))
        if region.get("id") != region_id:
            errors.append("%s id field mismatch" % region_id)
        if not REGION_ID_RE.match(region_id):
            errors.append("%s does not match XXX-n" % region_id)
        if region_id in seen_ids:
            errors.append("duplicate id %s" % region_id)
        seen_ids.add(region_id)
        parent = region.get("parent_country")
        if parent not in project_codes:
            errors.append("%s maps to %r, not one of the 201" % (region_id, parent))
        name = region.get("name")
        if not isinstance(name, str) or not name.strip():
            errors.append("%s has an empty name" % region_id)
        center = region.get("center_2d")
        if not (isinstance(center, list) and len(center) == 2):
            errors.append("%s center_2d is not [lon, lat]" % region_id)
        elif not (-180.0 <= center[0] <= 180.0 and -90.0 <= center[1] <= 90.0):
            errors.append("%s center_2d out of range: %s" % (region_id, center))
        polygons = region.get("polygons")
        if not isinstance(polygons, list) or not polygons:
            errors.append("%s has no polygons" % region_id)
            continue
        for ring_index, ring in enumerate(polygons):
            if not isinstance(ring, list) or len(ring) < 3:
                errors.append("%s ring %d has <3 points" % (region_id, ring_index))
                continue
            previous = None
            for point in ring:
                if not (isinstance(point, list) and len(point) == 2):
                    errors.append("%s ring %d has a malformed point" % (region_id, ring_index))
                    break
                lon, lat = point
                if not (-180.0 <= lon <= 180.0 and -90.0 <= lat <= 90.0):
                    errors.append("%s ring %d has an out-of-range point %s" % (region_id, ring_index, point))
                if previous == point:
                    errors.append("%s ring %d has a consecutive duplicate point" % (region_id, ring_index))
                previous = point
    missing = sorted(project_codes - set(stats["regions_per_country"]))
    if missing:
        errors.append("countries with no region: %s" % ",".join(missing))
    extra = sorted(set(stats["regions_per_country"]) - project_codes)
    if extra:
        errors.append("regions mapped outside the 201: %s" % ",".join(extra))
    if stats["unmapped_codes"]:
        errors.append("admin-1 codes with no mapping and no exclusion: %s" % dict(stats["unmapped_codes"]))
    if stats["scale"] == "50m":
        errors.append(
            "50m admin-1 is a 294-feature/9-country subset, not a global source; "
            "only 10m can satisfy 201-country coverage"
        )
    # Informational warnings, not failures.
    if stats["unnamed"]:
        warnings.append("%d feature(s) had no NE name; a note/code fallback was used" % stats["unnamed"])
    if stats["features_with_holes"]:
        warnings.append("%d feature(s) had %d inner ring(s); holes are dropped in this provisional output"
                        % (stats["features_with_holes"], stats["holes_dropped"]))
    if stats["degenerate_rings_dropped"]:
        warnings.append("%d degenerate geometry/ring(s) dropped" % stats["degenerate_rings_dropped"])
    return errors, warnings


def verify_snapshots(scale):
    """Check SHA-256 of the raw files that are present against MANIFEST entries."""
    manifest = load_manifest()
    problems = []
    checked = []
    for path in (admin1_path(scale), admin0_path(scale)):
        entry = manifest.get(path.name)
        if not path.exists():
            problems.append("missing snapshot %s" % path)
            continue
        if not entry:
            problems.append("no MANIFEST entry for %s" % path.name)
            continue
        actual = sha256_file(path)
        if entry.get("sha256") != actual:
            problems.append("SHA-256 mismatch for %s: manifest %s, actual %s"
                            % (path.name, entry.get("sha256"), actual))
        else:
            checked.append(path.name)
    return problems, checked


def print_stats(stats):
    print("NEADMIN1|SCALE|%s|source=%s|features=%d|regions=%d|polygons=%d|rings=%d"
          % (stats["scale"], stats["source"], stats["features"], stats["regions"],
             stats["polygons"], stats["rings"]))
    print("NEADMIN1|HOLES|features_with_holes=%d|holes_dropped=%d"
          % (stats["features_with_holes"], stats["holes_dropped"]))
    print("NEADMIN1|NAMES|named=%d|unnamed=%d" % (stats["named"], stats["unnamed"]))
    print("NEADMIN1|MAPPING|identity=%d|alias=%d|dependency=%d|excluded_codes=%d|unmapped_features=%d"
          % (stats["features_by_rule"].get("identity", 0),
             stats["features_by_rule"].get("alias", 0),
             stats["features_by_rule"].get("dependency", 0),
             len(EXCLUDED_CODES), stats["unmapped_features"]))
    print("NEADMIN1|COVERAGE|projects=%d/201|missing=%s"
          % (len(stats["regions_per_country"]), ",".join(stats["missing_projects"]) or "none"))
    top = stats["regions_per_country"].most_common(10)
    bottom = sorted(stats["regions_per_country"].items(), key=lambda item: (item[1], item[0]))[:10]
    print("NEADMIN1|TOP|" + ",".join("%s:%d" % item for item in top))
    print("NEADMIN1|BOTTOM|" + ",".join("%s:%d" % item for item in bottom))


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--scale", choices=VALID_SCALES, default="10m",
                        help="Natural Earth scale (default 10m; 50m is not a global source)")
    parser.add_argument("--hole-mode", choices=("drop",), default=DEFAULT_HOLE_MODE,
                        help="inner-ring handling (drop = provisional; keyhole is recommended for Leg 2)")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help="provisional output path (default: assets/data_sources/provisional/ne_admin1_regions.json)")
    parser.add_argument("--check", action="store_true",
                        help="validate inputs and the generated schema without writing")
    args = parser.parse_args()

    project_codes = set(load_json(COUNTRY_PATH))
    try:
        regions, stats = build_dataset(args.scale, args.hole_mode)
    except (FileNotFoundError, ValueError) as error:
        print("NEADMIN1|CHECK|FAIL|%s" % error, file=sys.stderr)
        return 1

    errors, warnings = validate(regions, stats, project_codes)
    manifest_problems, checked = verify_snapshots(args.scale)
    # A bad/missing admin-1 snapshot is a hard failure; admin-0 is survey-only, so
    # its absence is reported but does not block a schema/coverage check.
    critical_snapshot_problems = [problem for problem in manifest_problems if "admin_1" in problem]
    errors.extend(critical_snapshot_problems)

    print_stats(stats)
    for warning in warnings:
        print("NEADMIN1|WARN|%s" % warning)
    for problem in manifest_problems:
        if problem not in critical_snapshot_problems:
            print("NEADMIN1|WARN|%s" % problem)
    print("NEADMIN1|SNAPSHOTS|verified=%s" % (",".join(checked) or "none"))

    if errors:
        for error in errors:
            print("NEADMIN1|ERROR|%s" % error)
        print("NEADMIN1|CHECK|FAIL|errors=%d" % len(errors))
        return 1

    print("NEADMIN1|CHECK|OK|regions=%d|projects=%d/201" % (len(regions), len(stats["regions_per_country"])))
    if args.check:
        return 0

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as handle:
        json.dump(regions, handle, ensure_ascii=False, indent=1)
        handle.write("\n")
    print("NEADMIN1|WROTE|%s|regions=%d" % (args.out, len(regions)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
