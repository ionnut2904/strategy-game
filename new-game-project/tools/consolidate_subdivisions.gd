extends SceneTree

# Offline preprocessing tool: consolidates tiny adjacent subnational regions
# within each parent country in assets/world_regions_subnational.json using
# Clipper-backed Geometry2D polygon unions so internal borders dissolve cleanly.

const INPUT_PATH := "res://assets/world_regions_subnational.json"
const OUTPUT_PATH := "res://assets/world_regions_subnational.json"

# Target minimum spherical-corrected area (deg^2 * cos(lat)) for a region.
# Regions smaller than this are merged into their best adjacent neighbor.
const MIN_TRUE_AREA := 1.8
# Maximum true area allowed for a merged result when merging two adjacent regions,
# unless no smaller neighbor exists (prevents giant regions swallowing everything).
const SOFT_MAX_MERGED_AREA := 18.0
# Gap bridge epsilon in scaled coordinates (CLIP_SCALE = 1000 -> 10.0 = 0.01 deg)
const CLIP_SCALE := 1000.0
const BRIDGE_EPS := 8.0
# Distance threshold (deg) for grouping tiny non-touching islands into a nearby region
const ISLAND_GROUP_DIST := 1.5
const TINY_ISLAND_AREA := 0.35

func _init() -> void:
	var raw := _load_json(INPUT_PATH)
	if raw.is_empty():
		printerr("Failed to load ", INPUT_PATH)
		quit(1)
		return

	print("Loaded ", raw.size(), " raw subnational regions.")

	# Group regions by parent_country
	var by_parent: Dictionary = {}
	for code in raw.keys():
		var r: Dictionary = raw[code]
		var parent: String = r.get("parent_country", "")
		if parent == "":
			continue
		if not by_parent.has(parent):
			by_parent[parent] = []
		var polys: Array = []
		for poly_arr in r.get("polygons", []):
			var pv := PackedVector2Array()
			for pt in poly_arr:
				pv.append(Vector2(float(pt[0]), float(pt[1])))
			if pv.size() >= 3:
				polys.append(pv)
		if polys.is_empty():
			continue
		var center := Vector2(float(r["center_2d"][0]), float(r["center_2d"][1]))
		var area := _compute_true_area(polys, center.y)
		var bbox := _compute_bbox(polys)
		by_parent[parent].append({
			"id": code,
			"name": r.get("name", code),
			"parent_country": parent,
			"polygons": polys,
			"center": center,
			"true_area": area,
			"bbox": bbox,
			"merged_count": 1
		})

	var consolidated: Dictionary = {}
	var total_out := 0

	for parent in by_parent.keys():
		var group: Array = by_parent[parent]
		group = _consolidate_country_regions(parent, group)
		for item in group:
			var out_polys: Array = []
			for pv in item["polygons"]:
				var arr: Array = []
				for pt in pv:
					arr.append([snappedf(pt.x, 0.00001), snappedf(pt.y, 0.00001)])
				if arr.size() >= 3:
					out_polys.append(arr)
			if out_polys.is_empty():
				continue
			var c := _compute_centroid(item["polygons"])
			consolidated[item["id"]] = {
				"id": item["id"],
				"name": item["name"],
				"parent_country": parent,
				"center_2d": [snappedf(c.x, 0.00001), snappedf(c.y, 0.00001)],
				"polygons": out_polys
			}
			total_out += 1

	print("Consolidated ", raw.size(), " -> ", total_out, " regions.")
	_save_json(OUTPUT_PATH, consolidated)
	print("Saved consolidated regions to ", OUTPUT_PATH)
	quit(0)

func _consolidate_country_regions(_parent: String, group: Array) -> Array:
	if group.size() <= 1:
		return group

	# Phase 1: Iteratively merge smallest region (< MIN_TRUE_AREA) into an adjacent touching neighbor
	var unmergeable := {}
	var safety := 0
	while group.size() > 1 and safety < 500:
		safety += 1
		var smallest_idx := -1
		var smallest_area := MIN_TRUE_AREA
		for i in range(group.size()):
			if unmergeable.has(group[i]["id"]):
				continue
			var a: float = group[i]["true_area"]
			if a < smallest_area:
				smallest_area = a
				smallest_idx = i
		if smallest_idx == -1:
			break

		var src: Dictionary = group[smallest_idx]
		var best_idx := -1
		var best_score := 1e18
		for j in range(group.size()):
			if j == smallest_idx:
				continue
			var cand: Dictionary = group[j]
			if not src["bbox"].grow(0.05).intersects(cand["bbox"].grow(0.05)):
				continue
			if not _polygons_touch(src["polygons"], cand["polygons"]):
				continue
			var score: float = cand["true_area"]
			if src["true_area"] + cand["true_area"] > SOFT_MAX_MERGED_AREA:
				score += 1000.0
			if score < best_score:
				best_score = score
				best_idx = j

		if best_idx == -1:
			unmergeable[src["id"]] = true
			continue

		var dst: Dictionary = group[best_idx]
		var merged_polys := _union_polygon_lists(dst["polygons"], src["polygons"])
		_apply_merge(dst, src, merged_polys)
		group.remove_at(smallest_idx)

	# Phase 2: Group remaining tiny non-touching islands (< TINY_ISLAND_AREA) with nearest region in same country
	var i := group.size() - 1
	while i >= 0 and group.size() > 1:
		var item: Dictionary = group[i]
		if item["true_area"] < TINY_ISLAND_AREA:
			var best_j := -1
			var best_dist := ISLAND_GROUP_DIST
			for j in range(group.size()):
				if j == i:
					continue
				var d: float = item["center"].distance_to(group[j]["center"])
				if d < best_dist:
					best_dist = d
					best_j = j
			if best_j != -1:
				var dst: Dictionary = group[best_j]
				var combined: Array = dst["polygons"].duplicate()
				combined.append_array(item["polygons"])
				_apply_merge(dst, item, combined)
				group.remove_at(i)
		i -= 1

	return group

