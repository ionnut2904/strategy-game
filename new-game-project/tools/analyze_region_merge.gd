extends SceneTree

## analyze_region_merge.gd — Milestone B1 / locked decision D6 region-merge analysis.
## READ-ONLY: reads the existing JSON assets, writes nothing (results go to stdout/log).
##
## Sweeps gameplay-driven keep/merge criteria over assets/world_regions_subnational.json
## (938 macro-regions / 201 countries) and reports, per variant: resulting region count
## per country, the total, and countries whose regions collapse below interesting counts.
##
## Inputs read:
##   res://assets/world_regions.json             201 country polygons (lon/lat degrees)
##   res://assets/world_regions_subnational.json 938 consolidated macro-regions
##   res://assets/world_adjacency.json           country neighbour graph
##   res://assets/capital_cities.json            174 capitals (population-centre proxy)
##
## PENDING hooks (parallel B1 population/terrain/resource research task). Criteria
## self-disable while these files are absent; when the research lands, drop them in:
##   res://assets/region_populations.json  { "<region_code>": <population>, ... }   (D7)
##   res://assets/region_features.json     { "<region_code>": {"sites": <int>,
##                                                            "urban_center_pop": <int>}, ... } (D8/H1c)
## V11c_geo_a5_center adds the approved H1c refinement: a region keeps its
## population-center status only if it contains a real urban center >= 250k.
## Capitals that fall just outside every region get a nearest-region fallback so
## K2 still protects them (the "12 misses" review item).
##
## Run from repo root (AGENTS.md §2/§4 — --path and --log-file are mandatory):
##   $g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
##   & $g --headless --log-file b1_merge_analysis.log --path new-game-project -s res://tools/analyze_region_merge.gd
##
## Optional analysis arguments go after `--` and keep every default unchanged:
##   --regions=<path>      candidate subnational dataset (default res://assets/world_regions_subnational.json)
##   --countries=<path>    country polygons (default res://assets/world_regions.json)
##   --adjacency=<path>    country neighbour graph (default res://assets/world_adjacency.json)
##   --capitals=<path>     capital points (default res://assets/capital_cities.json)
##   --populations=<path>  D7 hook (default res://assets/region_populations.json)
##   --features=<path>     D8/H1c hook (default res://assets/region_features.json)
##   --out=<path>          write the per-country CSV table to this file
##   --area-floors=3.5,5   sweep K3/sliver-floors (deg^2) on top of the V11 structural set
##   --h1c-thresholds=0,250000,500000
##                         sweep generalized H1c thresholds (0 = criterion off)
##   --hub-min=4           K5 same-country neighbour threshold for the swept variants
##   --quota-top-n=3       per-country city quota: keep each country's top N regions by
##                         urban_center_pop (K1+K2+K3(A)+K6+QUOTA, K5 off).  Replaces H1c.
##   --quota-top-ns=2,3,4  sweep the quota axis (comma list); the quota is OFF by default.
## When --area-floors or --h1c-thresholds is given, the fixed V0..V12 list is replaced by
## D16_A<floor>_H1c<threshold> variants (K1+K2+K3(A)+K5(hub)+K6+H1c(T)).  With no sweep
## arguments the tool behaves exactly as before.
##
## Quota semantics (recorded for Checkpoint 2):
##   * Ranking is per parent country over regions with urban_center_pop > 0 (2,779 of
##     4,590 in the D16 candidate hooks); urban_center_pop = 0 regions are never
##     quota-eligible and stay reachable only through the structural criteria.
##   * The capital region is ranked like any other.  K2 keeps it independently, so when
##     the capital is outside the top N the country can end with N+1 regions (capital +
##     the N quota slots); when the capital is inside the top N it consumes a
##     slot and the country has at most N.  This keeps the quota data-driven (no special
##     promotion of a low-population capital) while never dropping a capital.
##   * Ties at the cutoff are broken deterministically by (urban_center_pop desc, true
##     area desc, region code asc), so a quota keeps at most N regions per country rather
##     than "all tied".  MERGE|QUOTA reports how many cutoff-tied regions this excludes.
##   * Quota variants always run K5 off (the D16 Checkpoint 2 sweep), retain the
##     isolated-speck absorb, and use QUOTA_AREA_FLOOR (8 deg^2) unless --area-floors
##     gives explicit K3 floors.

const SUBNATIONAL_PATH := "res://assets/world_regions_subnational.json"
const COUNTRIES_PATH := "res://assets/world_regions.json"
const ADJACENCY_PATH := "res://assets/world_adjacency.json"
const CAPITALS_PATH := "res://assets/capital_cities.json"
const POPULATION_HOOK_PATH := "res://assets/region_populations.json"
const FEATURES_HOOK_PATH := "res://assets/region_features.json"

