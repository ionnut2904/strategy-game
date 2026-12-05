extends SceneTree

## Consolidates real administrative subdivisions from world_subdivisions.svg into
## balanced macro-regions clipped strictly to the original world_regions.json borders:
## 1. Leaves world_regions.json untouched (original world_blank.svg country borders).
## 2. Unstacks overlapping SVG painter-order layers (e.g. TWN, MAR, LKA, KOS, BRA-DF, ATA) -> 0 overlaps.
## 3. Consolidates tiny adjacent real provinces/counties together (Geometry2D.merge_polygons) into
##    balanced, readable real macro-regions while preserving real administrative boundaries.
## 4. Clips every region strictly to world_regions.json and absorbs coastal diff slivers into
##    adjacent regions so toggling Borders never draws duplicate/mismatched coastlines.

const COUNTRIES_PATH := "res://assets/world_regions.json"
const SUBNATIONAL_PATH := "res://assets/world_regions_subnational.json"

const CLIP_SCALE := 1000.0
const BRIDGE_EPS := 6.0              # 0.006 deg gap bridge for adjacent SVG provinces
const OVERLAP_MIN_AREA_S := 20000.0  # 0.02 deg^2 in scaled units (1000^2)
const MIN_TRUE_AREA := 3.5           # Merge real provinces smaller than 3.5 cos(lat)-corrected deg^2
const SOFT_MAX_MERGED_AREA := 12.0   # Keep merged macro-regions balanced (prevent giant blobs)
const MAX_REGIONS_PER_COUNTRY := 22  # Cap mergeable provinces per country
const TINY_ISLAND_AREA := 0.85       # Attach small islands < 0.85 deg^2 to nearest region in same country
const ISLAND_ATTACH_DIST := 8.0

