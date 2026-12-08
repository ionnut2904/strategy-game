extends SceneTree

## regenerate_regions_v11.gd — Milestone B1 amendment / D16 gated region regeneration.
##
## LOCKED VARIANT (D16 Checkpoint 2 FINAL, 2026-12-08 — reality-first): rebuild the
## authoritative subnational dataset from the Natural Earth admin-1 CANDIDATE set.
## A candidate region is kept if any criterion fires:
##
##   K1    largest true area in its parent country
##   K2    contains the country's capital (nearest-region fallback for coastal misses)
##   K3    cos-latitude-corrected area >= AREA_FLOOR_DEG2 (8 deg^2)
##   K6    sole land contact of the country with a declared neighbour country
##   QUOTA its urban_center_pop ranks in the parent country's top QUOTA_TOP_N (3)
##   H2    >= 1 resource/industry site (inert in B1: sites are 0)
##
## K5 (same-country hub neighbours) is REMOVED — at admin-1 granularity it kept
## two-thirds of the source and is anti-correlated with country size (leg 2a), so a
## higher threshold produced a perverse selection (Malta kept, France dissolved).
##
## QUOTA semantics (D16 leg 2a-quota §1.2):
##   * ranks per parent over regions with urban_center_pop >= QUOTA_CENTER_MIN_POP
##     (zero-centre regions are never quota-eligible; they survive structurally);
##   * the capital is ranked like any other region — K2 keeps it independently, so a
##     capital outside the top N is the documented N+1 case (never dropped);
##   * ties are deterministic: (urban_center_pop desc, corrected area desc, region code
##     asc), so the quota is a hard top-N rather than "keep all tied";
##   * the quota replaces the global H1c population threshold — there is no global
##     population cut in this variant.
##
## ISOLATED-SPECK ABSORB (< SPECK_ABSORB_AREA_DEG2, no urban centre >=
## SPECK_KEEP_CENTER_MIN, not a capital, not a sole border, not otherwise kept) is a
## REAL merge: the speck's rings are appended to the country's largest region. The
## analysis tool only simulates a virtual merge edge; this tool owns the output geometry.
##
## Merge rules for every other non-kept region (unchanged from alpha.41):
##   - Non-kept regions form connected components over same-country adjacency.
##   - A component with kept neighbours merges into the kept neighbour with the longest
##     shared border (tie: lowest region code).
##   - A component with no kept neighbour survives as one merged region (largest member
##     keeps its id/name); regions cannot merge across ocean.
##   - Geometry is dissolved with Geometry2D.merge_polygons in scaled space; antimeridian
##     /degenerate shapes fall back to multi-polygon appends.
##
## Inputs (the gated run MUST rank the 4,590 CANDIDATE regions, so the candidate hook is
## required; a missing/short hook is a hard failure — there is no silent fallback to the
## 893-key authoritative hooks):
##   res://assets/data_sources/provisional/ne_admin1_regions.json
##   res://assets/data_sources/provisional/hooks_candidate/region_features.json
##   res://assets/data_sources/provisional/hooks_candidate/region_populations.json
##   res://assets/world_regions.json · world_adjacency.json · capital_cities.json
##
## Outputs (only with WRITE=1, and only when the produced count == EXPECTED):
##   assets/world_regions_subnational.json  (DEFAULT_EXPECTED = 1086 regions)
##   assets/region_id_map.json              candidate -> output ids.  Ids that only the
##                                          pre-swap authoritative dataset had (old 893
##                                          saves) are crosswalked by centre containment
##                                          so old saves keep their building levels.
##
## Run from repo root:
##   $g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
##   & $g --headless --log-file d16_leg2b_regen_dryrun.log --path new-game-project -s res://tools/regenerate_regions_v11.gd
##   $env:WRITE='1'; $env:EXPECTED='1086'; & $g ...   # only after the dry-run shows 1086

const SUBNATIONAL_PATH := "res://assets/world_regions_subnational.json"
const COUNTRIES_PATH := "res://assets/world_regions.json"
const ADJACENCY_PATH := "res://assets/world_adjacency.json"
const CAPITALS_PATH := "res://assets/capital_cities.json"

# D16 candidate input: Natural Earth admin-1 keyhole output + its generated hooks.
const CANDIDATE_REGIONS_PATH := "res://assets/data_sources/provisional/ne_admin1_regions.json"
const CANDIDATE_FEATURES_HOOK_PATH := "res://assets/data_sources/provisional/hooks_candidate/region_features.json"
const CANDIDATE_POPULATION_HOOK_PATH := "res://assets/data_sources/provisional/hooks_candidate/region_populations.json"

