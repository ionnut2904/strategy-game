#!/usr/bin/env python3
"""regenerate_regions_v12.py — D16 proper region rework candidate generator.

Replaces the merge-leg (v11) approach: regenerate the subnational region layer from the
4,590 Natural Earth admin-1 candidates with corrected kept criteria and true value
equalization, including blob prevention/splitting by construction (admin-1 units are the
atoms; low-value units merge into coherent same-parent neighbours under area/value/pop
caps; oversized atomic units are reported, never silently filled).

Safety:
  * DRY RUN by default: validates and prints statistics; writes nothing.
  * --write-candidate writes only under assets/candidates/ (never authoritative assets);
    it refuses any path outside that directory.
  * --check validates an existing candidate JSON without writing.
  * The authoritative world_regions_subnational.json / region_id_map.json / hooks are
    never modified. No game code is touched.

Geometry pipeline:
  * source unit geometry from assets/data_sources/provisional/ne_admin1_regions.json
    (already keyhole-slitted);
  * keyhole hosts (from the parser sidecar) are LOCKED: never merged/dissolved, emitted
    verbatim so their enclave holes stay intact;
  * same-country adjacency from shared borders (small epsilon for NE boundary offsets);
  * value score = sqrt(pop) + sqrt(area) + sqrt(urban) + capital/sole-border bonuses;
  * metro pass: one protected metro region per large urban seed (London/Paris etc.);
  * greedy value-equalization: repeatedly merge the adjacent pair with the lowest
    combined score that stays under the country's area/value/pop caps;
  * simplification after merge (topology-preserving per ring), tolerance swept against
    the vertex budget and area delta;
  * holes keyholed with the parser's proven bridge search; center is a representative
    point inside the largest polygon; ATA is one special region.

Outputs (candidate only):
  d16_v12_candidate/world_regions_subnational_v12_candidate.json
  d16_v12_candidate/region_adjacency_v12_candidate.json
  d16_v12_candidate/region_id_map_v12_candidate.json
  d16_v12_candidate/region_populations_v12_candidate.json
  d16_v12_candidate/region_features_v12_candidate.json
  d16_v12_candidate/coverage_v12_candidate.json

The candidate directory is at the repo root, outside new-game-project/assets; this keeps the
authoritative asset tree and game code untouched (the sandbox also denies subprocess writes
under assets by design).

D16 leg 2g — --keep-all (raw admin-1 adoption, 4,591 regions):
  The raw mode emits EVERY Natural Earth admin-1 atom as its own region (no merge, no
  value-equalization, no simplification) plus the Region Studio Baikonur correction as KAZ-17.
  It locks the keyhole hosts and applies the Vatican tiny-feature floor, exactly like the
  merge mode. Outputs are written to a staging directory (d16_leg2g_out/) and installed into
  assets only through the explicit seal + install gate:

    python new-game-project/tools/regenerate_regions_v12.py --keep-all
    python new-game-project/tools/regenerate_regions_v12.py --keep-all --write-staging
    python new-game-project/tools/regenerate_regions_v12.py --seal-staging
    python new-game-project/tools/regenerate_regions_v12.py --install-authoritative
    python new-game-project/tools/regenerate_regions_v12.py --check d16_leg2g_out/world_regions_subnational.json

  The hooks (region_populations.json / region_features.json / world_stats.json /
  coverage_report.json) are rebuilt from the staged subnational file with
  generate_world_stats.py into d16_leg2g_out/stats/ before the seal. --install-authoritative
  verifies the sealed hashes and refuses to run when the staged files or the untouched
  world_adjacency.json hash do not match the manifest.
"""

import argparse
import collections
import hashlib
import json
import math
import shutil
import sys
import time
from pathlib import Path

from shapely.geometry import GeometryCollection, MultiPolygon, Polygon
from shapely.ops import unary_union
from shapely.strtree import STRtree

TOOLS_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(PROJECT_ROOT))
import parse_ne_admin1 as pnp  # noqa: E402  (repo's keyhole bridge implementation)

ASSETS = PROJECT_ROOT / "assets"
PROVISIONAL = ASSETS / "data_sources" / "provisional"
# Candidate lives outside the Godot asset tree: the sandbox protects assets from
# subprocess writes, and these files are deliberately non-authoritative.
CANDIDATE_DIR = PROJECT_ROOT.parent / "d16_v12_candidate"
SRC_PATH = PROVISIONAL / "ne_admin1_regions.json"
KEYHOLE_PATH = PROVISIONAL / "ne_admin1_keyhole_report.json"
HOOK_POP_PATH = PROVISIONAL / "hooks_candidate" / "region_populations.json"
HOOK_FEAT_PATH = PROVISIONAL / "hooks_candidate" / "region_features.json"
CURRENT_PATH = ASSETS / "world_regions_subnational.json"
ID_MAP_PATH = ASSETS / "region_id_map.json"
CAPITALS_PATH = ASSETS / "capital_cities.json"
COUNTRY_ADJ_PATH = ASSETS / "world_adjacency.json"

# D16 leg 2g raw keep-all adoption (Region Studio's exact map).
BAIKONUR_PATH = PROJECT_ROOT.parent / "map-editor" / "data" / "baikonur_region.json"
STAGING_DIR = PROJECT_ROOT.parent / "d16_leg2g_out"
STAGED_SUBNATIONAL = STAGING_DIR / "world_regions_subnational.json"
STAGED_ID_MAP = STAGING_DIR / "region_id_map.json"
STAGED_REVERSE_OWNER = STAGING_DIR / "reverse_owner_v12.json"
STAGED_AUDIT = STAGING_DIR / "leg2g_audit.json"
STAGED_STATS = STAGING_DIR / "stats"
INSTALL_MANIFEST = STAGING_DIR / "install_manifest.json"
BACKUP_DIR = STAGING_DIR / "backup"
# Pre-raw (1,086-region) save-migration baseline. The first install copies the then-current
# authoritative files here and never overwrites them, so re-running the generator after the
# raw adoption still builds the legacy -> raw map from the real legacy dataset.
BASELINE_DIR = STAGING_DIR / "baseline"
BASELINE_SUBNATIONAL = BASELINE_DIR / "world_regions_subnational.json"
BASELINE_ID_MAP = BASELINE_DIR / "region_id_map.json"
RAW_SOURCE_ATOMS = 4_590
RAW_REGIONS = 4_591
RAW_COUNTRIES = 201
RAW_RINGS = 8_511
RAW_POINTS = 1_285_398
RAW_ID_MAP_ENTRIES = 4_752
BAIKONUR_ID = "KAZ-17"
RAW_STATS_FILES = ("world_stats.json", "coverage_report.json",
                   "region_populations.json", "region_features.json")
RAW_AUTHORITATIVE = {
    "world_regions_subnational.json": ASSETS / "world_regions_subnational.json",
    "region_id_map.json": ASSETS / "region_id_map.json",
    "world_stats.json": ASSETS / "world_stats.json",
    "coverage_report.json": ASSETS / "coverage_report.json",
    "region_populations.json": ASSETS / "region_populations.json",
    "region_features.json": ASSETS / "region_features.json",
}
UNTOUCHED_ASSETS = {
    "world_adjacency.json": COUNTRY_ADJ_PATH,
    "capital_cities.json": CAPITALS_PATH,
    "world_regions.json": ASSETS / "world_regions.json",
}

# Tunables (checkpoint review items).
TARGET_SCALE = 1.0
CURRENT_FLOOR = True
MAX_REGION_AREA_FRAC = 0.25
VALUE_MULT = 2.4
POP_MULT = 3.0
METRO_SEED_URBAN = 2_000_000
METRO_RADIUS_DEG = 0.45
METRO_MEMBER_MAX_AREA = 0.6
TOUCH_EPS = 0.0008
MIN_SHARED_BORDER_DEG = 0.0008
SIMPLIFY_TOLERANCES = (0.0, 0.0005, 0.001, 0.002, 0.003, 0.005)
VERTEX_BUDGET = 1_050_000
MAX_AREA_DELTA_FRAC = 0.01
TINY_ISLAND_AREA_DEG2 = 0.01
MIN_OUTPUT_RING_AREA_DEG2 = 1e-9
OVERSEAS_DIST_DEG = 25.0
EXCLAVE_DIST_DEG = 1.0
HINTERLAND_DENSITY = 1.5
COORD_DECIMALS = 5


def load_json(path):
    with open(path, "r", encoding="utf-8") as handle:
        return json.load(handle)


def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    # Force LF: the repo stores these assets with eol=lf and world_stats records the file's
    # SHA-256, so platform-newline translation would make the committed hash drift.
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(data, handle, ensure_ascii=False, indent=1)
        handle.write("\n")


def open_ring(coords):
    ring = [[round(float(x), COORD_DECIMALS), round(float(y), COORD_DECIMALS)] for x, y in coords]
    while len(ring) > 1 and ring[0] == ring[-1]:
        ring.pop()
    return ring


def point_in_ring(x, y, ring):
    """Even-odd ray cast in lon/lat; matches the per-ring renderer fill rule."""
    inside = False
    n = len(ring)
    if n < 3:
        return False
    j = n - 1
    for i in range(n):
        xi, yi = ring[i]
        xj, yj = ring[j]
        if (yi > y) != (yj > y):
            x_cross = (xj - xi) * (y - yi) / (yj - yi) + xi
            if x < x_cross:
                inside = not inside
        j = i
    return inside


def point_in_rings(x, y, rings):
    return any(point_in_ring(x, y, ring) for ring in rings)


def representative_center(rings, source_center, geom=None):
    sx, sy = float(source_center[0]), float(source_center[1])
    if point_in_rings(sx, sy, rings):
        return (sx, sy)
    if geom is not None:
        for point in (geom.representative_point(), geom.centroid):
            if point is not None and point_in_rings(point.x, point.y, rings):
                return (point.x, point.y)
    xs = [p[0] for ring in rings for p in ring]
    ys = [p[1] for ring in rings for p in ring]
    if xs and ys:
        step = max((max(xs) - min(xs)) / 100.0, (max(ys) - min(ys)) / 100.0, 1e-4)
        y = min(ys) + step * 0.5
        while y < max(ys):
            x = min(xs) + step * 0.5
            while x < max(xs):
                if point_in_rings(x, y, rings):
                    return (round(x, COORD_DECIMALS), round(y, COORD_DECIMALS))
                x += step
            y += step
    return (sx, sy)