# --- Tuning constants (AGENTS.md §6: no magic numbers at call sites) ---
const TOUCH_EPS := 0.02           # deg inflation used for shared-border detection
const TOUCH_EPS_FALLBACK := 0.06  # retry when offset_polygon returns nothing (degenerate spikes)
const COMPACT_AREA_FLOOR := 1.5   # deg^2 — compactness alone never protects smaller regions
const COMPACT_MAX := 3.0          # perimeter/sqrt(4*pi*area); 1.0 = perfect circle
const HUB_MIN_BORDERS := 4        # distinct same-country neighbours that mark a strategic junction
const POP_HOOK_KEEP_MIN := 250000.0  # future (D7): keep a region once population >= this
const POP_CENTER_MIN := 250000.0     # H1c: region must also contain a real urban center >= this
const QUOTA_AREA_FLOOR := 8.0        # default K3 floor for the quota family (A8, Checkpoint 2)
const INTERESTING_MAX := 2        # countries ending at <= this many regions are "collapsed"
const COLLAPSE_CURRENT_MIN := 4   # only report collapses of countries that had >= this many
const COLLAPSE_PRINT_CAP := 40    # max collapse rows printed per variant

# --- State ---
var regions := {}        # region code -> metrics dict
var by_parent := {}      # country code -> Array[String] region codes
var country_polys := {}  # country code -> Array[PackedVector2Array]
var country_adj := {}    # country code -> Array[String] neighbour countries
var capitals := {}       # country code -> Vector2 (invalid entries skipped)
var adj := {}            # region code -> Array[String] touching same-country regions
var sole_border := {}    # region code -> true (only region land-touching some neighbour country)
var hook_pop := {}       # region code -> float (empty while D7 data pending)
var hook_sites := {}     # region code -> int   (empty while D8 data pending)
var hook_center := {}    # region code -> int   (largest Natural Earth urban center, H1c)
var quota_rank := {}     # region code -> 1-based urban-center rank within its parent (quota)
var quota_order := {}    # country code -> Array[String] ranked positive-center region ids
var quota_positive_countries := 0  # countries with at least one region carrying an urban centre
var country_bbox := {}   # country code -> Rect2 (cached)
var variant_results := {}  # variant name -> per-country count dict (for the CSV)

# --- Optional D16 candidate-dataset arguments (defaults reproduce the alpha.41 run) ---
var regions_path := SUBNATIONAL_PATH
var countries_path := COUNTRIES_PATH
var adjacency_path := ADJACENCY_PATH
var capitals_path := CAPITALS_PATH
var population_hook_path := POPULATION_HOOK_PATH
var features_hook_path := FEATURES_HOOK_PATH
var csv_out_path := ""
var sweep_area_floors: Array = []
var sweep_h1c_thresholds: Array = []
var sweep_hub_min := HUB_MIN_BORDERS
var sweep_hub_mins: Array = []
var sweep_quota_top_ns: Array = []      # empty = per-country city quota OFF (default)
var isolated_sliver_floor := 0.0        # 0 = disabled; >0 = absorb isolated empty slivers
var isolated_keep_center := POP_CENTER_MIN

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	_parse_args()
	var ok := _load_inputs()
	if not ok:
		printerr("MERGE|FATAL load failure")
		quit(1)
		return
	print("MERGE|LOAD|countries=", country_polys.size(), " regions=", regions.size())

	_compute_metrics()
	var t_metrics := Time.get_ticks_msec()
	print("MERGE|PHASE|metrics_ms=", t_metrics - t0)

	_compute_adjacency()
	_compute_sole_border()
	_compute_capitals()
	_compute_quota_ranks()
	var t_adj := Time.get_ticks_msec()
	print("MERGE|PHASE|adjacency_and_contacts_ms=", t_adj - t_metrics)

	_report_isolated()
	var absorbed := _apply_isolated_absorption()
	if absorbed > 0:
		print("MERGE|ABSORB|floor=%.4f|keep_center=%.0f|absorbed=%d|isolated_after=%d" % [
			isolated_sliver_floor, isolated_keep_center, absorbed, _count_isolated()])
	_report_dataset_shape()

	for variant: Dictionary in _variant_list():
		_run_variant(variant)

	var variant_names: Array = variant_results.keys()
	if not csv_out_path.is_empty():
		var f := FileAccess.open(csv_out_path, FileAccess.WRITE)
		if f == null:
			printerr("MERGE|FATAL cannot write csv: ", csv_out_path)
		else:
			f.store_line("code,current," + ",".join(variant_names))
			var csv_codes: Array = by_parent.keys()
			csv_codes.sort()
			for code: String in csv_codes:
				var row := code + "," + str(by_parent[code].size())
				for vname: String in variant_names:
					row += "," + str(variant_results[vname].get(code, 0))
				f.store_line(row)
			f.close()
			print("MERGE|CSV_WROTE|", csv_out_path)

	print("MERGE|CSV_HEADER|code,current," + ",".join(variant_names))
	var codes: Array = by_parent.keys()
	codes.sort()
	for code: String in codes:
		var current: int = by_parent[code].size()
		var row := code + "," + str(current)
		for vname: String in variant_names:
			row += "," + str(variant_results[vname].get(code, 0))
		print("MERGE|CSV|" + row)

	print("ELAPSED=", Time.get_ticks_msec() - t0, " ms")
	print("MERGE|DONE")
	quit(0)