# --- Locked criteria constants (D16 Checkpoint 2 FINAL — no magic numbers at call sites) ---
const AREA_FLOOR_DEG2 := 8.0            # K3 cos-latitude-corrected area floor
const QUOTA_TOP_N := 3                  # per-country top-N urban_center_pop quota
const QUOTA_CENTER_MIN_POP := 1         # only positive-centre regions are quota-eligible
const SPECK_ABSORB_AREA_DEG2 := 0.01    # isolated-feature absorb threshold (deg^2)
const SPECK_KEEP_CENTER_MIN := 250000.0 # a speck with an urban centre >= this stays independent
const SITE_KEEP_MIN := 1                # H2 resource/industry site (inert in B1)

# --- Geometry/contact constants (unchanged from alpha.41) ---
const TOUCH_EPS := 0.02
const TOUCH_EPS_FALLBACK := 0.06
const CLIP_SCALE := 1000.0

# Expected final count from Checkpoint 2 (A8 / N=3). EXPECTED=-1 disables the gate.
const DEFAULT_EXPECTED := 1086

# Decision-set countries the Checkpoint 2 report must show (human-named cases).
const DECISION_SET := ["ROU", "THA", "NOR", "USA"]
# Country-bucket edges for the distribution report (1, 2, 3-4, 5-7, 8-12, 13+).
const DISTRIBUTION_BUCKETS := [1, 2, 4, 7, 12]

var regions := {}        # region code -> {name, parent, polys, raw_area_deg2, area_deg2, ...}
var by_parent := {}      # country -> Array[String]
var country_polys := {}  # country -> Array[PackedVector2Array]
var country_adj := {}    # country -> Array[String]
var capitals := {}       # country -> Vector2
var adj := {}            # region -> Array[String] same-country neighbours
var sole_border := {}    # region -> true
var hook_pop := {}       # region -> float (reporting only; not a criterion)
var hook_sites := {}     # region -> int
var hook_center := {}    # region -> int (largest assigned Natural Earth urban centre)
var quota_rank := {}     # region -> 1-based urban-centre rank within its parent
var speck_absorb := {}   # speck region -> country's largest region (real merge target)
var previous_regions := {}  # pre-swap authoritative ids (old saves), for the id crosswalk
var country_bbox := {}

var expected := DEFAULT_EXPECTED
var write_enabled := false


func _init() -> void:
	var expected_env := OS.get_environment("EXPECTED")
	if expected_env != "":
		expected = int(expected_env)
	write_enabled = OS.get_environment("WRITE") == "1"

	var t0 := Time.get_ticks_msec()
	if not _load_inputs():
		printerr("REGEN|FATAL load failure")
		quit(1)
		return
	print("REGEN|LOAD|countries=", country_polys.size(), " regions=", regions.size(),
		" previous_regions=", previous_regions.size(),
		" area_floor=", AREA_FLOOR_DEG2, " quota_top_n=", QUOTA_TOP_N, " speck_floor=", SPECK_ABSORB_AREA_DEG2)
	_compute_metrics()
	_compute_adjacency()
	_compute_sole_border()
	_compute_capitals()
	_compute_quota_ranks()
	_compute_speck_absorptions()
	print("REGEN|PHASE|metrics_contacts_ms=", Time.get_ticks_msec() - t0)

	var result := _regenerate()
	if result.is_empty():
		quit(1)
		return

	var crosswalk := _crosswalk_previous_ids(result["id_map"], result["regions"])
	result["crosswalk"] = crosswalk

	var errors: Array[String] = _validate_result(result)
	for err: String in errors:
		printerr("REGEN|ERROR|", err)
	if not errors.is_empty():
		printerr("REGEN|REFUSING_TO_WRITE")
		quit(1)
		return

	print("REGEN|DRY_RUN|" if not write_enabled else "REGEN|WRITE|", "regions=", result["regions"].size(),
		"|kept=", result["kept_count"], "|auto_components=", result["auto_count"],
		"|speck_absorbed=", result["absorbed_count"], "|crosswalk_previous_ids=", crosswalk,
		"|expected=", expected, "|match=", expected < 0 or result["regions"].size() == expected)
	print("ELAPSED=", Time.get_ticks_msec() - t0, " ms")

	if write_enabled:
		var wrote_regions := _save_json(SUBNATIONAL_PATH, result["regions"])
		var wrote_map := _save_json("res://assets/region_id_map.json", result["id_map"])
		if not (wrote_regions and wrote_map):
			printerr("REGEN|WRITE_FAILED — authoritative assets were NOT written")
			quit(1)
			return
		print("REGEN|WROTE|", SUBNATIONAL_PATH, ",res://assets/region_id_map.json")

	quit(0)


# ---------------------------------------------------------------- loading