def clean_non_keyhole_ring(ring):
    out = []
    for point in ring:
        if not out or out[-1] != point:
            out.append(point)
    if len(out) > 1 and out[0] == out[-1]:
        out.pop()
    if len(out) < 3:
        return None
    area = abs(pnp.ring_area(out))
    if area < MIN_OUTPUT_RING_AREA_DEG2:
        return None
    # Collinear rings triangulate to nothing even when the shoelace area is tiny.
    ax, ay = out[0]
    max_cross = 0.0
    for i in range(1, len(out) - 1):
        bx, by = out[i]
        cx, cy = out[i + 1]
        max_cross = max(max_cross, abs((bx - ax) * (cy - ay) - (by - ay) * (cx - ax)))
    if max_cross < 1e-12:
        return None
    try:
        if not Polygon(out).is_valid:
            return None
    except Exception:
        return None
    return out


def clean_geometry(rings):
    parts = []
    for raw in rings:
        if len(raw) < 3:
            continue
        try:
            poly = Polygon(raw)
        except Exception:
            continue
        if not poly.is_valid:
            poly = poly.buffer(0)
        if poly.is_empty:
            continue
        if isinstance(poly, Polygon):
            if poly.area > 0:
                parts.append(poly)
        elif isinstance(poly, MultiPolygon):
            parts.extend(p for p in poly.geoms if p.area > 0)
    if not parts:
        return None
    return unary_union(parts)


def score_of(pop, area, urban, capital, sole, sites):
    return (1.0 * math.sqrt(max(0.0, pop) / 1e6)
            + 0.7 * math.sqrt(max(0.0, area))
            + 1.5 * math.sqrt(max(0.0, urban) / 1e6)
            + (2.0 if capital else 0.0)
            + (1.0 if sole else 0.0)
            + 0.5 * sites)


def geometry_points(geom):
    if geom is None:
        return 0
    if isinstance(geom, Polygon):
        return len(geom.exterior.coords) + sum(len(r.coords) for r in geom.interiors)
    if isinstance(geom, MultiPolygon):
        return sum(geometry_points(p) for p in geom.geoms)
    if isinstance(geom, GeometryCollection):
        return sum(geometry_points(p) for p in geom.geoms)
    return 0


def is_valid_geom(geom):
    if geom is None or geom.is_empty or geom.area <= 0:
        return False
    try:
        return geom.is_valid
    except Exception:
        return False


def hole_count(geom):
    if geom is None:
        return 0
    if isinstance(geom, Polygon):
        return len(geom.interiors)
    if isinstance(geom, (MultiPolygon, GeometryCollection)):
        return sum(hole_count(p) for p in geom.geoms)
    return 0