func _init() -> void:
	var raw_countries := _load_json(COUNTRIES_PATH)
	var raw_subs := _load_json(SUBNATIONAL_PATH)
	if raw_countries.is_empty() or raw_subs.is_empty():
		printerr("Failed to load input JSON files!")
		quit(1)
		return

	print("Loaded ", raw_countries.size(), " countries and ", raw_subs.size(), " raw real SVG subdivisions.")

	# Group raw subdivisions by parent_country in exact SVG painter's order
	var by_parent: Dictionary = {}
	for code: String in raw_subs.keys():
		var r: Dictionary = raw_subs[code]
		var parent: String = r.get("parent_country", "")
		if parent == "" or not raw_countries.has(parent):
			continue
		if not by_parent.has(parent):
			by_parent[parent] = []
		var polys_s: Array = []
		for poly_arr in r.get("polygons", []):
			var pv := PackedVector2Array()
			for pt in poly_arr:
				pv.append(Vector2(float(pt[0]), float(pt[1])))
			if pv.size() < 3:
				continue
			for split_p: PackedVector2Array in _split_at_meridian(pv, code):
				var sp := _scale_poly(split_p, CLIP_SCALE)
				sp = _dedupe_scaled(sp)
				if sp.size() >= 3 and _scaled_area(sp) > 500.0:
					polys_s.append(sp)
		if polys_s.is_empty():
			continue
		by_parent[parent].append({
			"id": code,
			"name": r.get("name", code),
			"parent_country": parent,
			"polys_s": polys_s
		})

	var final_subs: Dictionary = {}
	var total_subs := 0

	# Preserve countries not present in world_subdivisions.svg (CYN, KAS, SMR, SOL, VAT)
	for code: String in raw_countries.keys():
		if not by_parent.has(code):
			var c_polys: Array = raw_countries[code].get("polygons", [])
			if not c_polys.is_empty():
				var first_pv := PackedVector2Array()
				for pt in c_polys[0]:
					first_pv.append(Vector2(float(pt[0]), float(pt[1])))
				var c := _poly_centroid(first_pv)
				final_subs[code + "-1"] = {
					"id": code + "-1",
					"name": code,
					"parent_country": code,
					"center_2d": [snappedf(c.x, 0.00001), snappedf(c.y, 0.00001)],
					"polygons": c_polys
				}
				total_subs += 1

	# Process each country present in world_subdivisions.svg
	for parent: String in by_parent.keys():
		var country_polys_s := _country_json_to_scaled(raw_countries[parent], parent)
		var items: Array = by_parent[parent]

		# Step 1: Unstack overlapping SVG painter-order layers so regions are disjoint
		items = _unstack_painter_order(items)
		if items.is_empty():
			continue

		# Step 2: Consolidate small real subdivisions together (dissolving internal borders)
		var consolidated := _consolidate_real_regions(parent, items)

		# Step 3: Light simplification + de-overlap, then clip & fit to original country boundary
		for reg: Dictionary in consolidated:
			var simp_polys_s: Array = []
			for rp_s: PackedVector2Array in reg["polys_s"]:
				var gp := _scale_poly(rp_s, 1.0 / CLIP_SCALE)
				gp = _simplify_geo_poly(gp, 0.006)
				if gp.size() >= 3:
					simp_polys_s.append(_scale_poly(gp, CLIP_SCALE))
			if not simp_polys_s.is_empty():
				reg["polys_s"] = simp_polys_s
		consolidated = _unstack_painter_order(consolidated)

		if not country_polys_s.is_empty():
			consolidated = _fit_regions_to_country(parent, consolidated, country_polys_s)
			consolidated = _unstack_painter_order(consolidated)
			consolidated = _clip_regions_strictly(consolidated, country_polys_s)

		# Name cleanup (keep real administrative names; replace generic "Region X" with cardinal labels)
		var country_center := _compute_items_center(consolidated)
		var used_cardinal := {}
		for reg: Dictionary in consolidated:
			var r_name: String = reg["name"]
			var is_generic := (r_name.find(" - Region ") != -1) or (r_name.find(" - ") != -1 and r_name.split(" - ")[1].is_valid_int())
			if is_generic and consolidated.size() > 1:
				var base_cname: String = r_name.split(" - ")[0]
				var dir_lbl := _cardinal_label(reg["center_deg"] - country_center)
				if used_cardinal.has(dir_lbl):
					used_cardinal[dir_lbl] += 1
					r_name = "%s (%s %d)" % [base_cname, dir_lbl, used_cardinal[dir_lbl]]
				else:
					used_cardinal[dir_lbl] = 1
					r_name = "%s (%s)" % [base_cname, dir_lbl]

			var out_reg_polys: Array = []
			for rp_s: PackedVector2Array in reg["polys_s"]:
				var gp := _scale_poly(rp_s, 1.0 / CLIP_SCALE)
				if gp.size() >= 3:
					out_reg_polys.append(_poly_to_json_array(gp))
			if out_reg_polys.is_empty():
				continue

			final_subs[reg["id"]] = {
				"id": reg["id"],
				"name": r_name,
				"parent_country": parent,
				"center_2d": [snappedf(reg["center_deg"].x, 0.00001), snappedf(reg["center_deg"].y, 0.00001)],
				"polygons": out_reg_polys
			}
			total_subs += 1

	# Step 4: Verify 0 overlaps across all consolidated regions
	var overlap_count := _audit_overlaps(final_subs)
	print("Consolidated ", total_subs, " real regions across ", raw_countries.size(), " original countries. Overlaps: ", overlap_count)

	_save_json(SUBNATIONAL_PATH, final_subs)
	print("Saved clipped & consolidated ", SUBNATIONAL_PATH, " (world_regions.json unchanged).")
	quit(0)

