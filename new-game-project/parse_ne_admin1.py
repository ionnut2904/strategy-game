#!/usr/bin/env python3
"""parse_ne_admin1.py — D16 Natural Earth admin-1 parser (Leg 1 survey + Leg 2a keyhole).

Parses Natural Earth 1:10m admin-1 states/provinces (public domain) into the
project's geographic lon/lat region schema:

    {
      "XXX-n": {
        "id": "XXX-n",
        "name": "<Natural Earth name, with the KAS project override>",
        "parent_country": "XXX",
        "center_2d": [lon, lat],
        "polygons": [ [[lon, lat], ...], ... ]
      }
    }

This is a PROVISIONAL parser: it is deliberately not wired into game loading.
The default output path is uncommitted and non-authoritative; Leg 2b (gated
regeneration) decides the final region set.

Hole policy (D16 Checkpoint 1, 2026-12-08): inner rings (enclave holes) with a
true (cos-latitude corrected) area >= HOLE_MIN_TRUE_AREA_DEG2 are joined to the
outer ring as a zero-width keyhole slit, so the project's per-ring fill and
point-in-polygon correctly exclude the enclave.  Smaller "sub-pixel" holes are
dropped into the host fill (the pixel-path cleanup at 8192x4096 would erase
their slits anyway; see docs/b1-d16-leg2a-analysis.md).  The bridge search is
visibility-tested: MOZ Niassa and BEL Flemish Brabant, which defeated the
Leg-1 nearest-point bridge, are repaired by searching candidate slit vertices.

Source snapshots live in assets/data_sources/raw/.  The 1:10m admin-1 file is
~40.7 MB and is kept uncommitted (gitignored) with its URL and SHA-256 in
raw/MANIFEST.json.  The 1:50m admin-1 file is a 294-feature cartographic subset
covering only 9 countries, so it cannot satisfy the 201-country coverage rule;
it is committed for comparison but is not a valid source for the game.

Usage (from new-game-project/):
    python parse_ne_admin1.py                 # build + write provisional JSON (keyhole)
    python parse_ne_admin1.py --check         # validate only, no writes
    python parse_ne_admin1.py --scale 50m     # survey/debug; coverage check fails
    python parse_ne_admin1.py --hole-mode drop --out <path>
    python parse_ne_admin1.py --check --hole-min-area 0   # diagnostic: keyhole every hole

Conventions: 5 decimal places, lon/lat degrees (+Y = north), rings are not
closed (the renderers close them).  See docs/b1-d16-leg1-survey.md for the hole
survey and docs/b1-d16-leg2a-analysis.md for the keyhole implementation results.
"""

import argparse
import collections
import hashlib
import json
import math
import re
import sys
from pathlib import Path

# Windows consoles default to the locale code page (e.g. cp1252); NE region
# names contain Unicode (e.g. "Araba / Álava"). Force UTF-8 stdout so --check
# and the stats print never crash on non-ASCII names in any console.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

PROJECT_ROOT = Path(__file__).resolve().parent
RAW_DIR = PROJECT_ROOT / "assets" / "data_sources" / "raw"
MANIFEST_PATH = RAW_DIR / "MANIFEST.json"
COUNTRY_PATH = PROJECT_ROOT / "assets" / "world_regions.json"
PROVISIONAL_DIR = PROJECT_ROOT / "assets" / "data_sources" / "provisional"
DEFAULT_OUT = PROVISIONAL_DIR / "ne_admin1_regions.json"
COORD_DECIMALS = 5
VALID_SCALES = ("10m", "50m")
REGION_ID_RE = re.compile(r"^[A-Z]{3}-\d+$")

HOLE_MODE_DROP = "drop"
HOLE_MODE_KEYHOLE = "keyhole"
HOLE_MODES = (HOLE_MODE_DROP, HOLE_MODE_KEYHOLE)
DEFAULT_HOLE_MODE = HOLE_MODE_KEYHOLE

# D16 Checkpoint 1 hole policy: inner rings at or above this true (cos-lat)
# area become keyhole slits; smaller ones are dropped into the host fill.
# 0.01 deg^2 is roughly a 2.3-pixel-wide feature on the 8192x4096 texture.
HOLE_MIN_TRUE_AREA_DEG2 = 0.01