func _load_inputs() -> bool:
	# The candidate dataset is the source of truth for this leg. The authoritative file
	# is read first too, but ONLY as the pre-swap id crosswalk for old saves.
	var raw_previous := _load_json(SUBNATIONAL_PATH)
	var raw_subs := _load_json(CANDIDATE_REGIONS_PATH)
	var raw_countries := _load_json(COUNTRIES_PATH)
	var raw_adj := _load_json(ADJACENCY_PATH)
	var raw_caps := _load_json(CAPITALS_PATH)
	if raw_subs.is_empty():
		printerr("REGEN|FATAL candidate region dataset missing/empty: ", CANDIDATE_REGIONS_PATH)
		return false
	if raw_countries.is_empty() or raw_adj.is_empty() or raw_caps.is_empty():
		printerr("REGEN|FATAL authoritative base assets missing (countries/adjacency/capitals)")
		return false

	for code: String in raw_countries.keys():
		country_polys[code] = _parse_polygons(raw_countries[code].get("polygons", []))
	for code: String in raw_adj.keys():
		country_adj[code] = raw_adj[code]
	for code: String in raw_caps.keys():
		var entry: Dictionary = raw_caps[code]
		var lon := float(entry.get("lon", 0.0))
		var lat := float(entry.get("lat", 0.0))
		if entry.get("city", "") == "N/A" or (lon == 0.0 and lat == -90.0):
			continue
		capitals[code] = Vector2(lon, lat)

	for code: String in raw_subs.keys():
		var r: Dictionary = raw_subs[code]
		var parent: String = r.get("parent_country", "")
		if parent == "" or not country_polys.has(parent):
			continue
		var polys := _parse_polygons(r.get("polygons", []))
		if polys.is_empty():
			continue
		regions[code] = {
			"name": r.get("name", code),
			"parent": parent,
			"polys": polys,
			"has_capital": false,
			"is_largest": false,
			"raw_area_deg2": 0.0,
			"area_deg2": 0.0,
		}
		if not by_parent.has(parent):
			by_parent[parent] = []
		by_parent[parent].append(code)
		adj[code] = []

	for code: String in raw_previous.keys():
		var r: Dictionary = raw_previous[code]
		var polys := _parse_polygons(r.get("polygons", []))
		if polys.is_empty():
			continue
		var center := Vector2.ZERO
		var raw_center: Array = r.get("center_2d", [])
		if raw_center.size() >= 2:
			center = Vector2(float(raw_center[0]), float(raw_center[1]))
		else:
			center = _poly_centroid(polys[0])
		previous_regions[code] = {
			"parent": r.get("parent_country", ""),
			"center": center,
			"polys": polys,
		}

	if not _load_candidate_hooks():
		return false
	return true


## The gated run must rank the CANDIDATE regions. Enforce the 4,590-key candidate hooks:
## a missing/empty/short hook is fatal and explicitly says why, so the tool can never
## silently rank on the 893-key authoritative hooks (which would produce the wrong set).
func _load_candidate_hooks() -> bool:
	var raw_feat := _load_json(CANDIDATE_FEATURES_HOOK_PATH)
	if raw_feat.is_empty():
		printerr("REGEN|FATAL candidate features hook missing/empty: ", CANDIDATE_FEATURES_HOOK_PATH,
			" — the gated run must rank the CANDIDATE regions, not the authoritative 893-key file")
		return false
	var missing := 0
	for code: String in regions.keys():
		if not raw_feat.has(code):
			missing += 1
	if raw_feat.size() != regions.size() or missing > 0:
		printerr("REGEN|FATAL features hook does not cover the candidate region set (hook=", raw_feat.size(),
			"|regions=", regions.size(), "|missing=", missing,
			") — it must be the candidate hooks_candidate/region_features.json, not the 893-key authoritative file")
		return false
	for code: String in raw_feat.keys():
		if regions.has(code):
			hook_sites[code] = int(raw_feat[code].get("sites", 0))
			hook_center[code] = int(raw_feat[code].get("urban_center_pop", 0))

	var raw_pop := _load_json(CANDIDATE_POPULATION_HOOK_PATH)
	if raw_pop.is_empty() or raw_pop.size() != regions.size():
		printerr("REGEN|FATAL candidate population hook missing/empty/short: ", CANDIDATE_POPULATION_HOOK_PATH,
			" (hook=", raw_pop.size(), "|regions=", regions.size(), ")")
		return false
	for code: String in raw_pop.keys():
		if regions.has(code):
			hook_pop[code] = float(raw_pop[code])

	var positive_center := 0
	var positive_sites := 0
	for code: String in regions.keys():
		if int(hook_center.get(code, 0)) >= QUOTA_CENTER_MIN_POP:
			positive_center += 1
		if int(hook_sites.get(code, 0)) >= SITE_KEEP_MIN:
			positive_sites += 1
	print("REGEN|HOOK|features=", hook_center.size(), "|population=", hook_pop.size(),
		"|positive_center_regions=", positive_center, "|regions_with_sites=", positive_sites)
	return true