func _country_json_to_scaled(country_dict: Dictionary, code: String) -> Array:
	var out: Array = []
	for poly_arr in country_dict.get("polygons", []):
		var pv := PackedVector2Array()
		for pt in poly_arr:
			pv.append(Vector2(float(pt[0]), float(pt[1])))
		if pv.size() < 3:
			continue
		for split_p: PackedVector2Array in _split_at_meridian(pv, code):
			var sp := _scale_poly(split_p, CLIP_SCALE)
			sp = _dedupe_scaled(sp)
			if sp.size() >= 3 and _scaled_area(sp) > 500.0:
				out.append(sp)
	return out

func _clip_regions_strictly(regions: Array, country_polys_s: Array) -> Array:
	var clipped_out: Array = []
	for reg: Dictionary in regions:
		var clipped_polys: Array = []
		for rp_s: PackedVector2Array in reg["polys_s"]:
			for cp_s: PackedVector2Array in country_polys_s:
				for ix: PackedVector2Array in Geometry2D.intersect_polygons(rp_s, cp_s):
					if ix.size() >= 3 and _scaled_area(ix) > 500.0:
						clipped_polys.append(_dedupe_scaled(ix))
		if not clipped_polys.is_empty():
			var copy := reg.duplicate()
			copy["polys_s"] = clipped_polys
			_refresh_item_metrics(copy)
			clipped_out.append(copy)
	return clipped_out

func _fit_regions_to_country(parent: String, consolidated: Array, country_polys_s: Array) -> Array:
	var fitted := _clip_regions_strictly(consolidated, country_polys_s)
	if fitted.is_empty():
		var fallback := {
			"id": parent + "-1",
			"name": parent,
			"parent_country": parent,
			"polys_s": country_polys_s.duplicate()
		}
		_refresh_item_metrics(fallback)
		return [fallback]

	# Collect any parts of original country_polys_s not yet covered due to SVG coastline differences
	var all_reg_polys: Array = []
	for reg: Dictionary in fitted:
		all_reg_polys.append_array(reg["polys_s"])

	var slivers: Array = []
	for cp_s: PackedVector2Array in country_polys_s:
		var remain: Array = [cp_s]
		var cp_bb := _compute_multi_bbox([cp_s])
		for rp_s: PackedVector2Array in all_reg_polys:
			if not cp_bb.intersects(_compute_multi_bbox([rp_s])):
				continue
			var next_rem: Array = []
			for frag: PackedVector2Array in remain:
				for cl: PackedVector2Array in Geometry2D.clip_polygons(frag, rp_s):
					if cl.size() >= 3 and _scaled_area(cl) > 800.0:
						next_rem.append(_dedupe_scaled(cl))
			remain = next_rem
			if remain.is_empty():
				break
		slivers.append_array(remain)

	if slivers.is_empty():
		return fitted

	# Attach each uncovered coastal/border sliver to the touching (or nearest) region
	var touched_regs: Dictionary = {}
	for sliver: PackedVector2Array in slivers:
		var s_bb := _compute_multi_bbox([sliver]).grow(15.0)
		var s_center := _poly_centroid(sliver) / CLIP_SCALE
		var best_idx := -1
		var best_dist := 1e18
		for idx in range(fitted.size()):
			var reg: Dictionary = fitted[idx]
			if s_bb.intersects(reg["bbox_s"]) and _scaled_lists_touch([sliver], reg["polys_s"]):
				var d := s_center.distance_squared_to(reg["center_deg"])
				if d < best_dist:
					best_dist = d
					best_idx = idx
		if best_idx == -1:
			for idx in range(fitted.size()):
				var d: float = s_center.distance_squared_to(fitted[idx]["center_deg"])
				if d < best_dist:
					best_dist = d
					best_idx = idx
		if best_idx != -1:
			fitted[best_idx]["polys_s"].append(sliver)
			touched_regs[best_idx] = true

	for idx: int in touched_regs.keys():
		var reg: Dictionary = fitted[idx]
		reg["polys_s"] = _union_scaled_list(reg["polys_s"], BRIDGE_EPS * 0.5)
		_refresh_item_metrics(reg)

	return fitted