# Bridge search limits (AGENTS.md: thresholds are named constants, not magic
# numbers at call sites).
BRIDGE_PIN_LIMIT = 8              # hole vertices tried as slit anchors (max-lon first)
BRIDGE_TARGET_LIMIT = 64          # ring vertices tried per pin (nearest first)
BRIDGE_EXHAUSTIVE_PIN_LIMIT = 32  # phase-2 fallback: more pins before giving up
BRIDGE_EPS = 1e-12                # orientation-predicate tolerance (deg^2)
KEYHOLE_AREA_TOLERANCE = 1e-6     # relative tolerance for keyhole area conservation

# Display-name overrides locked at D16 Checkpoint 1.  NE admin-1 names the KAS
# unit "Kashmir"; NE admin-0 and the project call it "Siachen Glacier".  The
# geometry is the project's KAS, so only the label is overridden.
NAME_OVERRIDES = {
    "KAS": "Siachen Glacier",
}

# Snapshot expectations for --check (update deliberately when the NE snapshots
# change; these numbers are what makes --check a gate rather than a report).
EXPECTED_KEYHOLE = {
    "regions": 4590,
    "holes": 110,           # mapped holes (111 source minus excluded ESB Dhekelia)
    "hole_features": 93,    # mapped features with at least one inner ring
    "holes_keyholed": 44,   # >= HOLE_MIN_TRUE_AREA_DEG2
    "keyhole_features": 41, # features receiving at least one keyhole slit
    "holes_subpixel": 66,   # < HOLE_MIN_TRUE_AREA_DEG2, dropped into the host fill
    "bridge_failures": 0,
}
EXPECTED_DROP = {
    "regions": 4590,
    "holes": 110,
    "hole_features": 93,
    "holes_keyholed": 0,
    "keyhole_features": 0,
    "holes_subpixel": 0,
    "bridge_failures": 0,
}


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


def point_in_ring(point, ring):
    """Ray-casting point-in-polygon for an unclosed ring."""
    lon, lat = point
    inside = False
    count = len(ring)
    j = count - 1
    for i in range(count):
        xi, yi = ring[i]
        xj, yj = ring[j]
        if ((yi > lat) != (yj > lat)) and (lon < (xj - xi) * (lat - yi) / (yj - yi + 1e-30) + xi):
            inside = not inside
        j = i
    return inside