# ---------------------------------------------------------------- arguments

func _parse_args() -> void:
	for argument: String in OS.get_cmdline_user_args():
		if not argument.begins_with("--") or not argument.contains("="):
			continue
		var key := argument.get_slice("=", 0)
		var value := argument.substr(key.length() + 1)
		match key:
			"--regions":
				regions_path = value
			"--countries":
				countries_path = value
			"--adjacency":
				adjacency_path = value
			"--capitals":
				capitals_path = value
			"--populations":
				population_hook_path = value
			"--features":
				features_hook_path = value
			"--out":
				csv_out_path = value
			"--hub-min":
				sweep_hub_min = int(value)
			"--hub-mins":
				sweep_hub_mins.clear()
				for part: String in value.split(",", false):
					sweep_hub_mins.append(int(part))
			"--isolated-sliver-floor":
				isolated_sliver_floor = float(value)
			"--isolated-keep-center":
				isolated_keep_center = float(value)
			"--area-floors":
				for part: String in value.split(",", false):
					sweep_area_floors.append(float(part))
			"--h1c-thresholds":
				for part: String in value.split(",", false):
					sweep_h1c_thresholds.append(float(part))
			"--quota-top-n":
				sweep_quota_top_ns.clear()
				if int(value) > 0:
					sweep_quota_top_ns.append(int(value))
			"--quota-top-ns":
				sweep_quota_top_ns.clear()
				for part: String in value.split(",", false):
					if int(part) > 0:
						sweep_quota_top_ns.append(int(part))
	print("MERGE|ARGS|regions=", regions_path, "|countries=", countries_path, "|adjacency=", adjacency_path,
		"|capitals=", capitals_path, "|populations=", population_hook_path, "|features=", features_hook_path,
		"|out=", csv_out_path, "|area_floors=", sweep_area_floors, "|h1c=", sweep_h1c_thresholds,
		"|hub_min=", sweep_hub_min, "|hub_mins=", sweep_hub_mins, "|quota_top_ns=", sweep_quota_top_ns,
		"|isolated_sliver_floor=", isolated_sliver_floor, "|isolated_keep_center=", isolated_keep_center)

# ---------------------------------------------------------------- loading

func _load_inputs() -> bool:
	var raw_subs := _load_json(regions_path)
	var raw_countries := _load_json(countries_path)
	var raw_adj := _load_json(adjacency_path)
	var raw_caps := _load_json(capitals_path)
	if raw_subs.is_empty() or raw_countries.is_empty():
		return false

	for code: String in raw_countries.keys():
		var polys: Array = []
		for poly_arr in raw_countries[code].get("polygons", []):
			var pv := PackedVector2Array()
			for pt in poly_arr:
				pv.append(Vector2(float(pt[0]), float(pt[1])))
			if pv.size() >= 3:
				polys.append(pv)
		country_polys[code] = polys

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
		var polys: Array = []
		for poly_arr in r.get("polygons", []):
			var pv := PackedVector2Array()
			for pt in poly_arr:
				pv.append(Vector2(float(pt[0]), float(pt[1])))
			if pv.size() >= 3:
				polys.append(pv)
		if polys.is_empty():
			continue
		regions[code] = {
			"parent": parent,
			"polys": polys,
			"center": Vector2(float(r.get("center_2d", [0.0, 0.0])[0]), float(r.get("center_2d", [0.0, 0.0])[1])),
			"has_capital": false,
			"is_largest": false,
		}
		if not by_parent.has(parent):
			by_parent[parent] = []
		by_parent[parent].append(code)
		adj[code] = []

	# Countries present in world_regions.json but with no subnational region at all.
	var orphan_countries := 0
	for code: String in country_polys.keys():
		if not by_parent.has(code):
			orphan_countries += 1
	print("MERGE|LOAD|orphan_countries_without_regions=", orphan_countries)

	# PENDING hooks — absent today, criteria self-disable.
	if FileAccess.file_exists(population_hook_path):
		var raw_pop := _load_json(population_hook_path)
		for code: String in raw_pop.keys():
			if regions.has(code):
				hook_pop[code] = float(raw_pop[code])
		print("MERGE|HOOK|population=PRESENT regions_with_pop=", hook_pop.size())
	else:
		print("MERGE|HOOK|population=ABSENT (D7 criterion inactive — pending research task)")
	if FileAccess.file_exists(features_hook_path):
		var raw_feat := _load_json(features_hook_path)
		for code: String in raw_feat.keys():
			if regions.has(code):
				hook_sites[code] = int(raw_feat[code].get("sites", 0))
				hook_center[code] = int(raw_feat[code].get("urban_center_pop", 0))
		var sites_positive := 0
		var centers_positive := 0
		for code: String in hook_sites.keys():
			if hook_sites[code] > 0:
				sites_positive += 1
			if hook_center.get(code, 0) > 0:
				centers_positive += 1
		print("MERGE|HOOK|features=PRESENT regions_with_sites=", sites_positive, " regions_with_center=", centers_positive)
	else:
		print("MERGE|HOOK|features=ABSENT (D8 terrain/resource-site criterion inactive — pending research task)")
	return true