class Rework:
    def __init__(self):
        self.src = load_json(SRC_PATH)
        self.pop = load_json(HOOK_POP_PATH)
        self.feat = load_json(HOOK_FEAT_PATH)
        self.current = load_json(CURRENT_PATH)
        self.keyhole_report = load_json(KEYHOLE_PATH).get("regions", {})
        self.capitals = load_json(CAPITALS_PATH)
        self.id_map = load_json(ID_MAP_PATH)
        self.country_adj = load_json(COUNTRY_ADJ_PATH)
        self.locked = self._keyhole_hosts()
        self.cur_counts = collections.Counter(e["parent_country"] for e in self.current.values())
        self.by_country = collections.defaultdict(list)
        for rid, entry in self.src.items():
            self.by_country[entry["parent_country"]].append(rid)
        self.regions = {}
        self.adj = collections.defaultdict(set)
        self.adjlen = collections.defaultdict(dict)
        self.out = {}
        self.out_geom = {}
        self.stats = {}

    def _keyhole_hosts(self):
        locked = set()
        for rid, polygons in self.keyhole_report.items():
            for polygon in polygons:
                if any(h.get("action") == "keyholed" for h in polygon.get("holes", [])):
                    locked.add(rid)
        return locked

    def build_units(self):
        t0 = time.time()
        for rid, entry in self.src.items():
            geom = clean_geometry(entry["polygons"])
            if geom is None:
                continue
            area = geom.area * math.cos(math.radians(geom.centroid.y))
            pop = float(self.pop.get(rid, 0))
            feat = self.feat.get(rid, {})
            urban = int(feat.get("urban_center_pop", 0))
            sites = int(feat.get("sites", 0))
            self.regions[rid] = {
                "id": rid, "name": entry["name"], "parent": entry["parent_country"],
                "ids": [rid], "geom": geom, "area": area, "pop": pop,
                "urban": urban, "sites": sites, "capital": False, "sole": False,
                "locked": rid in self.locked, "metro": False,
                "score": score_of(pop, area, urban, False, False, sites),
                "cx": float(entry["center_2d"][0]), "cy": float(entry["center_2d"][1]),
            }
            if rid in self.locked:
                # Emit the parser's keyhole rings verbatim; dissolving/unioning a keyhole
                # host destroys the zero-width slit and re-keyholing its derived hole fails.
                self.regions[rid]["raw_rings"] = entry["polygons"]
        missing = [rid for rid in self.src if rid not in self.regions]
        if missing:
            print("REWORK|MISSING_UNITS|%d|%s" % (len(missing), ",".join(missing[:20])))
        # Capital seed per country: nearest unit center.
        for code, cap in self.capitals.items():
            lon = float(cap.get("lon", 0.0)); lat = float(cap.get("lat", 0.0))
            best = None; best_d = 1e9
            for rid in self.by_country.get(code, []):
                u = self.regions.get(rid)
                if u is None:
                    continue
                d = (u["cx"] - lon) ** 2 + (u["cy"] - lat) ** 2
                if d < best_d:
                    best_d = d; best = rid
            if best:
                self.regions[best]["capital"] = True
                r = self.regions[best]
                r["score"] = score_of(r["pop"], r["area"], r["urban"], True, r["sole"], r["sites"])
        print("REWORK|UNITS|%d|locked_keyhole_hosts=%d|elapsed_ms=%.0f"
              % (len(self.regions), len(self.locked), (time.time() - t0) * 1000.0))

    def build_adjacency(self):
        t0 = time.time()
        for code, ids in self.by_country.items():
            ids = [rid for rid in ids if rid in self.regions]
            geoms = [self.regions[rid]["geom"] for rid in ids]
            if len(ids) < 2:
                continue
            tree = STRtree(geoms)
            for i, rid in enumerate(ids):
                g = geoms[i]
                for j in tree.query(g.buffer(TOUCH_EPS)):
                    if j <= i:
                        continue
                    rid2 = ids[j]
                    g2 = geoms[j]
                    if g.distance(g2) > TOUCH_EPS:
                        continue
                    shared = g.boundary.intersection(g2.boundary).length
                    if shared < MIN_SHARED_BORDER_DEG:
                        # Point-touch only: do not chain regions through a corner.
                        continue
                    self.adj[rid].add(rid2)
                    self.adj[rid2].add(rid)
                    self.adjlen[rid][rid2] = shared
                    self.adjlen[rid2][rid] = shared
        print("REWORK|ADJACENCY|elapsed_ms=%.0f" % ((time.time() - t0) * 1000.0))

    def target_for(self, code):
        ids = [rid for rid in self.by_country.get(code, []) if rid in self.regions]
        n = len(ids)
        if n == 0:
            return 0
        area = sum(self.regions[rid]["area"] for rid in ids)
        pop = sum(self.regions[rid]["pop"] for rid in ids)
        locked_n = sum(1 for rid in ids if self.regions[rid]["locked"])
        base = (1.0 * math.sqrt(pop / 1e6)
                + 2.6 * math.sqrt(area / 100.0)
                + 2.4 * math.log2(n + 1) - 6.0) * TARGET_SCALE
        formula = max(2, min(50, round(base)))
        pop_cap = max(2, round(2.0 + 2.0 * math.sqrt(pop / 1e6) + 1.0 * math.log2(area + 1.0)))
        current = self.cur_counts.get(code, 0) if CURRENT_FLOOR else 0
        target = min(max(current, formula), n, pop_cap)
        target = max(target, locked_n)
        if area >= 0.5 and n >= 4:
            target = max(target, min(4, n))
        return max(1, target)

    def _merge(self, tgt, src, merged_geom=None):
        r_t = self.regions[tgt]
        r_s = self.regions[src]
        r_t["ids"] = sorted(r_t["ids"] + r_s["ids"])
        r_t["geom"] = merged_geom if merged_geom is not None else unary_union([r_t["geom"], r_s["geom"]])
        r_t["area"] += r_s["area"]
        r_t["pop"] += r_s["pop"]
        r_t["urban"] = max(r_t["urban"], r_s["urban"])
        r_t["sites"] += r_s["sites"]
        r_t["score"] = score_of(r_t["pop"], r_t["area"], r_t["urban"], r_t["capital"],
                                r_t["sole"], r_t["sites"])

    def merge_country(self, code):
        ids = [rid for rid in self.by_country.get(code, []) if rid in self.regions]
        if not ids:
            return
        if code == "ATA":
            self._special_ata(ids)
            return
        target = self.target_for(code)
        area_total = sum(self.regions[rid]["area"] for rid in ids)
        max_area = max(0.02, area_total * MAX_REGION_AREA_FRAC)
        # Metro pass: one protected metro around each large urban seed.
        seeds = sorted([rid for rid in ids
                        if self.regions[rid]["urban"] >= METRO_SEED_URBAN
                        and not self.regions[rid]["locked"]],
                       key=lambda rid: (-self.regions[rid]["urban"], rid))
        merged_into = {}
        for seed in seeds:
            if seed in merged_into:
                continue
            su = self.regions[seed]
            sx, sy = su["cx"], su["cy"]
            cluster = [seed]
            seen = {seed}
            queue = [seed]
            while queue:
                cur = queue.pop(0)
                for nb in self.adj.get(cur, set()):
                    if nb in seen or nb in merged_into or nb not in ids:
                        continue
                    nu = self.regions[nb]
                    if nu["locked"] or nu["urban"] >= METRO_SEED_URBAN:
                        continue
                    if nu["area"] > METRO_MEMBER_MAX_AREA:
                        continue
                    if (nu["cx"] - sx) ** 2 + (nu["cy"] - sy) ** 2 > METRO_RADIUS_DEG ** 2:
                        continue
                    seen.add(nb); queue.append(nb); cluster.append(nb)
            if len(cluster) <= 1:
                continue
            merged_metro = unary_union([self.regions[m]["geom"] for m in cluster])
            if hole_count(merged_metro) > sum(hole_count(self.regions[m]["geom"]) for m in cluster):
                # Do not create a new hole just to form a metro; keep these units separate.
                continue
            for member in cluster[1:]:
                merged_into[member] = seed
            su["ids"] = sorted(sum((self.regions[m]["ids"] for m in cluster), []))
            su["geom"] = merged_metro
            su["area"] = sum(self.regions[m]["area"] for m in cluster)
            su["pop"] = sum(self.regions[m]["pop"] for m in cluster)
            su["urban"] = max(self.regions[m]["urban"] for m in cluster)
            su["sites"] = sum(self.regions[m]["sites"] for m in cluster)
            su["score"] = score_of(su["pop"], su["area"], su["urban"], su["capital"],
                                   su["sole"], su["sites"])
            su["locked"] = True
            su["metro"] = True
            cap = self.capitals.get(code)
            if cap and (su["cx"] - float(cap.get("lon", 0.0))) ** 2 + \
                    (su["cy"] - float(cap.get("lat", 0.0))) ** 2 <= 0.5 ** 2:
                su["name"] = cap.get("city", su["name"])
        active = [rid for rid in ids if rid not in merged_into]
        target = max(target, sum(1 for rid in active if self.regions[rid]["locked"]))
        local_adj = {rid: {nb for nb in self.adj.get(rid, set()) if nb in active}
                     for rid in active}
        for seed in seeds:
            if seed not in active:
                continue
            cluster = [m for m, tgt in merged_into.items() if tgt == seed]
            for member in cluster:
                for nb in self.adj.get(member, set()):
                    if nb in active and nb != seed:
                        local_adj[seed].add(nb)
                        local_adj[nb].add(seed)
                local_adj[seed].discard(member)
                local_adj[member] = set()
        count = len(active)
        active_set = set(active)
        merges = 0
        country_score = sum(self.regions[rid]["score"] for rid in active)
        country_pop = sum(self.regions[rid]["pop"] for rid in active)
        avg_score = country_score / max(1, target)
        max_value = avg_score * VALUE_MULT
        max_pop = max(0.05, country_pop / max(1, target) * POP_MULT)
        blocked_pairs = set()
        while count > target:
            best_key = None
            best_a = ""
            best_b = ""
            for a in active:
                if self.regions[a]["locked"]:
                    continue
                for b in local_adj.get(a, set()):
                    if b not in active_set or b <= a or self.regions[b]["locked"]:
                        continue
                    if (a, b) in blocked_pairs:
                        continue
                    ra = self.regions[a]; rb = self.regions[b]
                    if ra["area"] + rb["area"] > max_area:
                        continue
                    if ra["score"] + rb["score"] > max_value:
                        continue
                    if ra["pop"] + rb["pop"] > max_pop:
                        continue
                    key = (ra["score"] + rb["score"],
                           -self.adjlen[a].get(b, 0.0), a, b)
                    if best_key is None or key < best_key:
                        best_key = key; best_a = a; best_b = b
            if best_a == "":
                break
            merged_geom = unary_union([self.regions[best_a]["geom"], self.regions[best_b]["geom"]])
            if hole_count(merged_geom) > hole_count(self.regions[best_a]["geom"]) + \
                    hole_count(self.regions[best_b]["geom"]):
                # A merge that encloses a third region would create a new hole; keep the
                # pair separate (hole integrity is worth one extra region).
                blocked_pairs.add((best_a, best_b))
                continue
            if self.regions[best_a]["score"] >= self.regions[best_b]["score"]:
                tgt, src = best_a, best_b
            else:
                tgt, src = best_b, best_a
            self._merge(tgt, src, merged_geom)
            for nb in local_adj[src]:
                if nb in active_set and nb != tgt:
                    local_adj[tgt].add(nb)
                    local_adj[nb].add(tgt)
            local_adj[tgt].discard(src)
            for nb in list(local_adj[src]):
                if nb in active_set:
                    local_adj[nb].discard(src)
            local_adj[src] = set()
            active_set.discard(src)
            count -= 1
            merges += 1
        for rid in active:
            if rid in active_set:
                self.out[rid] = self.regions[rid]
        largest = max((self.regions[rid]["area"] for rid in active if rid in active_set), default=0.0)
        print("REWORK|COUNTRY|%s|units=%d|target=%d|final=%d|merges=%d|max_area=%.2f|largest=%.2f"
              % (code, len(ids), target, count, merges, max_area, largest))

    def _special_ata(self, ids):
        base = "ATA-1"
        rings = []
        pop = 0
        for rid in ids:
            entry = self.src[rid]
            rings.extend(entry["polygons"])
            pop += float(self.pop.get(rid, 0))
            if rid != base and rid in self.regions:
                self.regions[base]["ids"].append(rid)
                self.regions[base]["area"] += self.regions[rid]["area"]
                self.regions[base]["pop"] += self.regions[rid]["pop"]
        self.regions[base]["ids"] = sorted(self.regions[base]["ids"])
        self.regions[base]["name"] = "Antarctica"
        self.regions[base]["area"] = sum(self.regions[r]["area"] for r in ids if r in self.regions)
        self.regions[base]["pop"] = pop
        self.regions[base]["raw_rings"] = rings
        self.regions[base]["locked"] = True
        # The authoritative ATA-1 geometry is already the validated circumpolar union; use it
        # for area/adjacency/save-map while emitting the source rings verbatim.
        cur_ata = self.current.get(base, {})
        cur_geom = clean_geometry(cur_ata.get("polygons", []))
        if cur_geom is not None:
            self.regions[base]["geom"] = cur_geom
            self.regions[base]["area"] = cur_geom.area * math.cos(math.radians(cur_geom.centroid.y))
        self.out[base] = self.regions[base]
        print("REWORK|COUNTRY|ATA|units=%d|target=1|final=1|special=ata_single_region" % len(ids))

    def output_geometry(self):
        """Simplify, keyhole, and center every output region."""
        raw_geoms = {rid: r["geom"] for rid, r in self.out.items()}
        base_points = sum(geometry_points(g) for g in raw_geoms.values())
        base_area = sum(g.area for g in raw_geoms.values())
        chosen = None
        for tol in SIMPLIFY_TOLERANCES:
            pts = 0
            area = 0.0
            ok = True
            simplified = {}
            for rid, r in self.out.items():
                g = raw_geoms[rid]
                if r["locked"] or r.get("raw_rings") is not None or tol <= 0:
                    sg = g
                else:
                    sg = g.simplify(tol, preserve_topology=True)
                    if not is_valid_geom(sg):
                        ok = False
                        break
                simplified[rid] = sg
                pts += geometry_points(sg)
                area += sg.area
            if not ok:
                continue
            delta = abs(area - base_area) / max(1e-9, base_area)
            print("REWORK|SIMPLIFY_SWEEP|tol=%.4f|points=%d|area_delta=%.5f|budget=%d"
                  % (tol, pts, delta, VERTEX_BUDGET))
            if chosen is None:
                chosen = (tol, simplified, pts, delta)
            if pts <= VERTEX_BUDGET and delta <= MAX_AREA_DELTA_FRAC:
                chosen = (tol, simplified, pts, delta)
                break
        tol, simplified, pts, delta = chosen
        self.stats["simplify_tol"] = tol
        self.stats["points"] = pts
        self.stats["area_delta"] = delta
        print("REWORK|SIMPLIFY|chosen_tol=%.4f|points=%d|area_delta=%.5f" % (tol, pts, delta))
        # Keyhole + center.
        holes_keyholed = 0
        holes_subpixel = 0
        bridge_failures = 0
        atomic_raw_fallbacks = 0
        dropped_rings = 0
        self.out_polys = {}
        self.out_geom = {}
        for rid, r in self.out.items():
            sg = simplified[rid]
            rings = []
            ring_keyhole = []
            if rid == "VAT-1" and rid in self.current:
                # Vatican is smaller than the general triangulable-ring floor; keep the
                # already-authoritative ring (it triangulates) as a documented special case.
                r["raw_rings"] = self.current[rid]["polygons"]
            if r.get("raw_rings") is None and len(r["ids"]) == 1 and hole_count(sg) > 0:
                # A single source unit should carry the parser's validated ring, not a
                # buffer(0)-derived hole. Fall back to the source ring verbatim.
                source_id = r["ids"][0]
                r["raw_rings"] = self.src[source_id]["polygons"]
                atomic_raw_fallbacks += 1
            if r.get("raw_rings") is not None:
                rings = [open_ring(ring) for ring in r["raw_rings"]]
                ring_keyhole = [True] * len(rings)
            else:
                for part in ([sg] if isinstance(sg, Polygon) else list(sg.geoms)):
                    if not isinstance(part, Polygon) or part.area <= 0:
                        continue
                    outer = [list(c) for c in part.exterior.coords]
                    holes = [[list(c) for c in ring.coords] for ring in part.interiors]
                    if holes:
                        hole_data = [(pnp.ring_area(h), h) for h in holes]
                        keyhole, kh, subpixel, failures, _report, _area = pnp.keyhole_polygon(
                            outer, hole_data, pnp.HOLE_MIN_TRUE_AREA_DEG2)
                        if failures:
                            print("REWORK|KEYHOLE_FAIL|%s|members=%d|name=%s|holes=%d|areas=%s"
                                  % (rid, len(r["ids"]), r["name"], len(holes),
                                     ",".join("%.5f" % a for a, _h in hole_data)))
                        holes_keyholed += kh
                        holes_subpixel += subpixel
                        bridge_failures += failures
                        rings.append(open_ring(keyhole))
                        ring_keyhole.append(True)
                    else:
                        rings.append(open_ring(outer))
                        ring_keyhole.append(False)
            kept = []
            for ring, is_keyhole in zip(rings, ring_keyhole):
                if not is_keyhole:
                    cleaned = clean_non_keyhole_ring(ring)
                    if cleaned is None:
                        dropped_rings += 1
                        continue
                    ring = cleaned
                if len(ring) >= 3:
                    kept.append(ring)
                else:
                    dropped_rings += 1
            rings = kept
            if not rings:
                # Every ring was a sub-pixel/degenerate speck. Keep a point-like marker so
                # the region/country remains representable and the triangulation probe stays
                # clean; it is tagged tiny_island and never used for adjacency expansion.
                cx, cy = float(r["cx"]), float(r["cy"])
                eps = 0.00005
                rings = [[[round(cx - eps, COORD_DECIMALS), round(cy - eps, COORD_DECIMALS)],
                          [round(cx + eps, COORD_DECIMALS), round(cy - eps, COORD_DECIMALS)],
                          [round(cx, COORD_DECIMALS), round(cy + eps, COORD_DECIMALS)]]]
                sg = Polygon(rings[0])
                r["synthetic_point"] = True
                print("REWORK|SYNTHETIC_POINT|%s|%s|members=%d" % (rid, r["name"], len(r["ids"])))
            r["polygons"] = rings
            # Representative point inside the output rings (even-odd; keyhole rings
            # deliberately self-touch, so shapely contains() is not authoritative here).
            raw_host = r.get("raw_rings") is not None
            center = representative_center(rings, (r["cx"], r["cy"]),
                                           None if raw_host else sg)
            if rid == "ATA-1":
                center = representative_center(rings, self.src.get("ATA-1", {}).get(
                    "center_2d", center), None)
            cxx = round(float(center[0]), COORD_DECIMALS)
            cyy = round(float(center[1]), COORD_DECIMALS)
            if not point_in_rings(cxx, cyy, rings):
                cxx, cyy = representative_center(rings, center, None)
                cxx = round(float(cxx), COORD_DECIMALS)
                cyy = round(float(cyy), COORD_DECIMALS)
            r["center_2d"] = [cxx, cyy]
            r["out_geom"] = sg
            self.out_geom[rid] = sg
            self.out_polys[rid] = rings
        self.stats["holes_keyholed"] = holes_keyholed
        self.stats["holes_subpixel"] = holes_subpixel
        self.stats["bridge_failures"] = bridge_failures
        self.stats["atomic_raw_fallbacks"] = atomic_raw_fallbacks
        self.stats["dropped_rings"] = dropped_rings
        print("REWORK|KEYHOLE|keyholed=%d|subpixel=%d|bridge_failures=%d|atomic_raw_fallbacks=%d|dropped_rings=%d"
              % (holes_keyholed, holes_subpixel, bridge_failures, atomic_raw_fallbacks, dropped_rings))

    def tag_output(self):
        # Country-relative components: a region is overseas/exclave only when its whole
        # component is detached from the country's main land component. A mainland region
        # that happens to contain a distant islet is NOT labelled overseas.
        parent = {rid: r["parent"] for rid, r in self.out.items()}
        same_parent = {rid: set() for rid in self.out}
        for rid, neighbours in self.adjacency_out["regions"].items():
            for nb in neighbours:
                if parent.get(rid) == parent.get(nb):
                    same_parent[rid].add(nb)
        main_center = {}
        detached = {}
        for code, ids in self.by_country.items():
            ids = [rid for rid in ids if rid in self.out]
            if not ids:
                continue
            seen = set()
            comps = []
            for start in ids:
                if start in seen:
                    continue
                comp = []
                stack = [start]
                seen.add(start)
                while stack:
                    rid = stack.pop()
                    comp.append(rid)
                    for nb in same_parent.get(rid, set()):
                        if nb not in seen:
                            seen.add(nb)
                            stack.append(nb)
                comps.append(comp)
            main = max(comps, key=lambda comp: (sum(self.out[r]["urban"] for r in comp),
                                                len(comp),
                                                sum(self.out[r]["area"] for r in comp)))
            main_geom = unary_union([self.out[r]["geom"] for r in main])
            for comp in comps:
                if comp is main:
                    continue
                for rid in comp:
                    detached[rid] = self.out[rid]["geom"].distance(main_geom)
        overseas = 0; exclave = 0; tiny = 0; hinterland = 0; metros = 0
        for rid, r in self.out.items():
            tags = []
            if r.get("metro"):
                tags.append("metro"); metros += 1
            if rid in detached:
                if detached[rid] >= OVERSEAS_DIST_DEG:
                    tags.append("overseas")
                elif detached[rid] >= EXCLAVE_DIST_DEG:
                    tags.append("exclave")
            if r["area"] < TINY_ISLAND_AREA_DEG2:
                tags.append("tiny_island"); tiny += 1
            density = r["pop"] / max(1e-9, r["area"])
            if density < HINTERLAND_DENSITY:
                tags.append("hinterland"); hinterland += 1
            if "overseas" in tags:
                overseas += 1
            if "exclave" in tags:
                exclave += 1
            r["tags"] = tags
            if "overseas" in tags:
                r["logistics_penalty"] = 0.35
        self.stats.update({"overseas": overseas, "exclave": exclave, "tiny_island": tiny,
                           "hinterland": hinterland, "metros": metros})
        print("REWORK|TAGS|overseas=%d|exclave=%d|tiny_island=%d|hinterland=%d|metro=%d"
              % (overseas, exclave, tiny, hinterland, metros))

    def build_candidate(self):
        candidate = {}
        for rid in sorted(self.out):
            r = self.out[rid]
            entry = {
                "id": r["id"],
                "name": r["name"],
                "parent_country": r["parent"],
                "center_2d": r["center_2d"],
                "polygons": r["polygons"],
            }
            if r.get("tags"):
                entry["tags"] = sorted(r["tags"])
            if "logistics_penalty" in r:
                entry["logistics_penalty"] = r["logistics_penalty"]
            candidate[rid] = entry
        self.candidate = candidate
        return candidate

    def build_hooks(self):
        pops = {}
        feats = {}
        for rid, r in self.out.items():
            pops[rid] = int(round(float(r["pop"])))
            feats[rid] = {"sites": int(r["sites"]), "urban_center_pop": int(r["urban"])}
        self.hooks_pop = pops
        self.hooks_feat = feats

    def build_adjacency_output(self):
        regions = {}
        ids = sorted(self.out)
        geom_by = {rid: self.out[rid]["geom"] for rid in ids if rid in self.out}
        geoms = [geom_by[rid] for rid in ids]
        tree = STRtree(geoms)
        for i, rid in enumerate(ids):
            g = geoms[i]
            for j in tree.query(g.buffer(TOUCH_EPS)):
                if j <= i:
                    continue
                rid2 = ids[j]
                g2 = geoms[j]
                if g.distance(g2) > TOUCH_EPS:
                    continue
                shared = g.boundary.intersection(g2.boundary).length
                if shared < MIN_SHARED_BORDER_DEG:
                    continue
                regions.setdefault(rid, {})[rid2] = round(shared, COORD_DECIMALS)
                regions.setdefault(rid2, {})[rid] = round(shared, COORD_DECIMALS)
        self.adjacency_out = {
            "version": 1,
            "description": "Candidate region adjacency, including cross-border pairs; shared border length in degrees.",
            "regions": regions,
        }
        print("REWORK|REGION_ADJACENCY|pairs=%d" % (sum(len(v) for v in regions.values()) // 2))

    def build_save_map(self):
        # current region -> new candidate by largest geometry overlap.
        new_ids = sorted(self.out_geom)
        by_parent = collections.defaultdict(list)
        for rid in new_ids:
            by_parent[self.out[rid]["parent"]].append(rid)
        current_to_new = {}
        lost = []
        for rid, entry in self.current.items():
            parent = entry["parent_country"]
            cur_geom = clean_geometry(entry["polygons"])
            if cur_geom is None:
                lost.append(rid); continue
            candidates = by_parent.get(parent, [])
            best = ""
            best_area = 0.0
            for nid in candidates:
                try:
                    inter = cur_geom.intersection(self.out_geom[nid]).area
                except Exception:
                    continue
                if inter > best_area:
                    best_area = inter; best = nid
            if best == "" or best_area <= 0:
                lost.append(rid)
            else:
                current_to_new[rid] = best
        # pre-swap old ids -> current -> new
        old_to_new = {}
        unmapped = []
        for old, cur_id in self.id_map.items():
            if cur_id in current_to_new:
                old_to_new[old] = current_to_new[cur_id]
            else:
                unmapped.append(old)
        self.current_to_new = current_to_new
        self.old_to_new = old_to_new
        self.save_lost = lost
        self.save_unmapped = unmapped
        mapped_current = set(current_to_new.values())
        no_old = [rid for rid in new_ids if rid not in mapped_current]
        print("REWORK|SAVE_MAP|current=%d|mapped=%d|lost=%d|id_map=%d|mapped_old=%d|unmapped_old=%d|new_without_old=%d"
              % (len(self.current), len(current_to_new), len(lost), len(self.id_map),
                 len(old_to_new), len(unmapped), len(no_old)))
        self.save_no_old = no_old

    def country_stats(self):
        rows = {}
        for code, ids in self.by_country.items():
            out_ids = [rid for rid in ids if rid in self.out]
            if not out_ids:
                continue
            area = sum(self.out[rid]["area"] for rid in out_ids)
            pop = sum(self.out[rid]["pop"] for rid in out_ids)
            largest = max(self.out[rid]["area"] for rid in out_ids)
            points = sum(geometry_points(self.out_geom.get(rid)) for rid in out_ids)
            rows[code] = {
                "regions": len(out_ids),
                "source_units": len(ids),
                "area_deg2": round(area, 4),
                "population": round(pop, 2),
                "largest_region_area_deg2": round(largest, 4),
                "largest_region_frac": round(largest / area, 4) if area else 0.0,
                "points": points,
            }
        self.country_stats_out = rows

    def check_candidate(self, candidate):
        errors = []
        if len(candidate) == 0:
            errors.append("empty candidate")
        countries = collections.Counter(e.get("parent_country") for e in candidate.values())
        missing = [c for c in self.by_country if countries.get(c, 0) == 0]
        if missing:
            errors.append("missing countries: %s" % ",".join(missing))
        allowed = {"id", "name", "parent_country", "center_2d", "polygons", "tags", "logistics_penalty"}
        for rid, entry in candidate.items():
            extra = set(entry) - allowed
            if extra:
                errors.append("%s extra fields %s" % (rid, sorted(extra)))
                break
            if not entry.get("polygons"):
                errors.append("%s empty polygons" % rid); break
            if len(entry.get("center_2d", [])) != 2:
                errors.append("%s bad center" % rid); break
        print("REWORK|CHECK|regions=%d|countries=%d|errors=%d" % (len(candidate), len(countries), len(errors)))
        for error in errors[:10]:
            print("REWORK|CHECK_ERROR|" + error)
        return errors

    def run(self, write_candidate=False):
        self.build_units()
        self.build_adjacency()
        for code in sorted(self.by_country):
            self.merge_country(code)
        print("REWORK|MERGE_DONE|regions=%d" % len(self.out))
        self.output_geometry()
        self.build_adjacency_output()
        self.tag_output()
        self.build_candidate()
        errors = self.check_candidate(self.candidate)
        self.build_hooks()
        self.build_save_map()
        self.country_stats()
        total_area = sum(r["area"] for r in self.out.values())
        total_pop = sum(r["pop"] for r in self.out.values())
        print("REWORK|SUMMARY|regions=%d|points=%d|area=%.1f|pop=%.0f|simplify_tol=%.4f"
              % (len(self.out), self.stats["points"], total_area, total_pop,
                 self.stats["simplify_tol"]))
        for code in ("TUR", "ESP", "ROU", "FRA", "GBR", "DEU", "POL", "ITA", "SVN", "USA", "RUS", "CHN"):
            st = self.country_stats_out.get(code)
            if st:
                print("REWORK|KEY|%s|regions=%d|source=%d|largest_frac=%.3f|points=%d"
                      % (code, st["regions"], st["source_units"], st["largest_region_frac"], st["points"]))
        if errors:
            print("REWORK|STATUS|FAIL")
            return 1
        if write_candidate:
            CANDIDATE_DIR.mkdir(parents=True, exist_ok=True)
            save_json(CANDIDATE_DIR / "world_regions_subnational_v12_candidate.json", self.candidate)
            save_json(CANDIDATE_DIR / "region_adjacency_v12_candidate.json", self.adjacency_out)
            save_json(CANDIDATE_DIR / "region_id_map_v12_candidate.json", self.old_to_new)
            save_json(CANDIDATE_DIR / "region_populations_v12_candidate.json", self.hooks_pop)
            save_json(CANDIDATE_DIR / "region_features_v12_candidate.json", self.hooks_feat)
            save_json(CANDIDATE_DIR / "coverage_v12_candidate.json", {
                "params": {
                    "target_scale": TARGET_SCALE, "current_floor": CURRENT_FLOOR,
                    "max_region_area_frac": MAX_REGION_AREA_FRAC,
                    "value_mult": VALUE_MULT, "pop_mult": POP_MULT,
                    "metro_seed_urban": METRO_SEED_URBAN,
                    "metro_radius_deg": METRO_RADIUS_DEG,
                    "simplify_tol": self.stats["simplify_tol"],
                    "vertex_budget": VERTEX_BUDGET,
                },
                "summary": {
                    "regions": len(self.candidate), "points": self.stats["points"],
                    "hole_keyholed": self.stats["holes_keyholed"],
                    "hole_subpixel": self.stats["holes_subpixel"],
                    "bridge_failures": self.stats["bridge_failures"],
                    "dropped_degenerate_rings": self.stats["dropped_rings"],
                    "atomic_raw_fallbacks": self.stats["atomic_raw_fallbacks"],
                    "overseas": self.stats["overseas"], "exclave": self.stats["exclave"],
                    "tiny_island": self.stats["tiny_island"],
                    "hinterland": self.stats["hinterland"],
                    "metros": self.stats["metros"],
                    "save_map_lost": len(self.save_lost),
                    "save_map_unmapped_old": len(self.save_unmapped),
                    "new_without_old": len(self.save_no_old),
                },
                "countries": self.country_stats_out,
            })
            print("REWORK|WROTE_CANDIDATE|%s" % CANDIDATE_DIR)
        else:
            print("REWORK|DRY_RUN_OK|no files written")
        print("REWORK|STATUS|PASS")
        return 0


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def center_distance(a, b):
    return math.hypot(float(a[0]) - float(b[0]), float(a[1]) - float(b[1]))


class RawAdoption:
    """D16 leg 2g keep-all mode: every Natural Earth admin-1 atom is its own region.

    No merge, no value-equalization, no simplification. The parser's keyhole rings are emitted
    verbatim (the 41 hosts are locked), the Vatican tiny-feature floor is kept, and the Region
    Studio Baikonur correction is added as KAZ-17.

    The save-migration map is built from geometry: forward max-overlap from every current
    region, then a reverse ownership map (new region -> best current owner) with a nearest
    fallback for new regions that have no old-overlap owner (KAZ-17 is one: the old Qyzylorda
    ring deliberately excludes the lease hole). Every legacy id in region_id_map.json resolves
    to an id that exists in the raw dataset.
    """

    def __init__(self):
        self.src = load_json(SRC_PATH)
        self.pop = load_json(HOOK_POP_PATH)
        self.keyhole = load_json(KEYHOLE_PATH).get("regions", {})
        use_baseline = BASELINE_SUBNATIONAL.exists() and BASELINE_ID_MAP.exists()
        self.current = load_json(BASELINE_SUBNATIONAL if use_baseline else CURRENT_PATH)
        self.legacy_map = load_json(BASELINE_ID_MAP if use_baseline else ID_MAP_PATH)
        self.baseline_source = str(BASELINE_SUBNATIONAL if use_baseline else CURRENT_PATH)
        self.baikonur = load_json(BAIKONUR_PATH)
        self.locked = self._keyhole_hosts()
        self.keyholed_holes = 0
        self.subpixel_holes = 0
        for polygons in self.keyhole.values():
            for polygon in polygons:
                for hole in polygon.get("holes", []):
                    if hole.get("action") == "keyholed":
                        self.keyholed_holes += 1
                    elif hole.get("action") == "subpixel_drop":
                        self.subpixel_holes += 1
        self.out = {}
        self.host_violations = []
        self.center_changed = []
        self.geom_missing = []
        self.forward = {}
        self.forward_mode = {}
        self.reverse_owner = {}
        self.reverse_mode = {}
        self.legacy_out = {}
        self.legacy_identity = 0
        self.save_stats = {}
        self.validation_errors = []
        self.stats = {}

    # ---------------------------------------------------------------- sources
    def _keyhole_hosts(self):
        hosts = set()
        for rid, polygons in self.keyhole.items():
            for polygon in polygons:
                if any(h.get("action") == "keyholed" for h in polygon.get("holes", [])):
                    hosts.add(rid)
        return hosts

    def _region_geom(self, rings):
        # A ring that spans the antimeridian (ATA-1's polar ring) cannot be unioned in
        # lon/lat 2D; overlap for that one region falls back to centroids.
        for ring in rings:
            xs = [p[0] for p in ring]
            if max(xs) - min(xs) > 180.0:
                return None
        try:
            return clean_geometry(rings)
        except Exception:
            return None

    # ---------------------------------------------------------------- raw output
    def build_output(self):
        t0 = time.time()
        if len(self.src) != RAW_SOURCE_ATOMS:
            raise SystemExit("REWORK|RAW|FAIL|source atoms=%d expected=%d"
                             % (len(self.src), RAW_SOURCE_ATOMS))
        self.out = {}
        self.total_rings = 0
        self.total_points = 0
        self.total_area = 0.0
        self.vat_floor = False
        for rid in sorted(self.src):
            entry = self.src[rid]
            source_rings = [open_ring(ring) for ring in entry["polygons"]]
            rings = [list(ring) for ring in source_rings]
            if rid == "VAT-1" and rid in self.current:
                # Tiny-feature floor: the source ring is below the general triangulable /
                # simplifiable floor. Keep the already-authoritative repaired ring.
                rings = [open_ring(ring) for ring in self.current[rid]["polygons"]]
                self.vat_floor = True
            if rid in self.locked:
                if rings != source_rings:
                    self.host_violations.append(rid)
            geom = self._region_geom(rings)
            if geom is None or geom.is_empty:
                self.geom_missing.append(rid)
                area = 0.0
                geom = None
            else:
                area = geom.area * math.cos(math.radians(geom.centroid.y))
            center_src = (float(entry["center_2d"][0]), float(entry["center_2d"][1]))
            # Keyhole rings deliberately self-touch; shapely contains() is not authoritative
            # for them, so only pass the cleaned geometry for ordinary rings.
            center = representative_center(rings, center_src,
                                           None if rid in self.locked else geom)
            cx = round(float(center[0]), COORD_DECIMALS)
            cy = round(float(center[1]), COORD_DECIMALS)
            if not point_in_rings(cx, cy, rings):
                cx, cy = representative_center(rings, center, None)
                cx = round(float(cx), COORD_DECIMALS)
                cy = round(float(cy), COORD_DECIMALS)
            source_center = (round(center_src[0], COORD_DECIMALS),
                             round(center_src[1], COORD_DECIMALS))
            if (cx, cy) != source_center:
                self.center_changed.append(rid)
            self.out[rid] = {
                "id": rid,
                "name": entry["name"],
                "parent_country": entry["parent_country"],
                "center_2d": [cx, cy],
                "polygons": rings,
                "geom": geom,
                "area": area,
                "pop": float(self.pop.get(rid, 0.0)),
            }
            self.total_rings += len(rings)
            self.total_points += sum(len(ring) for ring in rings)
            self.total_area += area
        self._add_baikonur()
        print("REWORK|RAW|regions=%d|countries=%d|rings=%d|points=%d|area=%.2f|vat_floor=%s|elapsed_ms=%.0f"
              % (len(self.out), len({r["parent_country"] for r in self.out.values()}),
                 self.total_rings, self.total_points, self.total_area, self.vat_floor,
                 (time.time() - t0) * 1000.0))
        print("REWORK|RAW|KEYHOLE|hosts=%d|keyholed_holes=%d|subpixel_holes=%d|host_ring_violations=%d"
              % (len(self.locked), self.keyholed_holes, self.subpixel_holes,
                 len(self.host_violations)))
        print("REWORK|RAW|CENTER|changed=%d|geom_missing=%d|geom_missing_ids=%s"
              % (len(self.center_changed), len(self.geom_missing),
                 ",".join(self.geom_missing[:20]) or "-"))

    def _add_baikonur(self):
        region = self.baikonur
        rid = str(region.get("id", ""))
        if rid != BAIKONUR_ID:
            raise SystemExit("REWORK|RAW|FAIL|baikonur id=%r expected=%s" % (rid, BAIKONUR_ID))
        if rid in self.out:
            raise SystemExit("REWORK|RAW|FAIL|baikonur id collides with an admin-1 atom")
        if str(region.get("parent_country", "")) != "KAZ":
            raise SystemExit("REWORK|RAW|FAIL|baikonur parent is not KAZ")
        rings = [open_ring(ring) for ring in region["polygons"]]
        geom = clean_geometry(rings)
        if geom is None or geom.is_empty:
            self.geom_missing.append(rid)
            area = 0.0
            geom = None
        else:
            area = geom.area * math.cos(math.radians(geom.centroid.y))
        center_src = (float(region["center_2d"][0]), float(region["center_2d"][1]))
        center = representative_center(rings, center_src, geom)
        cx = round(float(center[0]), COORD_DECIMALS)
        cy = round(float(center[1]), COORD_DECIMALS)
        if not point_in_rings(cx, cy, rings):
            cx = round(float(center_src[0]), COORD_DECIMALS)
            cy = round(float(center_src[1]), COORD_DECIMALS)
        self.out[rid] = {
            "id": rid,
            "name": str(region["name"]),
            "parent_country": "KAZ",
            "center_2d": [cx, cy],
            "polygons": rings,
            "geom": geom,
            "area": area,
            "pop": 0.0,
        }
        self.total_rings += len(rings)
        self.total_points += sum(len(ring) for ring in rings)
        self.total_area += area

    def candidate(self):
        data = {}
        for rid in sorted(self.out):
            region = self.out[rid]
            data[rid] = {
                "id": rid,
                "name": region["name"],
                "parent_country": region["parent_country"],
                "center_2d": region["center_2d"],
                "polygons": region["polygons"],
            }
        return data

    # ---------------------------------------------------------------- save migration
    @staticmethod
    def _tree_index(items, geoms):
        if not items:
            return None, []
        tree = STRtree([geoms[rid] for rid in items])
        return tree, list(items)

    def _build_indexes(self):
        self.new_geoms = {rid: r["geom"] for rid, r in self.out.items()
                          if r["geom"] is not None and not r["geom"].is_empty}
        self.new_by_parent = collections.defaultdict(list)
        for rid in sorted(self.out):
            parent = self.out[rid]["parent_country"]
            if rid in self.new_geoms:
                self.new_by_parent[parent].append(rid)
        self.old_geoms = {}
        self.old_by_parent = collections.defaultdict(list)
        for rid, entry in self.current.items():
            geom = clean_geometry(entry.get("polygons", []))
            if geom is None or geom.is_empty:
                continue
            self.old_geoms[rid] = geom
            self.old_by_parent[entry["parent_country"]].append(rid)
        self.new_trees = {}
        for parent, ids in self.new_by_parent.items():
            self.new_trees[parent] = self._tree_index(ids, self.new_geoms)
        self.old_trees = {}
        for parent, ids in self.old_by_parent.items():
            self.old_trees[parent] = self._tree_index(ids, self.old_geoms)

    def _best_overlap(self, geom, ids, geoms, prefer_id=""):
        best_id = ""
        best_area = 0.0
        for index in ids:
            other = geoms[index]
            try:
                area = geom.intersection(other).area
            except Exception:
                continue
            if area > best_area + 1e-12:
                best_area = area
                best_id = index
            elif abs(area - best_area) <= 1e-12 and area > 0.0:
                if index == prefer_id:
                    best_id = index
                elif best_id != prefer_id and index < best_id:
                    best_id = index
        return best_id, best_area

    def _nearest_center(self, center, ids, centers):
        best_id = ""
        best_key = None
        for index in ids:
            key = (center_distance(center, centers[index]), index)
            if best_key is None or key < best_key:
                best_key = key
                best_id = index
        return best_id

    def build_save_map(self):
        t0 = time.time()
        self._build_indexes()
        self.forward = {}
        self.forward_mode = {}
        old_centers = {rid: (float(self.current[rid]["center_2d"][0]),
                            float(self.current[rid]["center_2d"][1]))
                       for rid in self.current}
        new_centers = {rid: (float(r["center_2d"][0]), float(r["center_2d"][1]))
                       for rid, r in self.out.items()}
        for old in sorted(self.current):
            parent = self.current[old]["parent_country"]
            geom = self.old_geoms.get(old)
            tree_ids = self.new_trees.get(parent)
            ids = tree_ids[0].query(geom) if (geom is not None and tree_ids) else []
            candidates = [self.new_by_parent[parent][int(i)] for i in ids] if len(ids) else \
                list(self.new_by_parent.get(parent, []))
            if geom is not None and candidates:
                best, area = self._best_overlap(geom, candidates, self.new_geoms, prefer_id=old)
                if best and area > 0.0:
                    self.forward[old] = best
                    self.forward_mode[old] = "max_overlap"
                    continue
            if candidates and geom is not None:
                best = min(candidates,
                           key=lambda nid: (self.new_geoms[nid].distance(geom), nid))
                self.forward[old] = best
                self.forward_mode[old] = "nearest_geometry"
            elif candidates:
                best = self._nearest_center(old_centers[old], candidates, new_centers)
                self.forward[old] = best
                self.forward_mode[old] = "nearest_center"
            elif self.out:
                # No same-parent raw region (should not happen); global nearest.
                self.forward[old] = min(
                    self.out, key=lambda nid: (center_distance(old_centers[old], new_centers[nid]), nid))
                self.forward_mode[old] = "nearest_center_global"

        self.reverse_owner = {}
        self.reverse_mode = {}
        for rid in sorted(self.out):
            parent = self.out[rid]["parent_country"]
            geom = self.new_geoms.get(rid)
            tree_ids = self.old_trees.get(parent)
            ids = tree_ids[0].query(geom) if (geom is not None and tree_ids) else []
            candidates = [self.old_by_parent[parent][int(i)] for i in ids] if len(ids) else \
                list(self.old_by_parent.get(parent, []))
            owner = ""
            mode = ""
            if geom is not None and candidates:
                owner, area = self._best_overlap(geom, candidates, self.old_geoms)
                if owner and area > 0.0:
                    mode = "max_overlap"
            if not owner and candidates:
                if geom is not None:
                    owner = min(candidates, key=lambda old: (self.old_geoms[old].distance(geom), old))
                    mode = "nearest_geometry"
                else:
                    owner = self._nearest_center(new_centers[rid], candidates, old_centers)
                    mode = "nearest_center"
            if not owner and self.current:
                owner = min(self.current, key=lambda old: (center_distance(new_centers[rid], old_centers[old]), old))
                mode = "nearest_center_global"
            self.reverse_owner[rid] = owner
            self.reverse_mode[rid] = mode

        # Legacy (pre-V11) save ids. Ids that still exist in the raw dataset resolve to
        # themselves; the rest resolve to their current region's forward successor.
        new_ids = set(self.out)
        self.legacy_out = {}
        unmapped = []
        for old, current_id in sorted(self.legacy_map.items()):
            old = str(old)
            current_id = str(current_id)
            if old in new_ids:
                self.legacy_out[old] = old
                self.legacy_identity += 1
            elif current_id in new_ids:
                self.legacy_out[old] = current_id
            elif current_id in self.forward and self.forward[current_id] in new_ids:
                self.legacy_out[old] = self.forward[current_id]
            else:
                unmapped.append(old)
        owners = set(self.forward.values())
        reverse_overlap = sum(1 for mode in self.reverse_mode.values() if mode == "max_overlap")
        reverse_nearest = len(self.reverse_mode) - reverse_overlap
        self.save_stats = {
            "current_regions": len(self.current),
            "current_mapped": len(self.forward),
            "legacy_entries": len(self.legacy_map),
            "legacy_mapped": len(self.legacy_out),
            "legacy_identity": self.legacy_identity,
            "legacy_unmapped": len(unmapped),
            "forward_owners": len(owners),
            "new_without_forward_owner": len(self.out) - len(owners),
            "reverse_overlap": reverse_overlap,
            "reverse_nearest": reverse_nearest,
            "reverse_missing": sum(1 for owner in self.reverse_owner.values() if not owner),
            "forward_fallback": sum(1 for mode in self.forward_mode.values()
                                    if mode != "max_overlap"),
        }
        self.save_unmapped = unmapped
        print("REWORK|RAW|SAVE_MAP|current=%d|current_mapped=%d|legacy=%d|legacy_mapped=%d|identity=%d|unmapped=%d"
              % (len(self.current), len(self.forward), len(self.legacy_map), len(self.legacy_out),
                 self.legacy_identity, len(unmapped)))
        print("REWORK|RAW|SAVE_MAP|forward_owners=%d|new_without_forward_owner=%d|"
              "reverse_overlap=%d|reverse_nearest=%d|reverse_missing=%d|forward_fallback=%d|elapsed_ms=%.0f"
              % (len(owners), len(self.out) - len(owners), reverse_overlap, reverse_nearest,
                 self.save_stats["reverse_missing"], self.save_stats["forward_fallback"],
                 (time.time() - t0) * 1000.0))

    # ---------------------------------------------------------------- validation
    def validate(self):
        errors = []
        if len(self.out) != RAW_REGIONS:
            errors.append("regions=%d expected=%d" % (len(self.out), RAW_REGIONS))
        countries = collections.Counter(r["parent_country"] for r in self.out.values())
        if len(countries) != RAW_COUNTRIES:
            errors.append("countries=%d expected=%d" % (len(countries), RAW_COUNTRIES))
        source_countries = {e["parent_country"] for e in self.src.values()}
        if set(countries) != source_countries:
            missing = sorted(source_countries - set(countries))
            extra = sorted(set(countries) - source_countries)
            errors.append("country set mismatch missing=%s extra=%s" % (missing, extra))
        if BAIKONUR_ID not in self.out:
            errors.append("missing %s" % BAIKONUR_ID)
        if self.total_rings != RAW_RINGS:
            errors.append("rings=%d expected=%d" % (self.total_rings, RAW_RINGS))
        if self.total_points != RAW_POINTS:
            errors.append("points=%d expected=%d" % (self.total_points, RAW_POINTS))
        bad_schema = 0
        bad_center = 0
        bad_center_ids = []
        candidate = self.candidate()
        for rid in sorted(candidate):
            entry = candidate[rid]
            if set(entry) != {"id", "name", "parent_country", "center_2d", "polygons"}:
                bad_schema += 1
            if entry["id"] != rid or not entry["name"] or not entry["parent_country"]:
                bad_schema += 1
            if not entry["polygons"] or any(len(ring) < 3 for ring in entry["polygons"]):
                bad_schema += 1
            cx, cy = float(entry["center_2d"][0]), float(entry["center_2d"][1])
            if not point_in_rings(cx, cy, entry["polygons"]):
                bad_center += 1
                bad_center_ids.append("%s@%s,%s" % (rid, cx, cy))
        if bad_schema:
            errors.append("bad_schema=%d" % bad_schema)
        if bad_center:
            errors.append("bad_center=%d" % bad_center)
        if bad_center_ids:
            print("REWORK|RAW|BAD_CENTER|" + "|".join(bad_center_ids[:10]))
        if self.host_violations:
            errors.append("keyhole host rings changed: %s" % ",".join(self.host_violations))
        excluded = 0
        keyholed = 0
        for rid in sorted(self.locked):
            if rid not in self.out:
                errors.append("keyhole host missing: %s" % rid)
                continue
            rings = self.out[rid]["polygons"]
            for polygon in self.keyhole.get(rid, []):
                for hole in polygon.get("holes", []):
                    if hole.get("action") != "keyholed":
                        continue
                    keyholed += 1
                    point = hole.get("test_point")
                    if not point or len(point) < 2:
                        errors.append("keyhole test point missing: %s" % rid)
                        continue
                    if not point_in_rings(float(point[0]), float(point[1]), rings):
                        excluded += 1
        if keyholed != self.keyholed_holes:
            errors.append("keyhole holes=%d expected=%d" % (keyholed, self.keyholed_holes))
        if excluded != keyholed:
            errors.append("keyholed holes excluded=%d/%d" % (excluded, keyholed))
        if self.save_stats.get("legacy_unmapped", 0) != 0:
            errors.append("legacy unmapped=%d" % self.save_stats["legacy_unmapped"])
        if self.save_stats.get("legacy_mapped", 0) != len(self.legacy_map):
            errors.append("legacy mapped=%d expected=%d"
                          % (self.save_stats["legacy_mapped"], len(self.legacy_map)))
        if self.save_stats.get("current_mapped", 0) != len(self.current):
            errors.append("current mapped=%d expected=%d"
                          % (self.save_stats["current_mapped"], len(self.current)))
        if self.save_stats.get("reverse_missing", 0) != 0:
            errors.append("new regions without reverse owner=%d"
                          % self.save_stats["reverse_missing"])
        self.validation_errors = errors
        print("REWORK|RAW|VALIDATE|regions=%d|countries=%d|rings=%d|points=%d|bad_schema=%d|bad_center=%d|"
              "keyholed=%d|excluded=%d|host_violations=%d|save_unmapped=%d|errors=%d"
              % (len(self.out), len(countries), self.total_rings, self.total_points,
                 bad_schema, bad_center, keyholed, excluded, len(self.host_violations),
                 self.save_stats.get("legacy_unmapped", 0), len(errors)))
        for error in errors[:20]:
            print("REWORK|RAW|VALIDATE_ERROR|" + error)
        return errors

    # ---------------------------------------------------------------- writes
    def write_staging(self):
        STAGING_DIR.mkdir(parents=True, exist_ok=True)
        save_json(STAGED_SUBNATIONAL, self.candidate())
        save_json(STAGED_ID_MAP, self.legacy_out)
        reverse = {}
        for rid in sorted(self.out):
            owner = self.reverse_owner.get(rid, "")
            reverse[rid] = {
                "old_region": owner,
                "mode": self.reverse_mode.get(rid, ""),
                "overlap_deg2": round(self.new_geoms[rid].intersection(self.old_geoms[owner]).area, 8)
                if (rid in self.new_geoms and owner in self.old_geoms) else 0.0,
            }
        save_json(STAGED_REVERSE_OWNER, reverse)
        audit = {
            "mode": "keep-all",
            "source_atoms": len(self.src),
            "regions": len(self.out),
            "countries": len({r["parent_country"] for r in self.out.values()}),
            "rings": self.total_rings,
            "points": self.total_points,
            "area_deg2": round(self.total_area, 4),
            "keyhole_hosts": len(self.locked),
            "keyholed_holes": self.keyholed_holes,
            "subpixel_holes": self.subpixel_holes,
            "vat_floor": self.vat_floor,
            "center_changed": len(self.center_changed),
            "center_changed_ids": sorted(self.center_changed),
            "geom_missing": sorted(self.geom_missing),
            "save_map": self.save_stats,
            "staged_files": {},
        }
        for path in (STAGED_SUBNATIONAL, STAGED_ID_MAP, STAGED_REVERSE_OWNER):
            audit["staged_files"][path.name] = {
                "sha256": sha256_file(path),
                "size": path.stat().st_size,
            }
        save_json(STAGED_AUDIT, audit)
        for name, info in audit["staged_files"].items():
            print("REWORK|RAW|STAGED|%s|size=%d|sha256=%s" % (name, info["size"], info["sha256"]))
        print("REWORK|RAW|STAGED|next=python generate_world_stats.py --regions %s --out-dir %s"
              % (STAGED_SUBNATIONAL, STAGED_STATS))
        return audit

    def run(self, write_staging=False):
        print("REWORK|RAW|BASELINE|regions=%d|legacy=%d|path=%s"
              % (len(self.current), len(self.legacy_map), self.baseline_source))
        self.build_output()
        self.build_save_map()
        errors = self.validate()
        if errors:
            print("REWORK|RAW|STATUS|FAIL")
            return 1
        if write_staging:
            self.write_staging()
        else:
            print("REWORK|RAW|DRY_RUN_OK|no files written")
        print("REWORK|RAW|STATUS|PASS")
        return 0


# --------------------------------------------------------------------------- staging seal/install

def _load_staged_subnational(path):
    data = load_json(path)
    if not isinstance(data, dict):
        raise SystemExit("SEAL|FAIL|cannot load staged subnational: %s" % path)
    return data


def _verify_raw_candidate(candidate):
    errors = []
    if len(candidate) != RAW_REGIONS:
        errors.append("regions=%d expected=%d" % (len(candidate), RAW_REGIONS))
    countries = collections.Counter(e.get("parent_country") for e in candidate.values())
    if len(countries) != RAW_COUNTRIES:
        errors.append("countries=%d expected=%d" % (len(countries), RAW_COUNTRIES))
    bad_schema = 0
    bad_center = 0
    allowed = {"id", "name", "parent_country", "center_2d", "polygons"}
    for rid, entry in candidate.items():
        if set(entry) != allowed:
            bad_schema += 1
        elif entry.get("id") != rid:
            bad_schema += 1
        polygons = entry.get("polygons", [])
        if not polygons or any(len(ring) < 3 for ring in polygons):
            bad_schema += 1
            continue
        center = entry.get("center_2d", [])
        if len(center) != 2:
            bad_schema += 1
            continue
        if not point_in_rings(float(center[0]), float(center[1]), polygons):
            bad_center += 1
    if bad_schema:
        errors.append("bad_schema=%d" % bad_schema)
    if bad_center:
        errors.append("bad_center=%d" % bad_center)
    if BAIKONUR_ID not in candidate:
        errors.append("missing %s" % BAIKONUR_ID)
    return errors


def seal_staging():
    errors = []
    candidate = _load_staged_subnational(STAGED_SUBNATIONAL)
    errors.extend(_verify_raw_candidate(candidate))
    keyhole = load_json(KEYHOLE_PATH).get("regions", {})
    keyholed = 0
    excluded = 0
    for rid in sorted(candidate):
        for polygon in keyhole.get(rid, []):
            for hole in polygon.get("holes", []):
                if hole.get("action") != "keyholed":
                    continue
                keyholed += 1
                point = hole.get("test_point")
                if not point or len(point) < 2:
                    errors.append("keyhole test point missing: %s" % rid)
                    continue
                if not point_in_rings(float(point[0]), float(point[1]), candidate[rid]["polygons"]):
                    excluded += 1
    if excluded != keyholed:
        errors.append("keyholed excluded=%d/%d" % (excluded, keyholed))

    id_map = load_json(STAGED_ID_MAP)
    if len(id_map) != RAW_ID_MAP_ENTRIES:
        errors.append("id_map entries=%d expected=%d" % (len(id_map), RAW_ID_MAP_ENTRIES))
    missing_targets = [old for old, new in id_map.items() if new not in candidate]
    if missing_targets:
        errors.append("id_map targets missing=%d (%s)"
                      % (len(missing_targets), ",".join(missing_targets[:10])))

    stats = load_json(STAGED_STATS / "world_stats.json")
    pops = load_json(STAGED_STATS / "region_populations.json")
    feats = load_json(STAGED_STATS / "region_features.json")
    coverage = load_json(STAGED_STATS / "coverage_report.json")
    if not isinstance(stats, dict) or not stats:
        errors.append("missing staged world_stats.json")
    else:
        if set(stats.get("regions", {})) != set(candidate):
            errors.append("world_stats regions=%d expected=%d"
                          % (len(stats.get("regions", {})), len(candidate)))
        country_total = sum(int(c.get("population", 0))
                            for c in stats.get("countries", {}).values())
        region_total = sum(int(r.get("population", 0))
                           for r in stats.get("regions", {}).values())
        hook_total = sum(int(value) for value in pops.values())
        if country_total != region_total or hook_total != country_total:
            errors.append("population sum mismatch country=%d regions=%d hooks=%d"
                          % (country_total, region_total, hook_total))
        region_basis = stats.get("meta", {}).get("region_basis", {})
        if region_basis.get("sha256") != sha256_file(STAGED_SUBNATIONAL):
            errors.append("world_stats region_basis sha does not match staged subnational")
        if len(pops) != RAW_REGIONS:
            errors.append("region_populations entries=%d expected=%d" % (len(pops), RAW_REGIONS))
        if len(feats) != RAW_REGIONS:
            errors.append("region_features entries=%d expected=%d" % (len(feats), RAW_REGIONS))
        summary = coverage.get("summary", {}) if isinstance(coverage, dict) else {}
        if summary.get("regions_present") != RAW_REGIONS:
            errors.append("coverage regions_present=%s expected=%d"
                          % (summary.get("regions_present"), RAW_REGIONS))
        if summary.get("countries_present") != RAW_COUNTRIES:
            errors.append("coverage countries_present=%s expected=%d"
                          % (summary.get("countries_present"), RAW_COUNTRIES))

    files = []
    for name in ("world_regions_subnational.json", "region_id_map.json"):
        files.append((STAGING_DIR / name, ASSETS / name))
    for name in RAW_STATS_FILES:
        files.append((STAGED_STATS / name, ASSETS / name))
    entries = []
    for staged, target in files:
        if not staged.exists():
            errors.append("missing staged file: %s" % staged)
            continue
        entries.append({
            "staged": str(staged),
            "target": str(target),
            "name": staged.name,
            "sha256": sha256_file(staged),
            "size": staged.stat().st_size,
        })
    untouched = {}
    for name, path in UNTOUCHED_ASSETS.items():
        if not path.exists():
            errors.append("missing untouched asset: %s" % path)
            continue
        untouched[name] = sha256_file(path)
    if errors:
        print("SEAL|FAIL|errors=%d" % len(errors))
        for error in errors[:30]:
            print("SEAL|ERROR|" + error)
        return 1
    manifest = {
        "mode": "keep-all",
        "region_count": len(candidate),
        "files": entries,
        "untouched": untouched,
    }
    save_json(INSTALL_MANIFEST, manifest)
    print("SEAL|PASS|files=%d|regions=%d|keyholed=%d|excluded=%d"
          % (len(entries), len(candidate), keyholed, excluded))
    for entry in entries:
        print("SEAL|FILE|%s|size=%d|sha256=%s" % (entry["name"], entry["size"], entry["sha256"]))
    for name, digest in untouched.items():
        print("SEAL|UNTOUCHED|%s|sha256=%s" % (name, digest))
    print("SEAL|MANIFEST|%s" % INSTALL_MANIFEST)
    return 0


def install_staging():
    if not INSTALL_MANIFEST.exists():
        print("INSTALL|FAIL|manifest missing: %s" % INSTALL_MANIFEST)
        return 1
    manifest = load_json(INSTALL_MANIFEST)
    errors = []
    expected_targets = {path.resolve() for path in RAW_AUTHORITATIVE.values()}
    declared_targets = {Path(entry["target"]).resolve() for entry in manifest.get("files", [])}
    if declared_targets != expected_targets:
        print("INSTALL|FAIL|manifest target set does not match the authoritative file set")
        print("INSTALL|ERROR|declared=%s" % sorted(str(p) for p in declared_targets))
        return 1
    staging_root = STAGING_DIR.resolve()
    for entry in manifest.get("files", []):
        staged = Path(entry["staged"])
        target = Path(entry["target"])
        if staging_root not in staged.resolve().parents:
            errors.append("staged file outside staging dir: %s" % staged)
        if not staged.exists():
            errors.append("staged missing: %s" % staged)
            continue
        digest = sha256_file(staged)
        if digest != entry["sha256"]:
            errors.append("staged hash drift: %s" % staged.name)
        if not target.parent.exists():
            errors.append("target directory missing: %s" % target.parent)
    for name, digest in manifest.get("untouched", {}).items():
        path = UNTOUCHED_ASSETS.get(name)
        if path is None or not path.exists() or sha256_file(path) != digest:
            errors.append("untouched asset changed since seal: %s" % name)
    if errors:
        print("INSTALL|FAIL|precheck errors=%d" % len(errors))
        for error in errors[:20]:
            print("INSTALL|ERROR|" + error)
        return 1

    # Back up the current authoritative files into staging so a failed install can be rolled
    # back; the backups are outside assets and are never installed.
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    BASELINE_DIR.mkdir(parents=True, exist_ok=True)
    # Keep the first pre-raw dataset permanently: later re-installs overwrite backup/ with the
    # already-raw files, but the save-migration generator must always see the 1,086 baseline.
    for name in ("world_regions_subnational.json", "region_id_map.json"):
        target = ASSETS / name
        baseline = BASELINE_DIR / name
        if target.exists() and not baseline.exists():
            shutil.copyfile(target, baseline)
            print("INSTALL|BASELINE|%s|sha256=%s" % (name, sha256_file(baseline)))
    backups = {}
    for entry in manifest["files"]:
        target = Path(entry["target"])
        if target.exists():
            backup = BACKUP_DIR / target.name
            shutil.copyfile(target, backup)
            backups[target.name] = {"path": str(backup), "sha256": sha256_file(backup)}
    installed = []
    try:
        for entry in manifest["files"]:
            shutil.copyfile(Path(entry["staged"]), Path(entry["target"]))
            digest = sha256_file(Path(entry["target"]))
            if digest != entry["sha256"]:
                raise RuntimeError("post-copy hash mismatch: %s" % entry["name"])
            installed.append(entry["name"])
    except Exception as error:  # noqa: BLE001  (restore then report)
        print("INSTALL|FAIL|%s" % error)
        for name, info in backups.items():
            try:
                shutil.copyfile(Path(info["path"]), ASSETS / name)
            except Exception as restore_error:  # noqa: BLE001
                print("INSTALL|RESTORE_FAIL|%s|%s" % (name, restore_error))
        return 1
    print("INSTALL|PASS|files=%d|%s" % (len(installed), ",".join(sorted(installed))))
    for entry in manifest["files"]:
        print("INSTALL|FILE|%s|sha256=%s" % (entry["name"], entry["sha256"]))
    for name, digest in manifest.get("untouched", {}).items():
        path = UNTOUCHED_ASSETS[name]
        if sha256_file(path) != digest:
            print("INSTALL|FAIL|untouched asset changed: %s" % name)
            return 1
        print("INSTALL|UNTOUCHED_OK|%s|sha256=%s" % (name, digest))
    return 0


def check_existing(path):
    data = load_json(path)
    if not isinstance(data, dict):
        print("REWORK|CHECK|FAIL|not a dictionary")
        return 1
    print("REWORK|CHECK_FILE|regions=%d|path=%s" % (len(data), path))
    countries = collections.Counter(e.get("parent_country") for e in data.values())
    keyhole = load_json(KEYHOLE_PATH).get("regions", {})
    allowed = {"id", "name", "parent_country", "center_2d", "polygons", "tags", "logistics_penalty"}
    bad = 0
    bad_center = 0
    keyholed = 0
    excluded = 0
    for rid, entry in data.items():
        if set(entry) - allowed:
            bad += 1
        if entry.get("id") != rid:
            bad += 1
        polygons = entry.get("polygons", [])
        if not polygons:
            bad += 1
            continue
        center = entry.get("center_2d", [])
        if len(center) != 2 or not point_in_rings(float(center[0]), float(center[1]), polygons):
            bad_center += 1
        for polygon in keyhole.get(rid, []):
            for hole in polygon.get("holes", []):
                if hole.get("action") != "keyholed":
                    continue
                keyholed += 1
                point = hole.get("test_point")
                if point and len(point) >= 2 and \
                        not point_in_rings(float(point[0]), float(point[1]), polygons):
                    excluded += 1
    print("REWORK|CHECK_FILE|countries=%d|bad=%d|bad_center=%d|keyholed=%d|excluded=%d"
          % (len(countries), bad, bad_center, keyholed, excluded))
    ok = bad == 0 and bad_center == 0 and keyholed > 0 and excluded == keyholed
    print("REWORK|CHECK_FILE|" + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write-candidate", action="store_true",
                        help="write candidate files under d16_v12_candidate/ (never authoritative assets)")
    parser.add_argument("--keep-all", action="store_true",
                        help="D16 leg 2g raw mode: emit every admin-1 atom (4,590) + KAZ-17; no merging")
    parser.add_argument("--write-staging", action="store_true",
                        help="with --keep-all: write the raw output to d16_leg2g_out/ (never assets)")
    parser.add_argument("--seal-staging", action="store_true",
                        help="verify d16_leg2g_out/ (subnational, id map, stats) and write install_manifest.json")
    parser.add_argument("--install-authoritative", action="store_true",
                        help="copy the sealed staged files into assets/ (requires sandbox escalation)")
    parser.add_argument("--check", metavar="PATH",
                        help="validate an existing region JSON without writing")
    args = parser.parse_args()
    if args.install_authoritative:
        sys.exit(install_staging())
    if args.seal_staging:
        sys.exit(seal_staging())
    if args.check:
        sys.exit(check_existing(Path(args.check)))
    if args.keep_all:
        if args.write_candidate:
            print("REWORK|FAIL|--keep-all uses --write-staging, not --write-candidate")
            sys.exit(2)
        rework = RawAdoption()
        sys.exit(rework.run(write_staging=args.write_staging))
    if args.write_staging:
        print("REWORK|FAIL|--write-staging requires --keep-all")
        sys.exit(2)
    rework = Rework()
    sys.exit(rework.run(write_candidate=args.write_candidate))


if __name__ == "__main__":
    main()
