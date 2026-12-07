extends SceneTree

## regenerate_regions_v11.gd — Milestone B1 / adopted D15 + H1c region rework.
##
## Applies the V11 criteria (D15) plus the approved H1c population-center hook to
## assets/world_regions_subnational.json and merges the removed regions'
## geometry into neighbouring kept regions. Dry-run by default; writes only when
## WRITE=1. This tool is intentionally a separate, gated step from the read-only
## analysis tool: run it, review the report, then opt in.
##
## Criteria (keep a region if any fires):
##   K1 largest region in its country
##   K2 contains the country's capital (nearest-region fallback for the 12 misses)
##   K3 true area >= 5 deg^2
##   K5 >= 4 same-country region neighbours (strategic hub)
##   K6 sole land contact with a declared neighbour country
##   H1c population >= 250k AND urban_center_pop >= 250k (approved 2026-12-07)
##   H2 >= 1 resource/industry site (inert in B1; sites are 0)
##
## Merge rules:
##   - Non-kept regions form connected components over same-country adjacency.
##   - A component with kept neighbours is merged into the kept neighbour with
##     the longest shared border (tie: lowest region code).
##   - A component with no kept neighbour survives as one merged region (largest
##     member keeps its id/name); regions cannot merge across ocean.
##   - Geometry is dissolved with Geometry2D.merge_polygons in scaled space;
##     antimeridian/degenerate shapes fall back to multi-polygon appends.
##
## Outputs:
##   assets/world_regions_subnational.json  (only with WRITE=1)
##   assets/region_id_map.json              (only with WRITE=1) old -> new ids
##
## Run from repo root:
##   $g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
##   & $g --headless --log-file b1_region_regen_dryrun.log --path new-game-project -s res://tools/regenerate_regions_v11.gd
##   $env:WRITE='1'; $env:EXPECTED='893'; & $g ...   # after review

const SUBNATIONAL_PATH := "res://assets/world_regions_subnational.json"
const COUNTRIES_PATH := "res://assets/world_regions.json"
const ADJACENCY_PATH := "res://assets/world_adjacency.json"
const CAPITALS_PATH := "res://assets/capital_cities.json"
const POPULATION_HOOK_PATH := "res://assets/region_populations.json"
const FEATURES_HOOK_PATH := "res://assets/region_features.json"

const TOUCH_EPS := 0.02
const TOUCH_EPS_FALLBACK := 0.06
const HUB_MIN_BORDERS := 4
const H1_AREA_MIN := 5.0
const POP_HOOK_KEEP_MIN := 250000.0
const POP_CENTER_MIN := 250000.0
const CLIP_SCALE := 1000.0

# Expected final count from the hook re-run; override with EXPECTED=-1 to skip.
const DEFAULT_EXPECTED := 893

var regions := {}        # region code -> {name, parent, polys, area, ...}
var by_parent := {}      # country -> Array[String]
var country_polys := {}  # country -> Array[PackedVector2Array]
var country_adj := {}    # country -> Array[String]
var capitals := {}       # country -> Vector2
var adj := {}            # region -> Array[String] same-country neighbours
var sole_border := {}    # region -> true
var hook_pop := {}       # region -> float
var hook_sites := {}     # region -> int
var hook_center := {}    # region -> int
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
	print("REGEN|LOAD|countries=", country_polys.size(), " regions=", regions.size())
	_compute_metrics()
	_compute_adjacency()
	_compute_sole_border()
	_compute_capitals()
	print("REGEN|PHASE|metrics_ms=", Time.get_ticks_msec() - t0)

	var result := _regenerate()
	if result.is_empty():
		quit(1)
		return

	var errors: Array[String] = _validate_result(result)
	for err: String in errors:
		printerr("REGEN|ERROR|", err)
	if not errors.is_empty():
		printerr("REGEN|REFUSING_TO_WRITE")
		quit(1)
		return

	print("REGEN|DRY_RUN|" if not write_enabled else "REGEN|WRITE|", "regions=", result["regions"].size(),
		"|kept=", result["kept_count"], "|auto_components=", result["auto_count"],
		"|expected=", expected, "|match=", expected < 0 or result["regions"].size() == expected)
	print("ELAPSED=", Time.get_ticks_msec() - t0, " ms")

	if write_enabled:
		_save_json(SUBNATIONAL_PATH, result["regions"])
		_save_json("res://assets/region_id_map.json", result["id_map"])
		print("REGEN|WROTE|", SUBNATIONAL_PATH, ",res://assets/region_id_map.json")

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
			"name": r.get("name", code),
			"parent": parent,
			"polys": polys,
			"has_capital": false,
			"is_largest": false,
			"area": 0.0,
		}
		if not by_parent.has(parent):
			by_parent[parent] = []
		by_parent[parent].append(code)
		adj[code] = []

	if FileAccess.file_exists(POPULATION_HOOK_PATH):
		var raw_pop := _load_json(POPULATION_HOOK_PATH)
		for code: String in raw_pop.keys():
			if regions.has(code):
				hook_pop[code] = float(raw_pop[code])
	if FileAccess.file_exists(FEATURES_HOOK_PATH):
		var raw_feat := _load_json(FEATURES_HOOK_PATH)
		for code: String in raw_feat.keys():
			if regions.has(code):
				hook_sites[code] = int(raw_feat[code].get("sites", 0))
				hook_center[code] = int(raw_feat[code].get("urban_center_pop", 0))
	print("REGEN|HOOK|population=", hook_pop.size(), "|features=", hook_center.size())
	return true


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
		r["area"] = _area_corrected(r["polys"])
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


