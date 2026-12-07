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
var country_bbox := {}   # country code -> Rect2 (cached)
var variant_results := {}  # variant name -> per-country count dict (for the CSV)

func _init() -> void:
	var t0 := Time.get_ticks_msec()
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
	var t_adj := Time.get_ticks_msec()
	print("MERGE|PHASE|adjacency_and_contacts_ms=", t_adj - t_metrics)

	_report_dataset_shape()

	for variant: Dictionary in _variant_list():
		_run_variant(variant)

	print("MERGE|CSV_HEADER|code,current,V0_keep_all,V1_area_ge_1,V2_area_ge_2,V3_area_ge_3.5,V4_area_ge_5,V5_area_ge_8,V6_area_ge_12,V7_largest_only,V8_core_capital_area3.5,V9_core_capital_compact,V10_geo_min_a3.5,V11_geo_a5,V11c_geo_a5_center,V12_geo_a8")
	var codes: Array = by_parent.keys()
	codes.sort()
	for code: String in codes:
		var current: int = by_parent[code].size()
		var row := code + "," + str(current)
		for vname: String in variant_results.keys():
			row += "," + str(variant_results[vname].get(code, 0))
		print("MERGE|CSV|" + row)

	print("ELAPSED=", Time.get_ticks_msec() - t0, " ms")
	print("MERGE|DONE")
	quit(0)

# ---------------------------------------------------------------- loading

func _load_inputs() -> bool:
	var raw_subs := _load_json(SUBNATIONAL_PATH)
	var raw_countries := _load_json(COUNTRIES_PATH)
	var raw_adj := _load_json(ADJACENCY_PATH)
	var raw_caps := _load_json(CAPITALS_PATH)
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
	if FileAccess.file_exists(POPULATION_HOOK_PATH):
		var raw_pop := _load_json(POPULATION_HOOK_PATH)
		for code: String in raw_pop.keys():
			if regions.has(code):
				hook_pop[code] = float(raw_pop[code])
		print("MERGE|HOOK|population=PRESENT regions_with_pop=", hook_pop.size())
	else:
		print("MERGE|HOOK|population=ABSENT (D7 criterion inactive — pending research task)")
	if FileAccess.file_exists(FEATURES_HOOK_PATH):
		var raw_feat := _load_json(FEATURES_HOOK_PATH)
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

# ---------------------------------------------------------------- dataset shape report

func _report_dataset_shape() -> void:
	var areas: Array = []
	var compacts: Array = []
	var elongs: Array = []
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
	counts.sort()
	print("MERGE|SHAPE|regions_below_3.5deg2=", below_3_5, " multi_polygon_regions=", multi_poly, " zero_same_country_neighbours=", isolated)
	print("MERGE|SHAPE|area_min=", snappedf(areas[0], 0.01), " area_p10=", snappedf(areas[areas.size() / 10], 0.01), " area_median=", snappedf(areas[areas.size() / 2], 0.01), " area_max=", snappedf(areas[-1], 0.01))
	print("MERGE|SHAPE|compact_p50=", snappedf(compacts[compacts.size() / 2], 0.01), " compact_p90=", snappedf(compacts[compacts.size() * 9 / 10], 0.01), " compact_max=", snappedf(compacts[-1], 0.01))
	print("MERGE|SHAPE|elong_p50=", snappedf(elongs[elongs.size() / 2], 0.01), " elong_max=", snappedf(elongs[-1], 0.01))
	print("MERGE|SHAPE|regions_per_country_min=", counts[0], " median=", counts[counts.size() / 2], " max=", max_count, " countries_over_22=", countries_over_22)

# ---------------------------------------------------------------- variants

func _variant_list() -> Array:
	# Every variant carries the K1 floor (largest region per country always kept) so no
	# country can end with zero regions. V0 is the no-op sanity baseline (must equal 938).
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
	if cfg.has("hub_min") and adj[rid].size() >= int(cfg["hub_min"]):
		reasons["hub"] += 1
		return true
	if cfg.get("sole_border", false) and sole_border.has(rid):
		reasons["sole_border"] += 1
		return true
	if cfg.get("population_center", false):
		# H1c (adopted 2026-12-07): a region keeps its population-center status
		# only when it actually contains an urban center, not merely area-share people.
		if hook_pop.has(rid) and float(hook_pop[rid]) >= POP_HOOK_KEEP_MIN and int(hook_center.get(rid, 0)) >= POP_CENTER_MIN:
			reasons["population_center_hook"] += 1
			return true
	elif hook_pop.has(rid) and float(hook_pop[rid]) >= POP_HOOK_KEEP_MIN:
		reasons["population_hook"] += 1
		return true
	if hook_sites.has(rid) and int(hook_sites[rid]) > 0:
		reasons["site_hook"] += 1
		return true
	return false

func _run_variant(variant: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var name: String = variant["name"]
	var reasons := {"largest": 0, "capital": 0, "area": 0, "compact": 0, "hub": 0, "sole_border": 0, "population_hook": 0, "population_center_hook": 0, "site_hook": 0}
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
		"|population_hook=", reasons["population_hook"], "|population_center_hook=", reasons["population_center_hook"], "|site_hook=", reasons["site_hook"])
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