# ---------------------------------------------------------------- metrics

func _compute_metrics() -> void:
	# Mark largest region per country (needed by every variant as the >=1 floor).
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var largest: String = ids[0]
		for rid: String in ids:
			if _true_area(regions[rid]["polys"]) > _true_area(regions[largest]["polys"]):
				largest = rid
		regions[largest]["is_largest"] = true

	for code: String in regions.keys():
		var r: Dictionary = regions[code]
		var polys: Array = r["polys"]
		# Cos-latitude correction from the largest polygon's centroid
		# (same convention as tools/consolidate_subdivisions.gd).
		var max_poly: PackedVector2Array = polys[0]
		for p: PackedVector2Array in polys:
			if p.size() > max_poly.size():
				max_poly = p
		var c := _poly_centroid(max_poly)
		var cos_c := maxf(0.15, cos(deg_to_rad(c.y)))
		var area := 0.0
		var perim := 0.0
		var min_pt := Vector2(1e12, 1e12)
		var max_pt := Vector2(-1e12, -1e12)
		for p: PackedVector2Array in polys:
			area += absf(_shoelace(p)) * 0.5
			for i: int in p.size():
				var a: Vector2 = p[i]
				var b: Vector2 = p[(i + 1) % p.size()]
				perim += Vector2((b.x - a.x) * cos_c, b.y - a.y).length()
			for pt: Vector2 in p:
				min_pt.x = minf(min_pt.x, pt.x)
				min_pt.y = minf(min_pt.y, pt.y)
				max_pt.x = maxf(max_pt.x, pt.x)
				max_pt.y = maxf(max_pt.y, pt.y)
		area *= cos_c
		var compact := perim / sqrt(4.0 * PI * area) if area > 0.0 else 99.0
		var w := (max_pt.x - min_pt.x) * cos_c
		var h := max_pt.y - min_pt.y
		var elong := maxf(w, h) / maxf(0.001, minf(w, h))
		r["area"] = area
		r["compact"] = compact
		r["elong"] = elong
		r["npoly"] = polys.size()
		r["bbox"] = Rect2(min_pt, max_pt - min_pt).grow(TOUCH_EPS_FALLBACK)

func _true_area(polys: Array) -> float:
	var a := 0.0
	for p: PackedVector2Array in polys:
		a += absf(_shoelace(p)) * 0.5
	return a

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

# ---------------------------------------------------------------- adjacency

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
	print("MERGE|ADJ|bbox_culled_pairs_tested=", pairs_tested)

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

## For each country: which neighbour countries do its regions land-touch, and which
## regions are the country's ONLY land contact with a neighbour (removing them would
## erase the border). Neighbour set comes from world_adjacency.json (the game's graph);
## maritime-only neighbours simply get zero land-touching regions and are never flagged.
func _compute_sole_border() -> void:
	var touches := 0
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var neighbours: Array = country_adj.get(country, [])
		var per_neighbour := {}  # neighbour country -> Array[String] region codes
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
					touches += 1
		for nb: String in per_neighbour.keys():
			if per_neighbour[nb].size() == 1:
				sole_border[per_neighbour[nb][0]] = true
	print("MERGE|CONTACT|region_country_touches=", touches, " sole_border_regions=", sole_border.size())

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
	var missing := 0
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
			# Coastal rounding leaves a few capitals just outside every region;
			# assign the nearest region of the same country so K2 still protects it.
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
		else:
			missing += 1
	print("MERGE|CAPITAL|capitals_contained_in_a_region=", found, " not_contained=", missing, " nearest_fallback=", fallbacks)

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