# ---------------------------------------------------------------- criteria

func _should_keep(rid: String, reasons: Dictionary) -> bool:
	var r: Dictionary = regions[rid]
	if r["is_largest"]:
		reasons["largest"] += 1
		return true
	if r["has_capital"]:
		reasons["capital"] += 1
		return true
	if r["area"] >= H1_AREA_MIN:
		reasons["area"] += 1
		return true
	if adj[rid].size() >= HUB_MIN_BORDERS:
		reasons["hub"] += 1
		return true
	if sole_border.has(rid):
		reasons["sole_border"] += 1
		return true
	if hook_pop.has(rid) and float(hook_pop[rid]) >= POP_HOOK_KEEP_MIN and int(hook_center.get(rid, 0)) >= POP_CENTER_MIN:
		reasons["population_center"] += 1
		return true
	if hook_sites.has(rid) and int(hook_sites[rid]) > 0:
		reasons["site"] += 1
		return true
	return false


# ---------------------------------------------------------------- regenerate

func _regenerate() -> Dictionary:
	var reasons := {"largest": 0, "capital": 0, "area": 0, "hub": 0, "sole_border": 0, "population_center": 0, "site": 0}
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
	var country_report := {}

	for country: String in by_parent.keys():
		var ids: Array = by_parent[country]
		var kept: Dictionary = kept_by_country[country]
		var assigned := {}  # target kept id -> Array[source ids]
		var consumed := {}
		var before := ids.size()

		# Kept regions are copied first; absorbed geometry is appended below.
		for rid: String in ids:
			if kept.has(rid):
				out_regions[rid] = _make_output_region(rid, regions[rid]["polys"])
				id_map[rid] = rid

		# Connected components of non-kept regions.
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
					if regions[member]["area"] > regions[retained]["area"]:
						retained = member
				var comp_polys: Array = []
				for member: String in component:
					comp_polys.append_array(regions[member]["polys"])
					id_map[member] = retained
				out_regions[retained] = _make_output_region(retained, _dissolve(comp_polys))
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
			for member: String in component:
				target_polys.append_array(regions[member]["polys"])
				id_map[member] = best_target
			out_regions[best_target] = _make_output_region(best_target, _dissolve(target_polys))

		var after := 0
		for rid: String in out_regions.keys():
			if regions.has(rid) and regions[rid]["parent"] == country:
				after += 1
		country_report[country] = {"before": before, "after": after}
		if before != after:
			print("REGEN|COUNTRY|", country, "|", before, "->", after)

	# Counts / review lines.
	var over_22: Array[String] = []
	var one_region: Array[String] = []
	for country: String in country_report.keys():
		var info: Dictionary = country_report[country]
		if int(info["after"]) > 22:
			over_22.append(country + ":" + str(info["after"]))
		if int(info["after"]) <= 1 and int(info["before"]) > 1:
			one_region.append(country + ":" + str(info["before"]) + "->1")
	print("REGEN|RESULT|kept=", kept_count, "|auto_components=", auto_count, "|regions=", out_regions.size())
	print("REGEN|REASONS|largest=", reasons["largest"], "|capital=", reasons["capital"], "|area=", reasons["area"],
		"|hub=", reasons["hub"], "|sole_border=", reasons["sole_border"],
		"|population_center=", reasons["population_center"], "|site=", reasons["site"])
	print("REGEN|SYR|", country_report.get("SYR", {}))
	print("REGEN|OVER22|", ",".join(over_22) if not over_22.is_empty() else "none")
	print("REGEN|COLLAPSED_TO_ONE|", ",".join(one_region) if not one_region.is_empty() else "none")

	return {
		"regions": out_regions,
		"id_map": id_map,
		"kept_count": kept_count,
		"auto_count": auto_count,
		"country_report": country_report,
	}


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
				var res := Geometry2D.merge_polygons(merged[i], merged[j])
				if res.size() == 1:
					merged[i] = res[0]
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
	return json.get_data()


func _save_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("REGEN|FATAL cannot write ", path)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