# Subtracts higher-order (later in SVG) overlapping layers from lower-order layers
func _unstack_painter_order(items: Array) -> Array:
	var n := items.size()
	if n <= 1:
		return items

	# Precompute bounding boxes for quick culling
	var bboxes: Array = []
	for item: Dictionary in items:
		bboxes.append(_compute_multi_bbox(item["polys_s"]))

	var unstacked: Array = []
	for i in range(n):
		var cur_polys: Array = items[i]["polys_s"].duplicate()
		var bb_i: Rect2 = bboxes[i]

		for j in range(i + 1, n):
			var bb_j: Rect2 = bboxes[j]
			if not bb_i.intersects(bb_j):
				continue

			# Check if there is genuine interior overlap (not just shared border)
			var has_overlap := false
			for pa: PackedVector2Array in cur_polys:
				for pb: PackedVector2Array in items[j]["polys_s"]:
					for ix: PackedVector2Array in Geometry2D.intersect_polygons(pa, pb):
						if _scaled_area(ix) > OVERLAP_MIN_AREA_S:
							has_overlap = true
							break
					if has_overlap:
						break
				if has_overlap:
					break

			if not has_overlap:
				continue

			# Subtract higher layer j from cur_polys
			var next_polys: Array = []
			for pa: PackedVector2Array in cur_polys:
				var fragments: Array = [pa]
				for pb: PackedVector2Array in items[j]["polys_s"]:
					var next_frags: Array = []
					for frag: PackedVector2Array in fragments:
						for clipped: PackedVector2Array in Geometry2D.clip_polygons(frag, pb):
							if clipped.size() >= 3 and _scaled_area(clipped) > 2000.0:
								next_frags.append(_dedupe_scaled(clipped))
					fragments = next_frags
				next_polys.append_array(fragments)
			cur_polys = next_polys
			if cur_polys.is_empty():
				break

		if not cur_polys.is_empty():
			var item_copy: Dictionary = items[i].duplicate()
			item_copy["polys_s"] = cur_polys
			_refresh_item_metrics(item_copy)
			unstacked.append(item_copy)

	return unstacked