## Per-country city quota (D16 Checkpoint 2): rank each country's regions by the largest
## assigned Natural Earth urban centre, descending.  Only regions with urban_center_pop > 0
## are eligible — a region with no real urban centre is not a "city region" and must survive
## on structural criteria alone.  Ties are deterministic (urban_center_pop, true area, code)
## so the quota is a hard top-N rather than an all-tied expansion.
func _compute_quota_ranks() -> void:
	var positive := 0
	var zero := 0
	var countries := 0
	for country: String in by_parent.keys():
		var eligible: Array = []
		for rid: String in by_parent[country]:
			if int(hook_center.get(rid, 0)) > 0:
				eligible.append(rid)
			else:
				zero += 1
		eligible.sort_custom(func(a: String, b: String) -> bool:
			var ca := int(hook_center.get(a, 0))
			var cb := int(hook_center.get(b, 0))
			if ca != cb:
				return ca > cb
			var aa := float(regions[a]["area"])
			var ab := float(regions[b]["area"])
			if not is_equal_approx(aa, ab):
				return aa > ab
			return a < b)
		quota_order[country] = eligible
		positive += eligible.size()
		if not eligible.is_empty():
			countries += 1
		for i: int in eligible.size():
			quota_rank[eligible[i]] = i + 1
	quota_positive_countries = countries
	print("MERGE|QUOTA_RANK|positive_center_regions=", positive, "|zero_center_regions=", zero,
		"|countries_with_positive_center=", countries, "|countries=", by_parent.size())

# ---------------------------------------------------------------- isolated features

## D16 candidate datasets contain many island admin-1 features with no same-country
## neighbour at all.  A non-kept connected component with no kept neighbour survives
## as one merged region ("auto"), so those islands become one region each and put a
## hard floor under any criteria-only count.  This report makes that floor visible.
func _report_isolated() -> void:
	var rows: Array = []
	var per_country := {}
	for code: String in regions.keys():
		if not adj[code].is_empty():
			continue
		var parent: String = regions[code]["parent"]
		per_country[parent] = per_country.get(parent, 0) + 1
		rows.append("%s:%.4f:%d:%d" % [code, regions[code]["area"],
			int(hook_pop.get(code, 0)), int(hook_center.get(code, 0))])
	rows.sort()
	var by_country: Array = []
	for parent: String in per_country.keys():
		by_country.append("%s:%d" % [parent, per_country[parent]])
	by_country.sort()
	print("MERGE|ISOLATED|count=", rows.size(), "|countries=", by_country.size(), "|by_country=", ",".join(by_country))
	print("MERGE|ISOLATED_DETAIL|code:area_deg2:population:urban_center|", ",".join(rows))

func _count_isolated() -> int:
	var count := 0
	for code: String in regions.keys():
		if adj[code].is_empty():
			count += 1
	return count

## Optional D16 min-size policy for the criteria analysis (disabled by default):
## an isolated (zero same-country neighbour) feature below the floor that has no
## real urban centre, is not a capital and is not a sole land border is absorbed
## into its country's largest region (a virtual merge edge, so the territory stays
## playable as part of that region instead of becoming its own region).
func _apply_isolated_absorption() -> int:
	if isolated_sliver_floor <= 0.0:
		return 0
	var absorbed := 0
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
			if regions[rid]["area"] >= isolated_sliver_floor:
				continue
			if regions[rid]["has_capital"] or sole_border.has(rid):
				continue
			if float(hook_center.get(rid, 0)) >= isolated_keep_center:
				continue
			adj[rid].append(largest)
			adj[largest].append(rid)
			absorbed += 1
	return absorbed

# ---------------------------------------------------------------- dataset shape report

