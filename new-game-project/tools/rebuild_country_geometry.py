#!/usr/bin/env python3
"""rebuild_country_geometry.py — D16 leg 2h country geometry parity (201 countries).

Rebuilds `assets/world_regions.json` as the union of each country's adopted subnational
regions, so the 3D globe country land/border and the 2D Plan country layer share the exact
linework of the Natural Earth admin-1 state borders. IDs, country set and gameplay data are
unchanged; ATA keeps the existing authored country geometry (its polar ring is not
antimeridian-safe to dissolve); country holes are dropped exactly like the previous country
layer (enclave countries are rendered on top).

Safety:
  * dry-run by default (validates and prints; writes nothing);
  * --write-staging writes only d16_country_out/ at the repo root (never assets);
  * --seal-staging verifies the staged file and writes its install manifest;
  * --install-authoritative copies the sealed file into assets (requires the sandbox
    escalation), backs up the previous file, verifies hashes, and refuses on any drift.
  * world_adjacency.json is deliberately left unchanged (the visual country swap does not
    change the gameplay adjacency graph; the geometry-derived diff is reported separately).

Run from the repo root:
  python new-game-project/tools/rebuild_country_geometry.py
  python new-game-project/tools/rebuild_country_geometry.py --write-staging
  python new-game-project/tools/rebuild_country_geometry.py --seal-staging
  python new-game-project/tools/rebuild_country_geometry.py --install-authoritative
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

from shapely.geometry import mapping
from shapely.ops import unary_union

TOOLS_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(PROJECT_ROOT))
sys.path.insert(0, str(TOOLS_DIR))
import parse_ne_admin1 as pnp  # noqa: E402
import regenerate_regions_v12 as rv  # noqa: E402

ASSETS = PROJECT_ROOT / "assets"
SUBNATIONAL_PATH = ASSETS / "world_regions_subnational.json"
COUNTRY_PATH = ASSETS / "world_regions.json"
ADJACENCY_PATH = ASSETS / "world_adjacency.json"
STAGING_DIR = PROJECT_ROOT.parent / "d16_country_out"
BASELINE_DIR = STAGING_DIR / "baseline"
BASELINE_COUNTRY = BASELINE_DIR / "world_regions.json"
STAGED_COUNTRY = STAGING_DIR / "world_regions.json"
STAGED_AUDIT = STAGING_DIR / "country_audit.json"
INSTALL_MANIFEST = STAGING_DIR / "install_manifest.json"

EXPECTED_COUNTRIES = 201
EXPECTED_POINTS = 520_913
EXPECTED_RINGS = 4_202
## Targeted DNK clean. The union's Greenland ring (DNK, 15,552 pts) is geometrically valid in
## shapely but rejected by Godot's ear-clipping triangulator; a 0.002° clean (12,736 pts,
## ~0.2 km) makes it triangulable while keeping every other country's union exact (Croatia,
## Bosnia, Ukraine, Serbia, ...). ATA keeps its authored geometry (polar ring, pre-existing
## 3D coverage limitation).
COUNTRY_DNK_SIMPLIFY_DEG = 0.002


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def save_json(path, data, indent=2):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(data, handle, ensure_ascii=False, indent=indent)
        handle.write("\n")


def count_points(rings):
    return sum(len(ring) for ring in rings)


def country_area_deg2(rings):
    total = 0.0
    for ring in rings:
        total += abs(pnp.polygon_signed_area(ring))
    if not rings:
        return 0.0
    largest = max(rings, key=len)
    lat = sum(point[1] for point in largest) / max(1, len(largest))
    return total * max(0.15, math.cos(math.radians(lat)))


class CountryRebuild:
    def __init__(self):
        self.sub = load_json(SUBNATIONAL_PATH)
        self.old = load_json(BASELINE_COUNTRY if BASELINE_COUNTRY.exists() else COUNTRY_PATH)
        self.old_source = str(BASELINE_COUNTRY if BASELINE_COUNTRY.exists() else COUNTRY_PATH)
        self.by_parent = collections.defaultdict(list)
        for rid, entry in self.sub.items():
            self.by_parent[entry["parent_country"]].append(rid)
        self.regions = {}
        self.stats = {}
        self.errors = []

    def build(self):
        t0 = time.time()
        stats = collections.defaultdict(int)
        for code in sorted(self.by_parent):
            if code == "ATA":
                # Antarctica's polar ring spans the antimeridian; keep the authored country
                # geometry rather than unioning it in lon/lat 2D (documented special case).
                rings = [list(ring) for ring in self.old[code]["polygons"]]
                self.regions[code] = rings
                continue
            geoms = []
            for rid in self.by_parent[code]:
                geom = rv.clean_geometry(self.sub[rid]["polygons"])
                if geom is not None and not geom.is_empty:
                    geoms.append(geom)
            if not geoms:
                self.regions[code] = []
                continue
            union = unary_union(geoms)
            if code == "DNK":
                union = union.simplify(COUNTRY_DNK_SIMPLIFY_DEG, preserve_topology=True)
            rings, _outers, _report = pnp.geometry_rings(
                mapping(union), pnp.HOLE_MODE_DROP, pnp.HOLE_MIN_TRUE_AREA_DEG2, stats)
            self.regions[code] = rings
        self.stats = {
            "countries": len(self.regions),
            "points": sum(count_points(rings) for rings in self.regions.values()),
            "rings": sum(len(rings) for rings in self.regions.values()),
            "holes_dropped": stats["holes_dropped"],
            "holes_subpixel": stats["holes_subpixel"],
            "bridge_failures": stats["bridge_failures"],
            "elapsed_ms": round((time.time() - t0) * 1000.0, 1),
        }
        print("COUNTRY|REGIONS|countries=%d|points=%d|rings=%d|holes_dropped=%d|subpixel=%d|failures=%d|elapsed_ms=%.1f"
              % (self.stats["countries"], self.stats["points"], self.stats["rings"],
                 self.stats["holes_dropped"], self.stats["holes_subpixel"],
                 self.stats["bridge_failures"], self.stats["elapsed_ms"]))
        print("COUNTRY|BASELINE|path=%s|countries=%d" % (self.old_source, len(self.old)))

    def validate(self):
        errors = self.errors
        parents = set(self.by_parent)
        if set(self.regions) != parents:
            errors.append("country set mismatch: missing=%s extra=%s"
                          % (sorted(parents - set(self.regions)), sorted(set(self.regions) - parents)))
        if len(self.regions) != EXPECTED_COUNTRIES:
            errors.append("countries=%d expected=%d" % (len(self.regions), EXPECTED_COUNTRIES))
        if set(self.regions) != set(self.old):
            errors.append("country id set differs from the authored layer")
        points = sum(count_points(polys) for polys in self.regions.values())
        total_rings = sum(len(polys) for polys in self.regions.values())
        if points != EXPECTED_POINTS:
            errors.append("points=%d expected=%d" % (points, EXPECTED_POINTS))
        if total_rings != EXPECTED_RINGS:
            errors.append("rings=%d expected=%d" % (total_rings, EXPECTED_RINGS))
        if self.regions.get("ATA") != [list(ring) for ring in self.old["ATA"]["polygons"]]:
            errors.append("ATA special-case geometry changed")
        empty = [code for code, polys in self.regions.items() if not polys]
        if empty:
            errors.append("empty countries: %s" % ",".join(empty[:10]))
        bad_rings = 0
        for code, polys in self.regions.items():
            for ring in polys:
                if len(ring) < 3 or len({(p[0], p[1]) for p in ring}) < 3:
                    bad_rings += 1
        if bad_rings:
            errors.append("degenerate rings=%d" % bad_rings)
        area_old = sum(country_area_deg2(self.old[c]["polygons"]) for c in self.old)
        area_new = sum(country_area_deg2(polys) for polys in self.regions.values())
        delta = 100.0 * (area_new - area_old) / area_old
        if abs(delta) > 0.5:
            errors.append("total area delta %.3f%%" % delta)
        print("COUNTRY|VALIDATE|countries=%d|points=%d|rings=%d|empty=%d|bad_rings=%d|"
              "area_old=%.2f|area_new=%.2f|delta=%.4f%%|errors=%d"
              % (len(self.regions), points, total_rings, len(empty), bad_rings,
                 area_old, area_new, delta, len(errors)))
        for error in errors[:20]:
            print("COUNTRY|ERROR|" + error)
        return errors

    def candidate(self):
        return {code: {"id": code, "polygons": self.regions[code]} for code in sorted(self.regions)}

    def write_staging(self):
        STAGING_DIR.mkdir(parents=True, exist_ok=True)
        save_json(STAGED_COUNTRY, self.candidate(), indent=2)
        audit = {
            "mode": "country-parity",
            "countries": len(self.regions),
            "points": sum(count_points(rings) for rings in self.regions.values()),
            "rings": sum(len(rings) for rings in self.regions.values()),
            "holes_dropped": self.stats["holes_dropped"],
            "baseline": self.old_source,
            "ata": "authored geometry kept",
            "staged": {
                "path": str(STAGED_COUNTRY),
                "sha256": sha256_file(STAGED_COUNTRY),
                "size": STAGED_COUNTRY.stat().st_size,
            },
        }
        save_json(STAGED_AUDIT, audit, indent=2)
        print("COUNTRY|STAGED|size=%d|sha256=%s" % (audit["staged"]["size"], audit["staged"]["sha256"]))
        print("COUNTRY|NEXT|python new-game-project/tools/rebuild_country_geometry.py --seal-staging")

    def run(self, write_staging=False):
        self.build()
        errors = self.validate()
        if errors:
            print("COUNTRY|STATUS|FAIL")
            return 1
        if write_staging:
            self.write_staging()
        else:
            print("COUNTRY|DRY_RUN_OK|no files written")
        print("COUNTRY|STATUS|PASS")
        return 0


def seal_staging():
    errors = []
    data = load_json(STAGED_COUNTRY) if STAGED_COUNTRY.exists() else {}
    if not data:
        errors.append("missing staged country file")
    else:
        if len(data) != EXPECTED_COUNTRIES:
            errors.append("staged countries=%d expected=%d" % (len(data), EXPECTED_COUNTRIES))
        allowed = {"id", "polygons"}
        points = 0
        rings = 0
        for code, entry in data.items():
            if set(entry) != allowed or entry.get("id") != code:
                errors.append("bad schema: %s" % code)
                break
            rings += len(entry.get("polygons", []))
            points += count_points(entry.get("polygons", []))
        if points != EXPECTED_POINTS:
            errors.append("staged points=%d expected=%d" % (points, EXPECTED_POINTS))
        if rings != EXPECTED_RINGS:
            errors.append("staged rings=%d expected=%d" % (rings, EXPECTED_RINGS))
        for code in ("ATA", "KAZ", "HRV", "UKR", "USA", "RUS"):
            if code not in data:
                errors.append("missing country %s" % code)
    untouched = {}
    for name, path in (("world_adjacency.json", ADJACENCY_PATH),):
        if not path.exists():
            errors.append("missing untouched asset %s" % path)
        else:
            untouched[name] = sha256_file(path)
    if errors:
        print("COUNTRY_SEAL|FAIL|errors=%d" % len(errors))
        for error in errors[:20]:
            print("COUNTRY_SEAL|ERROR|" + error)
        return 1
    manifest = {
        "mode": "country-parity",
        "staged": {"path": str(STAGED_COUNTRY), "sha256": sha256_file(STAGED_COUNTRY),
                   "size": STAGED_COUNTRY.stat().st_size},
        "target": str(COUNTRY_PATH),
        "untouched": untouched,
        "baseline": sha256_file(BASELINE_COUNTRY) if BASELINE_COUNTRY.exists()
        else sha256_file(COUNTRY_PATH),
    }
    save_json(INSTALL_MANIFEST, manifest, indent=2)
    print("COUNTRY_SEAL|PASS|countries=%d|points=%d|rings=%d|sha256=%s"
          % (len(data), points, rings, manifest["staged"]["sha256"]))
    for name, digest in untouched.items():
        print("COUNTRY_SEAL|UNTOUCHED|%s|sha256=%s" % (name, digest))
    print("COUNTRY_SEAL|MANIFEST|%s" % INSTALL_MANIFEST)
    return 0


def install_authoritative():
    if not INSTALL_MANIFEST.exists():
        print("COUNTRY_INSTALL|FAIL|manifest missing")
        return 1
    manifest = load_json(INSTALL_MANIFEST)
    staged = Path(manifest["staged"]["path"])
    target = Path(manifest["target"])
    errors = []
    if not staged.exists() or sha256_file(staged) != manifest["staged"]["sha256"]:
        errors.append("staged hash drift")
    if target.resolve() != COUNTRY_PATH.resolve():
        errors.append("target is not world_regions.json")
    for name, digest in manifest.get("untouched", {}).items():
        path = ADJACENCY_PATH if name == "world_adjacency.json" else None
        if path is None or sha256_file(path) != digest:
            errors.append("untouched asset changed: %s" % name)
    if errors:
        print("COUNTRY_INSTALL|FAIL|errors=%d" % len(errors))
        for error in errors:
            print("COUNTRY_INSTALL|ERROR|" + error)
        return 1
    BASELINE_DIR.mkdir(parents=True, exist_ok=True)
    if target.exists() and not BASELINE_COUNTRY.exists():
        shutil.copyfile(target, BASELINE_COUNTRY)
        print("COUNTRY_INSTALL|BASELINE|sha256=%s" % sha256_file(BASELINE_COUNTRY))
    backup = STAGING_DIR / "backup_world_regions.json"
    if target.exists():
        shutil.copyfile(target, backup)
    try:
        shutil.copyfile(staged, target)
        digest = sha256_file(target)
        if digest != manifest["staged"]["sha256"]:
            raise RuntimeError("post-copy hash mismatch")
    except Exception as error:  # noqa: BLE001
        print("COUNTRY_INSTALL|FAIL|%s" % error)
        if backup.exists():
            shutil.copyfile(backup, target)
        return 1
    print("COUNTRY_INSTALL|PASS|sha256=%s|size=%d" % (digest, target.stat().st_size))
    for name, expected in manifest.get("untouched", {}).items():
        path = ADJACENCY_PATH
        actual = sha256_file(path)
        if actual != expected:
            print("COUNTRY_INSTALL|FAIL|untouched changed: %s" % name)
            return 1
        print("COUNTRY_INSTALL|UNTOUCHED_OK|%s|sha256=%s" % (name, actual))
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write-staging", action="store_true")
    parser.add_argument("--seal-staging", action="store_true")
    parser.add_argument("--install-authoritative", action="store_true")
    args = parser.parse_args()
    if args.install_authoritative:
        sys.exit(install_authoritative())
    if args.seal_staging:
        sys.exit(seal_staging())
    sys.exit(CountryRebuild().run(write_staging=args.write_staging))


if __name__ == "__main__":
    main()