func _parse_polygons(raw_polygons: Array) -> Array:
	var polys: Array = []
	for poly_arr in raw_polygons:
		var pv := PackedVector2Array()
		for pt in poly_arr:
			pv.append(Vector2(float(pt[0]), float(pt[1])))
		if pv.size() >= 3:
			polys.append(pv)
	return polys


# ---------------------------------------------------------------- metrics

func _compute_metrics() -> void:
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var largest: String = ids[0]
		for rid: String in ids:
			if _true_area(regions[rid]["polys"]) > _true_area(regions[largest]["polys"]):
				largest = rid
		regions[largest]["is_largest"] = true

	for code: String in regions.keys():
		var r: Dictionary = regions[code]
		r["raw_area_deg2"] = _true_area(r["polys"])
		r["area_deg2"] = _area_corrected(r["polys"])
		var bbox := Rect2()
		var first := true
		for p: PackedVector2Array in r["polys"]:
			for pt: Vector2 in p:
				if first:
					bbox = Rect2(pt, Vector2.ZERO)
					first = false
				else:
					bbox = bbox.expand(pt)
		r["bbox"] = bbox.grow(TOUCH_EPS_FALLBACK)


func _true_area(polys: Array) -> float:
	var a := 0.0
	for p: PackedVector2Array in polys:
		a += absf(_shoelace(p)) * 0.5
	return a


## Cos-latitude-corrected area (the metric K3 / the quota tie-break / the speck floor use,
## matching tools/analyze_region_merge.gd). Raw shoelace is only used for K1.
func _area_corrected(polys: Array) -> float:
	var max_poly: PackedVector2Array = polys[0]
	for p: PackedVector2Array in polys:
		if p.size() > max_poly.size():
			max_poly = p
	var c := _poly_centroid(max_poly)
	var cos_c := maxf(0.15, cos(deg_to_rad(c.y)))
	return _true_area(polys) * cos_c