def point_on_segment(point, a, b, eps=BRIDGE_EPS):
    cross = (b[0] - a[0]) * (point[1] - a[1]) - (b[1] - a[1]) * (point[0] - a[0])
    if abs(cross) > eps:
        return False
    dot = (point[0] - a[0]) * (b[0] - a[0]) + (point[1] - a[1]) * (b[1] - a[1])
    if dot < -eps:
        return False
    length_sq = (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2
    return dot <= length_sq + eps


def segments_intersect(a, b, c, d, eps=BRIDGE_EPS):
    """True when AB and CD cross or touch (callers skip edges incident to a shared vertex)."""
    def orient(o, p, q):
        return (p[0] - o[0]) * (q[1] - o[1]) - (p[1] - o[1]) * (q[0] - o[0])

    d1 = orient(c, d, a)
    d2 = orient(c, d, b)
    d3 = orient(a, b, c)
    d4 = orient(a, b, d)
    if ((d1 > eps and d2 < -eps) or (d1 < -eps and d2 > eps)) and \
            ((d3 > eps and d4 < -eps) or (d3 < -eps and d4 > eps)):
        return True
    return (point_on_segment(a, c, d, eps) or point_on_segment(b, c, d, eps) or
            point_on_segment(c, a, b, eps) or point_on_segment(d, a, b, eps))


def edge_is_incident(ring, index, point):
    count = len(ring)
    return ring[index] == point or ring[(index + 1) % count] == point


def segment_clear_of_rings(pin, target, rings, skip_point=None):
    """A bridge segment is clear when it crosses no ring edge except at its endpoints.

    `skip_point` is the shared vertex whose incident edges are exempt (the hole
    pin for the hole ring, the target for the host ring).  Every other touch
    counts as a crossing: a bridge that grazes an edge risks a self-intersecting
    keyhole ring.
    """
    for ring in rings:
        count = len(ring)
        for index in range(count):
            if skip_point is not None and edge_is_incident(ring, index, skip_point):
                continue
            if segments_intersect(pin, target, ring[index], ring[(index + 1) % count]):
                return False
    return True


def splice_keyhole(ring, target_index, hole, pin_index):
    """Join one hole to the ring with a zero-width slit at ring[target]..hole[pin]."""
    result = list(ring[:target_index + 1])
    result.extend(hole[pin_index:])
    result.extend(hole[:pin_index + 1])
    result.extend(ring[target_index:])
    # The added slit can make the first and last vertex coincide; the schema
    # stores unclosed rings, so drop the trailing duplicate.
    while len(result) > 1 and result[-1] == result[0]:
        result.pop()
    return result


def squared_distance(a, b):
    return (a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2


def try_bridge(current, hole, remaining):
    """Find a visible vertex-to-vertex slit; returns (ring, pin, target) or None.

    Phase 1 mirrors the classic keyhole anchor (hole vertex with max longitude,
    nearest ring vertices) but only accepts bridges that pass a visibility test
    against the current ring, the hole itself and every hole still to be joined.
    Phase 2 widens the pin search if phase 1 finds nothing — this is what
    repairs MOZ Niassa / BEL Flemish Brabant, where the nearest bridge
    self-intersects.
    """
    rings = [current, hole] + list(remaining)
    pins = sorted(range(len(hole)), key=lambda index: (-hole[index][0], -hole[index][1]))
    for pin_index in pins[:BRIDGE_PIN_LIMIT]:
        pin = hole[pin_index]
        targets = sorted(range(len(current)), key=lambda index: squared_distance(pin, current[index]))
        for target_index in targets[:BRIDGE_TARGET_LIMIT]:
            target = current[target_index]
            if target == pin:
                continue
            if segment_clear_of_rings(pin, target, [current], target) and \
                    segment_clear_of_rings(pin, target, rings[1:], pin):
                return splice_keyhole(current, target_index, hole, pin_index), pin, target
    # Phase 2: the hole is awkward enough that the cheap pin set missed; try
    # more pins with the same nearest-target window.
    for pin_index in pins[:BRIDGE_EXHAUSTIVE_PIN_LIMIT]:
        pin = hole[pin_index]
        targets = sorted(range(len(current)), key=lambda index: squared_distance(pin, current[index]))
        for target_index in targets[:BRIDGE_TARGET_LIMIT]:
            target = current[target_index]
            if target == pin:
                continue
            if segment_clear_of_rings(pin, target, [current], target) and \
                    segment_clear_of_rings(pin, target, rings[1:], pin):
                return splice_keyhole(current, target_index, hole, pin_index), pin, target
    return None


def ring_interior_point(ring):
    """A representative interior point for a simple ring (for hole-exclusion tests)."""
    count = len(ring)
    mean = [sum(point[0] for point in ring) / count, sum(point[1] for point in ring) / count]
    signed = polygon_signed_area(ring)
    candidates = [mean]
    if abs(signed) > 1e-15:
        cx = 0.0
        cy = 0.0
        for index in range(count):
            x1, y1 = ring[index]
            x2, y2 = ring[(index + 1) % count]
            cross = x1 * y2 - x2 * y1
            cx += (x1 + x2) * cross
            cy += (y1 + y2) * cross
        factor = 1.0 / (6.0 * signed)
        candidates.insert(0, [cx * factor, cy * factor])
    # The lowest vertex with a step toward the neighbour midpoint is a cheap
    # fallback for very concave rings whose centroid falls outside.
    lowest = min(range(count), key=lambda index: (ring[index][1], ring[index][0]))
    prev_point = ring[(lowest - 1) % count]
    next_point = ring[(lowest + 1) % count]
    step = 0.05
    candidates.append([
        ring[lowest][0] + step * ((prev_point[0] + next_point[0]) * 0.5 - ring[lowest][0]),
        ring[lowest][1] + step * ((prev_point[1] + next_point[1]) * 0.5 - ring[lowest][1]),
    ])
    for candidate in candidates:
        if point_in_ring(candidate, ring):
            return candidate
    return None


def keyhole_polygon(outer, holes, min_true_area):
    """Convert a polygon's holes into keyhole slits on one ring.

    Returns (ring, keyholed, subpixel_dropped, bridge_failures, hole_report,
    area_delta) where hole_report is per-hole diagnostics (used by the
    --hole-report sidecar) and area_delta is (planar_hole_area_sum,
    planar_keyhole_area), for the area-conservation check.
    """
    outer_sign = 1 if polygon_signed_area(outer) >= 0 else -1
    current = list(outer)
    keyholed = 0
    subpixel = 0
    failures = 0
    report = []
    hole_planar_area = 0.0
    ordered = sorted(holes, key=lambda item: item[0], reverse=True)
    for index, (area, hole) in enumerate(ordered):
        remaining = [item[1] for item in ordered[index + 1:]]
        oriented = list(hole)
        if (polygon_signed_area(oriented) >= 0) == (outer_sign >= 0):
            oriented.reverse()
        representative = ring_interior_point(oriented)
        if area < min_true_area:
            subpixel += 1
            report.append({"area": round(area, 8), "action": "subpixel_drop",
                           "test_point": representative})
            continue
        spliced = try_bridge(current, oriented, remaining)
        if spliced is None:
            failures += 1
            report.append({"area": round(area, 8), "action": "bridge_failed_drop",
                           "test_point": representative})
            continue
        current, slit_pin, slit_target = spliced
        keyholed += 1
        hole_planar_area += abs(polygon_signed_area(oriented))
        report.append({"area": round(area, 8), "action": "keyholed",
                       "test_point": representative,
                       "slit": [list(slit_pin), list(slit_target)]})
    return current, keyholed, subpixel, failures, report, hole_planar_area


def geometry_rings(geometry, hole_mode, min_true_area, stats):
    """Flatten a Polygon/MultiPolygon into schema rings.

    Returns (rings, outer_rings, hole_report_entries); updates `stats` counters
    so the two hole modes share one accounting path.  `outer_rings` is the
    un-keyholed outer geometry, used for center_2d (the display anchor must not
    move when a hole policy changes).  Feature-level counters (`hole_features`,
    `keyhole_features`) are incremented once per feature.
    """
    rings = []
    outer_rings = []
    report_entries = []
    if geometry.get("type") == "Polygon":
        polygons = [geometry.get("coordinates", [])]
    elif geometry.get("type") == "MultiPolygon":
        polygons = geometry.get("coordinates", [])
    else:
        return rings, outer_rings, report_entries
    feature_holes = 0
    feature_keyholed = 0
    for polygon_index, polygon in enumerate(polygons):
        if not polygon:
            continue
        outer = strip_ring(polygon[0])
        if not ring_is_usable(outer):
            continue
        outer_rings.append(outer)
        holes = []
        for inner in polygon[1:]:
            hole = strip_ring(inner)
            if not ring_is_usable(hole):
                continue
            holes.append((ring_area(hole), hole))
        feature_holes += len(holes)
        if hole_mode == HOLE_MODE_DROP or not holes:
            stats["holes_dropped"] += len(holes)
            rings.append(outer)
            continue
        keyhole, keyholed, subpixel, failures, report, hole_planar_area = keyhole_polygon(
            outer, holes, min_true_area)
        stats["holes_keyholed"] += keyholed
        stats["holes_subpixel"] += subpixel
        stats["holes_dropped"] += subpixel + failures
        stats["bridge_failures"] += failures
        if keyholed:
            feature_keyholed = 1
        # Validate the keyhole geometry where it is built: the slit must add no
        # area and every keyholed enclave point must fall outside the ring.
        expected = abs(polygon_signed_area(outer)) - hole_planar_area
        actual = abs(polygon_signed_area(keyhole))
        if abs(actual - expected) > KEYHOLE_AREA_TOLERANCE * max(1.0, abs(expected)):
            stats["area_checks_failed"] += 1
        for hole in report:
            if hole["action"] == "keyholed" and hole["test_point"] is not None:
                if point_in_ring(hole["test_point"], keyhole):
                    stats["hole_exclusion_failed"] += 1
        rings.append(keyhole)
        if report:
            report_entries.append({"polygon": polygon_index, "holes": report})
    stats["holes"] += feature_holes
    if feature_holes:
        stats["hole_features"] += 1
    stats["keyhole_features"] += feature_keyholed
    return rings, outer_rings, report_entries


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


def build_dataset(scale, hole_mode, min_true_area=HOLE_MIN_TRUE_AREA_DEG2):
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
        "hole_mode": hole_mode,
        "hole_min_true_area": min_true_area,
        "features": len(features),
        "polygons": 0,
        "rings": 0,
        "holes": 0,
        "hole_features": 0,
        "holes_keyholed": 0,
        "keyhole_features": 0,
        "holes_subpixel": 0,
        "holes_dropped": 0,
        "bridge_failures": 0,
        "area_checks_failed": 0,
        "hole_exclusion_failed": 0,
        "name_overrides": 0,
        "named": 0,
        "unnamed": 0,
        "degenerate_rings_dropped": 0,
        "unmapped_features": 0,
        "unmapped_codes": collections.Counter(),
        "mapped_codes": collections.Counter(),
        "per_country": collections.Counter(),
        "features_by_rule": collections.Counter(),
        "hole_report": {},
        "dropped_holes": [],
        "keyholed_holes": [],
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
        rings, outer_rings, hole_report = geometry_rings(
            geometry, hole_mode, min_true_area, stats)
        if not rings:
            stats["degenerate_rings_dropped"] += 1
            continue
        name = feature_name(properties).strip()
        if parent in NAME_OVERRIDES:
            name = NAME_OVERRIDES[parent]
            stats["name_overrides"] += 1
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
            "center": center_of_largest_ring(outer_rings),
            "polygons": rings,
            "hole_report": hole_report,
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
        if item["hole_report"]:
            stats["hole_report"][region_id] = item["hole_report"]
            for entry in item["hole_report"]:
                for hole in entry["holes"]:
                    record = {
                        "region": region_id,
                        "name": item["name"],
                        "adm0_a3": item["adm0_a3"],
                        "area_deg2": hole["area"],
                        "action": hole["action"],
                    }
                    if hole["action"] == "keyholed":
                        stats["keyholed_holes"].append(record)
                    else:
                        stats["dropped_holes"].append(record)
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
    for code, override in NAME_OVERRIDES.items():
        for region_id, region in regions.items():
            if region.get("parent_country") == code and region.get("name") != override:
                errors.append("%s should use the project name %r, not %r"
                              % (region_id, override, region.get("name")))
    if stats["scale"] == "50m":
        errors.append(
            "50m admin-1 is a 294-feature/9-country subset, not a global source; "
            "only 10m can satisfy 201-country coverage"
        )
    # Informational warnings, not failures.
    if stats["unnamed"]:
        warnings.append("%d feature(s) had no NE name; a note/code fallback was used" % stats["unnamed"])
    if stats["holes"]:
        if stats["hole_mode"] == HOLE_MODE_KEYHOLE:
            warnings.append(
                "%d inner ring(s) in %d feature(s): %d keyholed (>= %.3f deg^2), "
                "%d sub-pixel dropped, %d bridge failure(s)"
                % (stats["holes"], stats["hole_features"], stats["holes_keyholed"],
                   stats["hole_min_true_area"], stats["holes_subpixel"], stats["bridge_failures"]))
        else:
            warnings.append("%d inner ring(s) in %d feature(s); holes dropped (leg-1 comparison mode)"
                            % (stats["holes"], stats["hole_features"]))
    if stats["degenerate_rings_dropped"]:
        warnings.append("%d degenerate geometry/ring(s) dropped" % stats["degenerate_rings_dropped"])

    # D16 Checkpoint 1 expectations: only the adopted keyhole policy is gated on
    # exact hole counts (the drop mode is a comparison mode and only checks the
    # shared counts).  Mismatches mean the source snapshot or the policy changed.
    expected = EXPECTED_KEYHOLE if stats["hole_mode"] == HOLE_MODE_KEYHOLE else EXPECTED_DROP
    if stats["hole_min_true_area"] != HOLE_MIN_TRUE_AREA_DEG2:
        warnings.append("hole threshold overridden to %.6f deg^2 (diagnostic run; expectations not gated)"
                        % stats["hole_min_true_area"])
    else:
        for key, value in expected.items():
            actual = stats[key]
            if actual != value:
                errors.append("expectation mismatch: %s=%d (expected %d)" % (key, actual, value))
    if stats["area_checks_failed"]:
        errors.append("%d keyhole ring(s) failed the area-conservation check" % stats["area_checks_failed"])
    if stats["hole_exclusion_failed"]:
        errors.append("%d keyhole hole point(s) still fall inside the host fill" % stats["hole_exclusion_failed"])
    if stats["bridge_failures"]:
        errors.append("%d keyhole bridge(s) failed; the hole was dropped (see NEADMIN1|DROPPED_HOLE)"
                      % stats["bridge_failures"])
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
    print("NEADMIN1|SCALE|%s|source=%s|features=%d|regions=%d|polygons=%d|rings=%d|hole_mode=%s|hole_min=%.4f"
          % (stats["scale"], stats["source"], stats["features"], stats["regions"],
             stats["polygons"], stats["rings"], stats["hole_mode"], stats["hole_min_true_area"]))
    print("NEADMIN1|HOLES|holes=%d|hole_features=%d|keyholed=%d|keyhole_features=%d|subpixel_dropped=%d|dropped=%d|bridge_failures=%d"
          % (stats["holes"], stats["hole_features"], stats["holes_keyholed"],
             stats["keyhole_features"], stats["holes_subpixel"], stats["holes_dropped"],
             stats["bridge_failures"]))
    print("NEADMIN1|KEYHOLE|area_checks_failed=%d|hole_exclusion_failed=%d|name_overrides=%d"
          % (stats["area_checks_failed"], stats["hole_exclusion_failed"], stats["name_overrides"]))
    for record in stats["keyholed_holes"]:
        print("NEADMIN1|KEYHOLED_HOLE|%s|%s|area=%.6f" % (record["region"], record["name"], record["area_deg2"]))
    for record in stats["dropped_holes"]:
        print("NEADMIN1|DROPPED_HOLE|%s|%s|area=%.6f|action=%s"
              % (record["region"], record["name"], record["area_deg2"], record["action"]))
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
    parser.add_argument("--hole-mode", choices=HOLE_MODES, default=DEFAULT_HOLE_MODE,
                        help="inner-ring handling (keyhole = adopted D16 policy; drop = leg-1 comparison)")
    parser.add_argument("--hole-min-area", type=float, default=HOLE_MIN_TRUE_AREA_DEG2,
                        help="diagnostic override of the keyhole threshold in true deg^2 "
                             "(0 keyholes every usable hole; expectations are not gated)")
    parser.add_argument("--hole-report", type=Path, default=None,
                        help="optional diagnostic JSON sidecar (per-hole test points) for the triangulation probe")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help="provisional output path (default: assets/data_sources/provisional/ne_admin1_regions.json)")
    parser.add_argument("--check", action="store_true",
                        help="validate inputs and the generated schema without writing the dataset")
    args = parser.parse_args()

    project_codes = set(load_json(COUNTRY_PATH))
    try:
        regions, stats = build_dataset(args.scale, args.hole_mode, args.hole_min_area)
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
    if args.hole_report is not None:
        # Diagnostic only: hole test points for the headless triangulation probe.
        # Never the dataset; the default path is inside the gitignored provisional dir.
        args.hole_report.parent.mkdir(parents=True, exist_ok=True)
        with open(args.hole_report, "w", encoding="utf-8") as handle:
            json.dump({"hole_mode": args.hole_mode,
                       "hole_min_true_area": args.hole_min_area,
                       "regions": stats["hole_report"]}, handle, ensure_ascii=False, indent=1)
            handle.write("\n")
        print("NEADMIN1|WROTE_HOLE_REPORT|%s" % args.hole_report)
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