func _report_dataset_shape() -> void:
	var areas: Array = []
	var compacts: Array = []
	var elongs: Array = []
	var degrees: Array = []
	var multi_poly := 0
	var isolated := 0
	var below_3_5 := 0
	var counts: Array = []
	var max_count := 0
	var countries_over_22 := 0
	for code: String in regions.keys():
		var r: Dictionary = regions[code]
		areas.append(r["area"])
		compacts.append(r["compact"])
		elongs.append(r["elong"])
		degrees.append(adj[code].size())
		if r["npoly"] > 1:
			multi_poly += 1
		if r["area"] < 3.5:
			below_3_5 += 1
		if adj[code].is_empty():
			isolated += 1
	for country: String in by_parent.keys():
		var n: int = by_parent[country].size()
		counts.append(n)
		max_count = maxi(max_count, n)
		if n > 22:
			countries_over_22 += 1
	areas.sort()
	compacts.sort()
	elongs.sort()
	degrees.sort()
	counts.sort()
	print("MERGE|SHAPE|regions_below_3.5deg2=", below_3_5, " multi_polygon_regions=", multi_poly, " zero_same_country_neighbours=", isolated)
	print("MERGE|SHAPE|area_min=", snappedf(areas[0], 0.01), " area_p10=", snappedf(areas[areas.size() / 10], 0.01), " area_median=", snappedf(areas[areas.size() / 2], 0.01), " area_max=", snappedf(areas[-1], 0.01))
	print("MERGE|SHAPE|compact_p50=", snappedf(compacts[compacts.size() / 2], 0.01), " compact_p90=", snappedf(compacts[compacts.size() * 9 / 10], 0.01), " compact_max=", snappedf(compacts[-1], 0.01))
	print("MERGE|SHAPE|elong_p50=", snappedf(elongs[elongs.size() / 2], 0.01), " elong_max=", snappedf(elongs[-1], 0.01))
	print("MERGE|SHAPE|regions_per_country_min=", counts[0], " median=", counts[counts.size() / 2], " max=", max_count, " countries_over_22=", countries_over_22)
	print("MERGE|SHAPE|same_country_neighbours_p50=", degrees[degrees.size() / 2], " p75=", degrees[degrees.size() * 3 / 4], " p90=", degrees[degrees.size() * 9 / 10], " max=", degrees[-1])
	var hub_counts := ""
	for threshold: int in range(0, 11):
		var at_or_above := 0
		for degree: int in degrees:
			if degree >= threshold:
				at_or_above += 1
		hub_counts += "%d:%d%s" % [threshold, at_or_above, "," if threshold < 10 else ""]
	print("MERGE|SHAPE|hub_ge|", hub_counts)

# ---------------------------------------------------------------- variants

func _variant_list() -> Array:
	# Every variant carries the K1 floor (largest region per country always kept) so no
	# country can end with zero regions. V0 is the no-op sanity baseline.
	if not sweep_quota_top_ns.is_empty():
		return _quota_sweep_variants()
	if not sweep_area_floors.is_empty() or not sweep_h1c_thresholds.is_empty():
		return _sweep_variants()
	return [
		{"name": "V0_keep_all", "keep_all": true},
		{"name": "V1_area_ge_1", "area_min": 1.0},
		{"name": "V2_area_ge_2", "area_min": 2.0},
		{"name": "V3_area_ge_3.5", "area_min": 3.5},
		{"name": "V4_area_ge_5", "area_min": 5.0},
		{"name": "V5_area_ge_8", "area_min": 8.0},
		{"name": "V6_area_ge_12", "area_min": 12.0},
		{"name": "V7_largest_only", "largest_only": true},
		{"name": "V8_core_capital_area3.5", "capital": true, "area_min": 3.5},
		{"name": "V9_core_capital_compact", "capital": true, "compact_max": COMPACT_MAX},
		{"name": "V10_geo_min_a3.5", "capital": true, "area_min": 3.5, "hub_min": HUB_MIN_BORDERS, "sole_border": true},
		{"name": "V11_geo_a5", "capital": true, "area_min": 5.0, "hub_min": HUB_MIN_BORDERS, "sole_border": true},
		{"name": "V11c_geo_a5_center", "capital": true, "area_min": 5.0, "hub_min": HUB_MIN_BORDERS, "sole_border": true, "population_center": true},
		{"name": "V12_geo_a8", "capital": true, "area_min": 8.0, "hub_min": HUB_MIN_BORDERS, "sole_border": true},
	]

func _sweep_variants() -> Array:
	# D16 Leg 2a grid: V11 structural set (K1+K2+K3+K5+K6) x K3 sliver floor x
	# K5 hub threshold x generalized H1c threshold (population >= T AND urban
	# center >= T).  The K5 threshold is included because 4 was tuned on 938
	# macro-regions; real admin-1 districts have far more same-country neighbours.
	var floors: Array = sweep_area_floors if not sweep_area_floors.is_empty() else [5.0]
	var thresholds: Array = sweep_h1c_thresholds if not sweep_h1c_thresholds.is_empty() else [0.0]
	var hubs: Array = sweep_hub_mins if not sweep_hub_mins.is_empty() else [sweep_hub_min]
	var variants: Array = []
	for floor: float in floors:
		for hub: int in hubs:
			for threshold: float in thresholds:
				var floor_label := _format_threshold(floor)
				var hub_label := "off" if hub < 0 else str(hub)
				var h1c_label := "off" if threshold <= 0.0 else _format_threshold(threshold)
				variants.append({
					"name": "D16_A%s_H%s_H1c%s" % [floor_label, hub_label, h1c_label],
					"capital": true,
					"area_min": floor,
					"hub_min": hub,
					"sole_border": true,
					"population_center": threshold > 0.0,
					"no_population_hook": threshold <= 0.0,
					"h1c_threshold": threshold,
				})
	return variants