func _consolidate_real_regions(_parent: String, items: Array) -> Array:
	for item: Dictionary in items:
		_refresh_item_metrics(item)

	if items.size() <= 1:
		return items

	# Compute total country area to prevent any single merged region from swallowing the whole country
	var total_country_area := 0.0
	for item: Dictionary in items:
		total_country_area += item["true_area"]
	var hard_cap := maxf(8.0, minf(total_country_area * 0.42, maxf(SOFT_MAX_MERGED_AREA, total_country_area / 6.0)))

	# Phase 1: Merge smallest real regions (< MIN_TRUE_AREA, or while mergeable > MAX_REGIONS_PER_COUNTRY)
	# into their smallest adjacent touching real neighbor
	var unmergeable := {}
	var safety := 0
	while items.size() > 1 and safety < 600:
		safety += 1
		var mergeable_count := 0
		for it: Dictionary in items:
			if not unmergeable.has(it["id"]):
				mergeable_count += 1
		var need_count_reduction := mergeable_count > MAX_REGIONS_PER_COUNTRY
		var smallest_idx := -1
		var smallest_area := 1e18 if need_count_reduction else MIN_TRUE_AREA

		for i in range(items.size()):
			if unmergeable.has(items[i]["id"]):
				continue
			var a: float = items[i]["true_area"]
			if a < smallest_area:
				smallest_area = a
				smallest_idx = i

		if smallest_idx == -1:
			break

		var src: Dictionary = items[smallest_idx]
		var best_idx := -1
		var best_score := 1e18

		for j in range(items.size()):
			if j == smallest_idx:
				continue
			var cand: Dictionary = items[j]
			if not src["bbox_s"].grow(50.0).intersects(cand["bbox_s"].grow(50.0)):
				continue
			var combined_area: float = src["true_area"] + cand["true_area"]
			# Prevent medium regions from collapsing a whole country into 1 blob (allow tiny slivers < 1.2 to always merge)
			if src["true_area"] >= 1.2 and combined_area > hard_cap and not need_count_reduction:
				continue
			if not _scaled_lists_touch(src["polys_s"], cand["polys_s"]):
				continue
			var score: float = cand["true_area"]
			if combined_area > SOFT_MAX_MERGED_AREA:
				score += 500.0
			if score < best_score:
				best_score = score
				best_idx = j

		if best_idx == -1:
			unmergeable[src["id"]] = true
			continue

		var dst: Dictionary = items[best_idx]
		var combined: Array = dst["polys_s"].duplicate()
		combined.append_array(src["polys_s"])
		var merged := _union_scaled_list(combined, BRIDGE_EPS)
		if src["true_area"] > dst["true_area"]:
			dst["id"] = src["id"]
			dst["name"] = src["name"]
		dst["polys_s"] = merged
		_refresh_item_metrics(dst)
		items.remove_at(smallest_idx)

	# Phase 2: Group remaining tiny non-touching islands (< TINY_ISLAND_AREA) into nearest region
	var idx := items.size() - 1
	while idx >= 0 and items.size() > 1:
		var item: Dictionary = items[idx]
		if item["true_area"] < TINY_ISLAND_AREA:
			var max_d := 14.0 if item["true_area"] < 0.25 else ISLAND_ATTACH_DIST
			var best_j := -1
			var best_d := max_d
			for j in range(items.size()):
				if j == idx:
					continue
				var d: float = item["center_deg"].distance_to(items[j]["center_deg"])
				if d < best_d:
					best_d = d
					best_j = j
			if best_j != -1:
				var dst: Dictionary = items[best_j]
				if item["true_area"] > dst["true_area"]:
					dst["id"] = item["id"]
					dst["name"] = item["name"]
				dst["polys_s"].append_array(item["polys_s"])
				_refresh_item_metrics(dst)
				items.remove_at(idx)
		idx -= 1

	return items

func _refresh_item_metrics(item: Dictionary) -> void:
	var polys_s: Array = item["polys_s"]
	var max_p: PackedVector2Array = polys_s[0]
	for p: PackedVector2Array in polys_s:
		if p.size() > max_p.size():
			max_p = p
	var center_deg := _poly_centroid(max_p) / CLIP_SCALE
	var cos_lat := maxf(0.15, cos(deg_to_rad(center_deg.y)))
	var total_s := 0.0
	for p: PackedVector2Array in polys_s:
		total_s += _scaled_area(p)
	item["center_deg"] = center_deg
	item["true_area"] = (total_s / (CLIP_SCALE * CLIP_SCALE)) * cos_lat
	item["bbox_s"] = _compute_multi_bbox(polys_s)

func _scaled_lists_touch(a_list: Array, b_list: Array) -> bool:
	for pa: PackedVector2Array in a_list:
		for inf_a: PackedVector2Array in Geometry2D.offset_polygon(pa, BRIDGE_EPS * 2.5):
			for pb: PackedVector2Array in b_list:
				if not Geometry2D.intersect_polygons(inf_a, pb).is_empty():
					return true
	return false

func _union_scaled_list(polys_s: Array, eps: float) -> Array:
	var inflated: Array = []
	for p: PackedVector2Array in polys_s:
		for inf: PackedVector2Array in Geometry2D.offset_polygon(p, eps):
			if inf.size() >= 3:
				inflated.append(inf)
	var merged: Array = []
	for poly: PackedVector2Array in inflated:
		var current := poly
		var idx := 0
		while idx < merged.size():
			var res := Geometry2D.merge_polygons(merged[idx], current)
			if res.size() == 1:
				current = res[0]
				merged.remove_at(idx)
				idx = 0
			else:
				idx += 1
		merged.append(current)
	var out: Array = []
	for m: PackedVector2Array in merged:
		for shrunk: PackedVector2Array in Geometry2D.offset_polygon(m, -eps):
			if shrunk.size() >= 3:
				out.append(_dedupe_scaled(shrunk))
	return polys_s if out.is_empty() else out