func _apply_merge(dst: Dictionary, src: Dictionary, new_polys: Array) -> void:
	# Keep the larger region's ID/name as primary, or generalize name if many merged
	if src["true_area"] > dst["true_area"]:
		dst["id"] = src["id"]
		dst["name"] = src["name"]
	dst["polygons"] = new_polys
	dst["center"] = _compute_centroid(new_polys)
	dst["true_area"] = _compute_true_area(new_polys, dst["center"].y)
	dst["bbox"] = _compute_bbox(new_polys)
	dst["merged_count"] += src["merged_count"]

func _polygons_touch(polys_a: Array, polys_b: Array) -> bool:
	for pa in polys_a:
		var spa := _scale_poly(pa, CLIP_SCALE)
		var inf_a := Geometry2D.offset_polygon(spa, BRIDGE_EPS * 2.0)
		for pb in polys_b:
			var spb := _scale_poly(pb, CLIP_SCALE)
			for ia in inf_a:
				if not Geometry2D.intersect_polygons(ia, spb).is_empty():
					return true
	return false

func _union_polygon_lists(polys_a: Array, polys_b: Array) -> Array:
	var all_scaled: Array = []
	for p in polys_a:
		var sp := _scale_poly(p, CLIP_SCALE)
		for inf in Geometry2D.offset_polygon(sp, BRIDGE_EPS):
			if inf.size() >= 3:
				all_scaled.append(inf)
	for p in polys_b:
		var sp := _scale_poly(p, CLIP_SCALE)
		for inf in Geometry2D.offset_polygon(sp, BRIDGE_EPS):
			if inf.size() >= 3:
				all_scaled.append(inf)

	# Iterative pairwise merge
	var merged: Array = []
	for poly in all_scaled:
		var current: PackedVector2Array = poly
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

	# Deflate back
	var result: Array = []
	for m in merged:
		var shrunk := Geometry2D.offset_polygon(m, -BRIDGE_EPS)
		for s in shrunk:
			if s.size() >= 3:
				result.append(_scale_poly(s, 1.0 / CLIP_SCALE))

	if result.is_empty():
		var fallback: Array = polys_a.duplicate()
		fallback.append_array(polys_b)
		return fallback
	return result

func _scale_poly(poly: PackedVector2Array, factor: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in range(poly.size()):
		out[i] = poly[i] * factor
	return out

func _compute_true_area(polys: Array, lat_deg: float) -> float:
	var cos_lat := maxf(0.15, cos(deg_to_rad(lat_deg)))
	var deg_area := 0.0
	for poly: PackedVector2Array in polys:
		var s := 0.0
		var n := poly.size()
		for i in range(n):
			var p1: Vector2 = poly[i]
			var p2: Vector2 = poly[(i + 1) % n]
			s += p1.x * p2.y - p2.x * p1.y
		deg_area += absf(s) * 0.5
	return deg_area * cos_lat

func _compute_bbox(polys: Array) -> Rect2:
	var min_pt := Vector2(1e9, 1e9)
	var max_pt := Vector2(-1e9, -1e9)
	for poly: PackedVector2Array in polys:
		for pt in poly:
			if pt.x < min_pt.x: min_pt.x = pt.x
			if pt.x > max_pt.x: max_pt.x = pt.x
			if pt.y < min_pt.y: min_pt.y = pt.y
			if pt.y > max_pt.y: max_pt.y = pt.y
	return Rect2(min_pt, max_pt - min_pt)

func _compute_centroid(polys: Array) -> Vector2:
	if polys.is_empty():
		return Vector2.ZERO
	var max_poly: PackedVector2Array = polys[0]
	for p: PackedVector2Array in polys:
		if p.size() > max_poly.size():
			max_poly = p
	var sum := Vector2.ZERO
	for pt in max_poly:
		sum += pt
	return sum / maxf(1.0, float(max_poly.size()))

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