func _quota_sweep_variants() -> Array:
	# D16 Leg 2a-bis: K1+K2+K3(A)+K6 + per-country top-N urban-center quota, K5 OFF.
	# The quota replaces the global H1c threshold (no population-based fallback), so
	# small and mid-size countries keep city depth even when no city reaches a global
	# threshold.  A8 is the default floor; --area-floors can sweep A5/A12.
	var floors: Array = sweep_area_floors if not sweep_area_floors.is_empty() else [QUOTA_AREA_FLOOR]
	var variants: Array = []
	for floor: float in floors:
		for top_n: int in sweep_quota_top_ns:
			variants.append({
				"name": "D16_A%s_Q%d" % [_format_threshold(floor), top_n],
				"capital": true,
				"area_min": floor,
				"hub_min": -1,  # K5 explicitly off — anti-correlated with country size (leg 2a)
				"sole_border": true,
				"quota_top_n": top_n,
				"no_population_hook": true,
			})
	return variants

func _quota_stats(top_n: int) -> Dictionary:
	# Diagnostics for the documented quota decisions: how often K2 keeps a capital outside
	# the top-N (the N+1 case), and how many cutoff-tied regions the deterministic
	# tie-break excludes (the alternative is keep-all-tied).
	var capital_outside := 0
	var tie_excluded := 0
	var tie_countries := 0
	for country: String in by_parent.keys():
		var order: Array = quota_order.get(country, [])
		var has_cap := false
		var cap_center := 0
		var cap_rank := 0
		for rid: String in by_parent[country]:
			if regions[rid]["has_capital"]:
				has_cap = true
				cap_center = int(hook_center.get(rid, 0))
				cap_rank = int(quota_rank.get(rid, 0))
				break
		# Only countries that actually have a capital entry can have a capital outside the
		# quota; countries without a capital (no capital_cities row) are not counted.
		if has_cap and not order.is_empty() and (cap_center <= 0 or cap_rank <= 0 or cap_rank > top_n):
			capital_outside += 1
		if order.size() > top_n:
			var cutoff := int(hook_center.get(order[top_n - 1], 0))
			var extra := 0
			for i: int in range(top_n, order.size()):
				if int(hook_center.get(order[i], 0)) == cutoff:
					extra += 1
			if extra > 0:
				tie_countries += 1
				tie_excluded += extra
	return {"capital_outside": capital_outside, "tie_excluded": tie_excluded, "tie_countries": tie_countries}

func _format_threshold(value: float) -> String:
	if is_equal_approx(value, round(value)):
		return str(int(round(value)))
	return str(value)

func _should_keep(rid: String, cfg: Dictionary, reasons: Dictionary) -> bool:
	var r: Dictionary = regions[rid]
	if cfg.get("keep_all", false):
		return true
	if cfg.get("largest_only", false):
		return r["is_largest"]
	if r["is_largest"]:
		reasons["largest"] += 1
		return true
	if cfg.get("capital", false) and r["has_capital"]:
		reasons["capital"] += 1
		return true
	if cfg.has("area_min") and r["area"] >= float(cfg["area_min"]):
		reasons["area"] += 1
		return true
	if cfg.has("compact_max") and r["compact"] <= float(cfg["compact_max"]) and r["area"] >= COMPACT_AREA_FLOOR:
		reasons["compact"] += 1
		return true
	if cfg.has("hub_min") and int(cfg["hub_min"]) >= 0 and adj[rid].size() >= int(cfg["hub_min"]):
		reasons["hub"] += 1
		return true
	if cfg.get("sole_border", false) and sole_border.has(rid):
		reasons["sole_border"] += 1
		return true
	if cfg.has("quota_top_n"):
		# Per-country city quota (D16 leg 2a-bis).  quota_rank only exists for regions
		# with urban_center_pop > 0, so zero-center regions never pass this test.
		if int(quota_rank.get(rid, 0)) > 0 and int(quota_rank[rid]) <= int(cfg["quota_top_n"]):
			reasons["quota"] += 1
			return true
	if cfg.get("population_center", false):
		# H1c (adopted 2026-12-07): a region keeps its population-center status
		# only when it actually contains an urban center, not merely area-share
		# people.  The D16 sweep generalizes the threshold (population AND urban
		# center >= T); the default variant keeps the alpha.41 250k constants.
		var threshold := float(cfg.get("h1c_threshold", POP_HOOK_KEEP_MIN))
		var center_threshold := float(cfg.get("h1c_center_threshold", threshold))
		if hook_pop.has(rid) and float(hook_pop[rid]) >= threshold and int(hook_center.get(rid, 0)) >= center_threshold:
			reasons["population_center_hook"] += 1
			return true
	elif not cfg.get("no_population_hook", false) and hook_pop.has(rid) and float(hook_pop[rid]) >= POP_HOOK_KEEP_MIN:
		reasons["population_hook"] += 1
		return true
	if hook_sites.has(rid) and int(hook_sites[rid]) > 0:
		reasons["site_hook"] += 1
		return true
	return false