func _audit_overlaps(subs: Dictionary) -> int:
	var by_p: Dictionary = {}
	for k: String in subs.keys():
		var p: String = subs[k]["parent_country"]
		if not by_p.has(p):
			by_p[p] = []
		var polys: Array = []
		for arr in subs[k]["polygons"]:
			var pv := PackedVector2Array()
			for pt in arr:
				pv.append(Vector2(float(pt[0]), float(pt[1])) * CLIP_SCALE)
			polys.append(pv)
		by_p[p].append({"id": k, "polys": polys})

	var count := 0
	for p: String in by_p.keys():
		var list: Array = by_p[p]
		for i in range(list.size()):
			for j in range(i + 1, list.size()):
				for pa: PackedVector2Array in list[i]["polys"]:
					for pb: PackedVector2Array in list[j]["polys"]:
						for ix: PackedVector2Array in Geometry2D.intersect_polygons(pa, pb):
							if _scaled_area(ix) > OVERLAP_MIN_AREA_S:
								count += 1
	return count

func _split_at_meridian(poly: PackedVector2Array, code: String) -> Array:
	if code == "ATA" or poly.size() < 3:
		return [poly]
	var crosses := false
	for i in range(poly.size()):
		if absf(poly[i].x - poly[(i + 1) % poly.size()].x) > 180.0:
			crosses = true
			break
	if not crosses:
		return [poly]

	var unrolled := PackedVector2Array()
	unrolled.append(poly[0])
	var offset := 0.0
	for i in range(1, poly.size()):
		var diff := poly[i].x - poly[i - 1].x
		if diff > 180.0:
			offset -= 360.0
		elif diff < -180.0:
			offset += 360.0
		unrolled.append(Vector2(poly[i].x + offset, poly[i].y))

	var min_x := 9999.0
	var max_x := -9999.0
	for pt in unrolled:
		if pt.x < min_x: min_x = pt.x
		if pt.x > max_x: max_x = pt.x
	var grid_shift := roundf((180.0 - (min_x + max_x) * 0.5) / 360.0) * 360.0
	var shifted := PackedVector2Array()
	for pt in unrolled:
		shifted.append(Vector2(pt.x + grid_shift, pt.y))

	var box1 := PackedVector2Array([Vector2(0.001, -100), Vector2(180, -100), Vector2(180, 100), Vector2(0.001, 100)])
	var box2 := PackedVector2Array([Vector2(180, -100), Vector2(359.999, -100), Vector2(359.999, 100), Vector2(180, 100)])
	var results: Array = []
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box1):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	for p: PackedVector2Array in Geometry2D.intersect_polygons(shifted, box2):
		if p.size() >= 3:
			results.append(_normalize_lon(p, grid_shift))
	return results

func _normalize_lon(poly: PackedVector2Array, grid_shift: float) -> PackedVector2Array:
	var mapped := PackedVector2Array()
	var sum_x := 0.0
	for pt in poly:
		var mx := pt.x - grid_shift
		mapped.append(Vector2(mx, pt.y))
		sum_x += mx
	var avg_x := sum_x / maxf(1.0, float(mapped.size()))
	var shift := 0.0
	if avg_x < -180.0:
		shift = 360.0
	elif avg_x > 180.0:
		shift = -360.0
	if shift == 0.0:
		return mapped
	var out := PackedVector2Array()
	for pt in mapped:
		out.append(Vector2(pt.x + shift, pt.y))
	return out