func _shoelace(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i: int in n:
		var p1: Vector2 = poly[i]
		var p2: Vector2 = poly[(i + 1) % n]
		s += p1.x * p2.y - p2.x * p1.y
	return s


func _poly_centroid(poly: PackedVector2Array) -> Vector2:
	var sum := Vector2.ZERO
	for pt: Vector2 in poly:
		sum += pt
	return sum / maxf(1.0, float(poly.size()))


# ---------------------------------------------------------------- adjacency / contacts

func _compute_adjacency() -> void:
	var pairs_tested := 0
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		for i: int in ids.size():
			for j: int in range(i + 1, ids.size()):
				var ra: Dictionary = regions[ids[i]]
				var rb: Dictionary = regions[ids[j]]
				if not ra["bbox"].intersects(rb["bbox"]):
					continue
				pairs_tested += 1
				if _regions_touch(ra, rb):
					adj[ids[i]].append(ids[j])
					adj[ids[j]].append(ids[i])
	print("REGEN|ADJ|pairs_tested=", pairs_tested)


func _regions_touch(ra: Dictionary, rb: Dictionary) -> bool:
	if _polys_touch(ra["polys"], rb["polys"], TOUCH_EPS):
		return true
	return _polys_touch(ra["polys"], rb["polys"], TOUCH_EPS_FALLBACK)


func _polys_touch(a_list: Array, b_list: Array, eps: float) -> bool:
	for pa: PackedVector2Array in a_list:
		for inf: PackedVector2Array in Geometry2D.offset_polygon(pa, eps):
			for pb: PackedVector2Array in b_list:
				if not Geometry2D.intersect_polygons(inf, pb).is_empty():
					return true
	return false


func _compute_sole_border() -> void:
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var neighbours: Array = country_adj.get(country, [])
		var per_neighbour := {}
		for rid: String in ids:
			var r: Dictionary = regions[rid]
			for nb: String in neighbours:
				if not country_polys.has(nb):
					continue
				var nb_bb := _country_bbox(nb)
				if not r["bbox"].intersects(nb_bb):
					continue
				if _polys_touch(r["polys"], country_polys[nb], TOUCH_EPS) or _polys_touch(r["polys"], country_polys[nb], TOUCH_EPS_FALLBACK):
					if not per_neighbour.has(nb):
						per_neighbour[nb] = []
					per_neighbour[nb].append(rid)
		for nb: String in per_neighbour.keys():
			if per_neighbour[nb].size() == 1:
				sole_border[per_neighbour[nb][0]] = true
	print("REGEN|CONTACT|sole_border_regions=", sole_border.size())


func _country_bbox(code: String) -> Rect2:
	if country_bbox.has(code):
		return country_bbox[code]
	var bb := Rect2()
	var first := true
	for p: PackedVector2Array in country_polys[code]:
		for pt: Vector2 in p:
			if first:
				bb = Rect2(pt, Vector2.ZERO)
				first = false
			else:
				bb = bb.expand(pt)
	country_bbox[code] = bb.grow(TOUCH_EPS_FALLBACK)
	return country_bbox[code]


# ---------------------------------------------------------------- capitals

func _compute_capitals() -> void:
	var found := 0
	var fallbacks := 0
	for country: String in capitals.keys():
		if not by_parent.has(country):
			continue
		var pt: Vector2 = capitals[country]
		var hit := false
		for rid: String in by_parent[country]:
			for p: PackedVector2Array in regions[rid]["polys"]:
				if Geometry2D.is_point_in_polygon(pt, p):
					regions[rid]["has_capital"] = true
					hit = true
					break
			if hit:
				break
		if not hit:
			# Coastal rounding leaves a few capitals just outside every region; assign the
			# nearest region of the same country so K2 still protects it.
			var nearest := ""
			var best := INF
			for rid: String in by_parent[country]:
				var d := _point_polygons_distance(pt, regions[rid]["polys"])
				if d < best:
					best = d
					nearest = rid
			if nearest != "":
				regions[nearest]["has_capital"] = true
				hit = true
				fallbacks += 1
		if hit:
			found += 1
	print("REGEN|CAPITAL|contained=", found, " nearest_fallback=", fallbacks)


func _point_polygons_distance(pt: Vector2, polys: Array) -> float:
	var best := INF
	for p: PackedVector2Array in polys:
		for i: int in p.size():
			var a: Vector2 = p[i]
			var b: Vector2 = p[(i + 1) % p.size()]
			var ab := b - a
			var t := 0.0
			if ab.length_squared() > 0.0:
				t = clampf((pt - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
			var d := pt.distance_to(a + ab * t)
			if d < best:
				best = d
	return best


# ---------------------------------------------------------------- quota ranking

## Rank each country's positive-centre regions by urban_center_pop (descending). Zero-centre
## regions are never eligible. Ties: corrected area desc, then region code asc — the locked
## deterministic order from D16 leg 2a-quota §1.2.
func _compute_quota_ranks() -> void:
	var positive := 0
	var zero := 0
	var countries := 0
	for country: String in by_parent.keys():
		var eligible: Array = []
		for rid: String in by_parent[country]:
			if int(hook_center.get(rid, 0)) >= QUOTA_CENTER_MIN_POP:
				eligible.append(rid)
			else:
				zero += 1
		eligible.sort_custom(func(a: String, b: String) -> bool:
			var ca := int(hook_center.get(a, 0))
			var cb := int(hook_center.get(b, 0))
			if ca != cb:
				return ca > cb
			var aa := float(regions[a]["area_deg2"])
			var ab := float(regions[b]["area_deg2"])
			if not is_equal_approx(aa, ab):
				return aa > ab
			return a < b)
		positive += eligible.size()
		if not eligible.is_empty():
			countries += 1
		for i: int in eligible.size():
			quota_rank[eligible[i]] = i + 1
	print("REGEN|QUOTA_RANK|positive_center_regions=", positive, "|zero_center_regions=", zero,
		"|countries_with_positive_center=", countries, "|countries=", by_parent.size())


# ---------------------------------------------------------------- isolated specke

## Isolated features (no same-country neighbour) below the speck floor that no criterion
## protects are absorbed into the country's largest region. The actual ring append happens
## in _regenerate() (this only records the intent, and a region kept by a criterion is not
## absorbed — matching the analysis tool's effective outcome).
func _compute_speck_absorptions() -> void:
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var largest := ""
		for rid: String in ids:
			if regions[rid]["is_largest"]:
				largest = rid
				break
		if largest == "":
			continue
		for rid: String in ids:
			if rid == largest or not adj[rid].is_empty():
				continue
			if float(regions[rid]["area_deg2"]) >= SPECK_ABSORB_AREA_DEG2:
				continue
			if regions[rid]["has_capital"] or sole_border.has(rid):
				continue
			if float(hook_center.get(rid, 0)) >= SPECK_KEEP_CENTER_MIN:
				continue
			speck_absorb[rid] = largest
	print("REGEN|SPECK|candidates=", speck_absorb.size(), "|floor=", SPECK_ABSORB_AREA_DEG2,
		"|keep_center=", int(SPECK_KEEP_CENTER_MIN))


# ---------------------------------------------------------------- criteria

func _should_keep(rid: String, reasons: Dictionary) -> bool:
	var r: Dictionary = regions[rid]
	if r["is_largest"]:
		reasons["largest"] += 1
		return true
	if r["has_capital"]:
		reasons["capital"] += 1
		return true
	if float(r["area_deg2"]) >= AREA_FLOOR_DEG2:
		reasons["area"] += 1
		return true
	if sole_border.has(rid):
		reasons["sole_border"] += 1
		return true
	if int(quota_rank.get(rid, 0)) > 0 and int(quota_rank[rid]) <= QUOTA_TOP_N:
		reasons["quota"] += 1
		return true
	if int(hook_sites.get(rid, 0)) >= SITE_KEEP_MIN:
		reasons["site"] += 1
		return true
	return false


# ---------------------------------------------------------------- regenerate

func _regenerate() -> Dictionary:
	var reasons := {"largest": 0, "capital": 0, "area": 0, "sole_border": 0, "quota": 0, "site": 0}
	var kept_by_country := {}
	var kept_count := 0
	for country: String in by_parent.keys():
		var kept := {}
		for rid: String in by_parent[country]:
			if _should_keep(rid, reasons):
				kept[rid] = true
				kept_count += 1
		if kept.is_empty():
			# Defensive: K1 guarantees a country core.
			for rid: String in by_parent[country]:
				if regions[rid]["is_largest"]:
					kept[rid] = true
					kept_count += 1
					break
		kept_by_country[country] = kept

	var out_regions := {}
	var id_map := {}
	var auto_count := 0
	var absorbed_count := 0

	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var kept: Dictionary = kept_by_country[country]
		var absorbed_rings := {}  # absorption target -> Array[PackedVector2Array]
		var consumed := {}

		# Real isolated-speck absorb: append the speck's rings to the largest region (only
		# when no criterion already keeps the speck; a quota-kept speck stays a region).
		for rid: String in ids:
			if not speck_absorb.has(rid) or kept.has(rid):
				continue
			var target: String = speck_absorb[rid]
			if not kept.has(target):
				continue
			if not absorbed_rings.has(target):
				absorbed_rings[target] = []
			absorbed_rings[target].append_array(regions[rid]["polys"])
			consumed[rid] = true
			id_map[rid] = target
			absorbed_count += 1

		# Kept regions are copied first (their absorption rings are part of their geometry).
		for rid: String in ids:
			if not kept.has(rid):
				continue
			var polys: Array = regions[rid]["polys"].duplicate()
			if absorbed_rings.has(rid):
				polys.append_array(absorbed_rings[rid])
			out_regions[rid] = _make_output_region(rid, polys)
			id_map[rid] = rid

		# Connected components of non-kept, non-absorbed regions.
		for rid: String in ids:
			if kept.has(rid) or consumed.has(rid):
				continue
			var component: Array[String] = [rid]
			consumed[rid] = true
			var queue: Array[String] = [rid]
			while not queue.is_empty():
				var cur: String = queue.pop_back()
				for nb: String in adj.get(cur, []):
					if kept.has(nb) or consumed.has(nb):
						continue
					consumed[nb] = true
					component.append(nb)
					queue.append(nb)

			# Kept neighbours of the whole component.
			var kept_neighbours := {}
			for member: String in component:
				for nb: String in adj.get(member, []):
					if kept.has(nb):
						kept_neighbours[nb] = true

			if kept_neighbours.is_empty():
				# Survives as one merged region; largest member keeps its id/name.
				var retained: String = component[0]
				for member: String in component:
					if regions[member]["area_deg2"] > regions[retained]["area_deg2"]:
						retained = member
				var comp_polys: Array = []
				for member: String in component:
					comp_polys.append_array(regions[member]["polys"])
					id_map[member] = retained
				out_regions[retained] = _make_output_region(retained, comp_polys)
				auto_count += 1
				print("REGEN|AUTO_COMPONENT|", country, "|", retained, "|members=", component.size())
				continue

			# Pick the kept target with the longest shared border across the component.
			var best_target := ""
			var best_length := -1.0
			for target: String in kept_neighbours.keys():
				var total := 0.0
				for member: String in component:
					total += _shared_border_length(regions[member]["polys"], regions[target]["polys"])
				if total > best_length or (is_equal_approx(total, best_length) and (best_target == "" or target < best_target)):
					best_length = total
					best_target = target
			if best_target == "":
				best_target = String(kept_neighbours.keys()[0])
			var target_polys: Array = regions[best_target]["polys"].duplicate()
			if absorbed_rings.has(best_target):
				target_polys.append_array(absorbed_rings[best_target])
			for member: String in component:
				target_polys.append_array(regions[member]["polys"])
				id_map[member] = best_target
			out_regions[best_target] = _make_output_region(best_target, target_polys)

	_report_country_counts(out_regions)
	print("REGEN|RESULT|kept=", kept_count, "|auto_components=", auto_count,
		"|speck_absorbed=", absorbed_count, "|regions=", out_regions.size())
	print("REGEN|REASONS|largest=", reasons["largest"], "|capital=", reasons["capital"], "|area=", reasons["area"],
		"|sole_border=", reasons["sole_border"], "|quota=", reasons["quota"], "|site=", reasons["site"])

	return {
		"regions": out_regions,
		"id_map": id_map,
		"kept_count": kept_count,
		"auto_count": auto_count,
		"absorbed_count": absorbed_count,
	}


## Per-country before/after lines plus the Checkpoint 2 sanity views (decision set and
## distribution buckets) so the dry-run log alone proves the shape of the new dataset.
func _report_country_counts(out_regions: Dictionary) -> void:
	var before_by_country := {}
	for country: String in by_parent.keys():
		before_by_country[country] = by_parent[country].size()
	var after_by_country := {}
	var counts: Array = []
	for rid: String in out_regions.keys():
		var parent: String = out_regions[rid]["parent_country"]
		after_by_country[parent] = int(after_by_country.get(parent, 0)) + 1
	var codes: Array = before_by_country.keys()
	codes.sort()
	for country: String in codes:
		var before: int = before_by_country[country]
		var after: int = int(after_by_country.get(country, 0))
		counts.append(after)
		if before != after:
			print("REGEN|COUNTRY|", country, "|", before, "->", after)
	counts.sort()
	if counts.is_empty():
		return
	var bucket_counts := {}
	for edge: int in DISTRIBUTION_BUCKETS:
		bucket_counts[edge] = 0
	var bucket_13 := 0
	for n: int in counts:
		var placed := false
		for edge: int in DISTRIBUTION_BUCKETS:
			if n <= edge:
				bucket_counts[edge] = int(bucket_counts[edge]) + 1
				placed = true
				break
		if not placed:
			bucket_13 += 1
	var dist := ""
	for edge: int in DISTRIBUTION_BUCKETS:
		dist += "le%d=%d|" % [edge, int(bucket_counts[edge])]
	dist += "13plus=%d" % bucket_13
	var decision := ""
	for code: String in DECISION_SET:
		decision += "%s=%d|" % [code, int(after_by_country.get(code, 0))]
	print("REGEN|DISTRIBUTION|" + dist, "|min=", counts[0], "|median=", counts[counts.size() / 2],
		"|max=", counts[-1], "|countries=", counts.size())
	print("REGEN|DECISION_SET|", decision.trim_suffix("|"))


# ---------------------------------------------------------------- old-save id crosswalk

## region_id_map must keep working for saves written against the PRE-SWAP authoritative
## dataset. Every candidate id is already mapped, but the old 893 set also had ids (slugs
## such as AUS-NSW, CAN-AB, ATA-*) that do not exist in the Natural Earth candidate set;
## map those to the output region whose geometry contains the old centre (parent-scoped,
## nearest-region fallback), so old building levels survive the source swap.
func _crosswalk_previous_ids(id_map: Dictionary, out_regions: Dictionary) -> int:
	var previous_only := 0
	var mapped := 0
	var previous_ids: Array = previous_regions.keys()
	previous_ids.sort()
	for old_id: String in previous_ids:
		if id_map.has(old_id):
			continue
		previous_only += 1
		var prev: Dictionary = previous_regions[old_id]
		var target := _find_output_region_for_center(String(prev["parent"]), prev["center"], out_regions)
		if target == "":
			continue
		id_map[old_id] = target
		mapped += 1
	print("REGEN|CROSSWALK|previous_regions=", previous_regions.size(), "|previous_only=", previous_only,
		"|mapped=", mapped, "|unmapped=", previous_only - mapped)
	return mapped


func _find_output_region_for_center(parent: String, center: Vector2, out_regions: Dictionary) -> String:
	var candidates: Array = []
	for rid: String in out_regions.keys():
		if String(out_regions[rid]["parent_country"]) == parent:
			candidates.append(rid)
	if candidates.is_empty():
		return ""
	candidates.sort()
	for rid: String in candidates:
		for poly_arr: Array in out_regions[rid]["polygons"]:
			if Geometry2D.is_point_in_polygon(center, _array_to_packed(poly_arr)):
				return rid
	var best := ""
	var best_distance := INF
	for rid: String in candidates:
		var polys: Array = []
		for poly_arr: Array in out_regions[rid]["polygons"]:
			polys.append(_array_to_packed(poly_arr))
		var d := _point_polygons_distance(center, polys)
		if d < best_distance:
			best_distance = d
			best = rid
	return best


func _array_to_packed(poly_arr: Array) -> PackedVector2Array:
	var pv := PackedVector2Array()
	for pt in poly_arr:
		pv.append(Vector2(float(pt[0]), float(pt[1])))
	return pv


# ---------------------------------------------------------------- output regions

func _make_output_region(rid: String, polys: Array) -> Dictionary:
	var dissolved := _dissolve(polys)
	var largest: PackedVector2Array = dissolved[0]
	for p: PackedVector2Array in dissolved:
		if p.size() > largest.size():
			largest = p
	var c := _poly_centroid(largest)
	return {
		"id": rid,
		"name": regions[rid]["name"],
		"parent_country": regions[rid]["parent"],
		"center_2d": [snappedf(c.x, 0.00001), snappedf(c.y, 0.00001)],
		"polygons": _polys_to_arrays(dissolved),
	}


func _shared_border_length(a_polys: Array, b_polys: Array) -> float:
	var total := 0.0
	for poly: PackedVector2Array in a_polys:
		var n := poly.size()
		for i: int in n:
			var a: Vector2 = poly[i]
			var b: Vector2 = poly[(i + 1) % n]
			var mid := (a + b) * 0.5
			if _point_polygons_distance(mid, b_polys) <= TOUCH_EPS_FALLBACK:
				total += a.distance_to(b)
	return total


# ---------------------------------------------------------------- geometry dissolve

func _dissolve(polys: Array) -> Array:
	# Antimeridian polygons cannot be unioned in lon/lat 2D without corruption.
	var crosses := false
	for p: PackedVector2Array in polys:
		var min_x := 1e12
		var max_x := -1e12
		for pt: Vector2 in p:
			min_x = minf(min_x, pt.x)
			max_x = maxf(max_x, pt.x)
		if max_x - min_x > 180.0:
			crosses = true
			break
	if crosses or polys.size() <= 1:
		return polys.duplicate()

	var scaled: Array = []
	for p: PackedVector2Array in polys:
		scaled.append(_scale_poly(p, CLIP_SCALE))
	var merged: Array = scaled.duplicate()
	var changed := true
	var guard := 0
	while changed and guard < 64:
		guard += 1
		changed = false
		for i: int in merged.size():
			for j: int in range(i + 1, merged.size()):
				var result := Geometry2D.merge_polygons(merged[i], merged[j])
				if result.size() == 1:
					merged[i] = result[0]
					merged.remove_at(j)
					changed = true
					break
			if changed:
				break
	if merged.is_empty():
		return polys.duplicate()
	var out: Array = []
	for p: PackedVector2Array in merged:
		out.append(_scale_poly(p, 1.0 / CLIP_SCALE))
	return out


func _scale_poly(poly: PackedVector2Array, factor: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i: int in poly.size():
		out[i] = poly[i] * factor
	return out


func _polys_to_arrays(polys: Array) -> Array:
	var out: Array = []
	for p: PackedVector2Array in polys:
		var arr: Array = []
		for pt: Vector2 in p:
			arr.append([snappedf(pt.x, 0.00001), snappedf(pt.y, 0.00001)])
		out.append(arr)
	return out


# ---------------------------------------------------------------- validation / io

func _validate_result(result: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	var out_regions: Dictionary = result["regions"]
	var id_map: Dictionary = result["id_map"]
	var counts := {}
	for rid: String in out_regions.keys():
		var r: Dictionary = out_regions[rid]
		if r["parent_country"] == "" or not country_polys.has(r["parent_country"]):
			errors.append("region " + rid + " has unknown parent")
		if r["polygons"].is_empty():
			errors.append("region " + rid + " has no polygons")
		counts[r["parent_country"]] = counts.get(r["parent_country"], 0) + 1
		for poly in r["polygons"]:
			if poly.size() < 3:
				errors.append("region " + rid + " has a degenerate polygon")
				break
	for country: String in country_polys.keys():
		if counts.get(country, 0) < 1:
			errors.append("country " + country + " has no regions")
	for old_id: String in regions.keys():
		if not id_map.has(old_id):
			errors.append("id_map missing " + old_id)
		elif not out_regions.has(id_map[old_id]):
			errors.append("id_map target missing for " + old_id)
	for old_id: String in previous_regions.keys():
		if id_map.has(old_id) and not out_regions.has(id_map[old_id]):
			errors.append("id_map previous target missing for " + old_id)
	# The locked variant count: refuse to write anything except the Checkpoint 2 result.
	if expected >= 0 and out_regions.size() != expected:
		errors.append("region count " + str(out_regions.size()) + " != expected " + str(expected))
	return errors


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		printerr("REGEN|FATAL json parse failed: ", path, " ", json.get_error_message())
		return {}
	var data = json.get_data()
	if not data is Dictionary:
		return {}
	return data


func _save_json(path: String, data: Dictionary) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("REGEN|FATAL cannot write ", path, " open_error=", FileAccess.get_open_error())
		return false
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return true