func _run_variant(variant: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var name: String = variant["name"]
	var reasons := {"largest": 0, "capital": 0, "area": 0, "compact": 0, "hub": 0, "sole_border": 0, "quota": 0, "population_hook": 0, "population_center_hook": 0, "site_hook": 0}
	var per_country := {}
	var total := 0
	var auto_kept_components := 0
	var collapsed := []
	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var kept := {}
		for rid: String in ids:
			if _should_keep(rid, variant, reasons):
				kept[rid] = true
		if kept.is_empty():
			# Defensive: the largest-flag guarantees this never fires, but never ship a
			# country with zero regions.
			for rid: String in ids:
				if regions[rid]["is_largest"]:
					kept[rid] = true
					break
		# Absorb non-kept regions into touching kept regions. A non-kept connected
		# component with NO kept neighbour survives as one merged region (e.g. an
		# overseas territory that touches nothing kept) — you cannot merge across ocean.
		var seen := {}
		var count := kept.size()
		for rid: String in ids:
			if kept.has(rid) or seen.has(rid):
				continue
			var queue := [rid]
			seen[rid] = true
			var touches_kept := false
			while not queue.is_empty():
				var cur: String = queue.pop_back()
				for nb: String in adj.get(cur, []):
					if kept.has(nb):
						touches_kept = true
					elif not seen.has(nb):
						seen[nb] = true
						queue.append(nb)
			if not touches_kept:
				count += 1
				auto_kept_components += 1
		per_country[country] = count
		total += count
		if count <= INTERESTING_MAX and ids.size() >= COLLAPSE_CURRENT_MIN:
			collapsed.append({"code": country, "current": ids.size(), "result": count})
	variant_results[name] = per_country

	var counts: Array = []
	for country: String in per_country.keys():
		counts.append(int(per_country[country]))
	counts.sort()
	var eq1 := 0
	var eq2 := 0
	var lt3 := 0
	for n: int in counts:
		if n == 1:
			eq1 += 1
		if n == 2:
			eq2 += 1
		if n < 3:
			lt3 += 1
	var dt := Time.get_ticks_msec() - t0
	print("MERGE|VARIANT|", name, "|total=", total, "|min=", counts[0], "|median=", counts[counts.size() / 2], "|max=", counts[-1],
		"|eq1=", eq1, "|eq2=", eq2, "|lt3=", lt3, "|auto_kept_components=", auto_kept_components, "|ms=", dt)
	print("MERGE|REASONS|", name, "|largest=", reasons["largest"], "|capital=", reasons["capital"], "|area=", reasons["area"],
		"|compact=", reasons["compact"], "|hub=", reasons["hub"], "|sole_border=", reasons["sole_border"],
		"|quota=", reasons["quota"],
		"|population_hook=", reasons["population_hook"], "|population_center_hook=", reasons["population_center_hook"], "|site_hook=", reasons["site_hook"])
	if variant.has("quota_top_n"):
		var qs := _quota_stats(int(variant["quota_top_n"]))
		print("MERGE|QUOTA|", name, "|top_n=", variant["quota_top_n"],
			"|countries_eligible=", quota_positive_countries, "|capital_outside_quota=", qs["capital_outside"],
			"|tie_excluded=", qs["tie_excluded"], "|tie_countries=", qs["tie_countries"])
	collapsed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["current"]) > int(b["current"]))
	var shown := mini(COLLAPSE_PRINT_CAP, collapsed.size())
	print("MERGE|COLLAPSE|", name, "|count=", collapsed.size())
	for i: int in shown:
		print("MERGE|COLLAPSE_ROW|", name, "|", collapsed[i]["code"], "|", collapsed[i]["current"], "->", collapsed[i]["result"])

# ---------------------------------------------------------------- json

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
		printerr("MERGE|FATAL json parse failed: ", path, " ", json.get_error_message())
		return {}
	return json.get_data()