func _simplify_geo_poly(poly: PackedVector2Array, epsilon: float) -> PackedVector2Array:
	if poly.size() <= 8:
		return poly
	var simp := _rdp(poly, epsilon)
	if simp.size() >= 3 and not Geometry2D.triangulate_polygon(simp).is_empty():
		return simp
	return poly

func _rdp(points: PackedVector2Array, epsilon: float) -> PackedVector2Array:
	if points.size() < 3:
		return points
	var dmax := 0.0
	var index := 0
	var end := points.size() - 1
	var p1 := points[0]
	var p2 := points[end]
	var line_vec := p2 - p1
	var line_len := line_vec.length()
	for i in range(1, end):
		var p := points[i]
		var d := p1.distance_to(p) if line_len <= 0.00001 else absf(line_vec.x * (p1.y - p.y) - (p1.x - p.x) * line_vec.y) / line_len
		if d > dmax:
			index = i
			dmax = d
	if dmax > epsilon:
		var r1 := _rdp(points.slice(0, index + 1), epsilon)
		var r2 := _rdp(points.slice(index), epsilon)
		var out := PackedVector2Array()
		out.append_array(r1.slice(0, r1.size() - 1))
		out.append_array(r2)
		return out
	return PackedVector2Array([p1, p2])

func _cardinal_label(delta: Vector2) -> String:
	if delta.length() < 0.8:
		return "Central"
	var angle := rad_to_deg(atan2(delta.y, delta.x))
	if angle >= -22.5 and angle < 22.5:
		return "East"
	elif angle >= 22.5 and angle < 67.5:
		return "Northeast"
	elif angle >= 67.5 and angle < 112.5:
		return "North"
	elif angle >= 112.5 and angle < 157.5:
		return "Northwest"
	elif angle >= 157.5 or angle < -157.5:
		return "West"
	elif angle >= -157.5 and angle < -112.5:
		return "Southwest"
	elif angle >= -112.5 and angle < -67.5:
		return "South"
	else:
		return "Southeast"

func _compute_items_center(items: Array) -> Vector2:
	var sum := Vector2.ZERO
	var total_a := 0.0
	for r: Dictionary in items:
		sum += r["center_deg"] * r["true_area"]
		total_a += r["true_area"]
	return sum / maxf(0.001, total_a)

func _scale_poly(poly: PackedVector2Array, factor: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in range(poly.size()):
		out[i] = poly[i] * factor
	return out

func _dedupe_scaled(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for pt in poly:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(pt) > 0.01:
			out.append(pt)
	if out.size() >= 2 and out[0].distance_squared_to(out[out.size() - 1]) <= 0.01:
		out.remove_at(out.size() - 1)
	return out

func _scaled_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i in range(n):
		var p1 := poly[i]
		var p2 := poly[(i + 1) % n]
		s += p1.x * p2.y - p2.x * p1.y
	return absf(s) * 0.5

func _compute_multi_bbox(polys: Array) -> Rect2:
	var min_pt := Vector2(1e12, 1e12)
	var max_pt := Vector2(-1e12, -1e12)
	for poly: PackedVector2Array in polys:
		for pt in poly:
			if pt.x < min_pt.x: min_pt.x = pt.x
			if pt.x > max_pt.x: max_pt.x = pt.x
			if pt.y < min_pt.y: min_pt.y = pt.y
			if pt.y > max_pt.y: max_pt.y = pt.y
	return Rect2(min_pt, max_pt - min_pt)

func _poly_centroid(poly: PackedVector2Array) -> Vector2:
	var sum := Vector2.ZERO
	for pt in poly:
		sum += pt
	return sum / maxf(1.0, float(poly.size()))

func _poly_to_json_array(poly: PackedVector2Array) -> Array:
	var arr: Array = []
	for pt in poly:
		arr.append([snappedf(pt.x, 0.00001), snappedf(pt.y, 0.00001)])
	return arr

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		return {}
	return json.get_data()

func _save_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
