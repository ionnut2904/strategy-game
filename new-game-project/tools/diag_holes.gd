extends SceneTree
## Diagnostic: find map-render holes by comparing triangulation coverage.
## For every country polygon in GameState.countries it measures:
##   - shoelace area in lon/lat space (ground truth planar area)
##   - coverage of Geometry2D.triangulate_polygon in lon/lat space  (3D globe path)
##   - coverage of the 2D-plan path: Mercator convert -> triangulate -> back-map triangles
##   - raw vertex collisions under the globe's 1e-4 deg shared-vertex quantization
## Run: godot --path new-game-project -s res://tools/diag_holes.gd
## Output: E:/Projects/idk-demo/diag_holes.txt

const WORLD_SCALE := 100.0
const MERC_MAX_LAT := 85.05112878

var _out_lines: PackedStringArray = PackedStringArray()
var _done := false

func _log(s: String) -> void:
	_out_lines.append(s)

static func shoelace(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i in range(n):
		var p1 := poly[i]
		var p2 := poly[(i + 1) % n]
		s += p1.x * p2.y - p2.x * p1.y
	return absf(s) * 0.5

static func tri_area(a: Vector2, b: Vector2, c: Vector2) -> float:
	return absf((b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)) * 0.5

static func latlon_to_merc(pt: Vector2) -> Vector2:
	var clamped_lat := clampf(pt.y, -MERC_MAX_LAT, MERC_MAX_LAT)
	var lat_rad := deg_to_rad(clamped_lat)
	var merc_y := rad_to_deg(log(tan(PI * 0.25 + lat_rad * 0.5)))
	return Vector2(pt.x * WORLD_SCALE, -merc_y * WORLD_SCALE)

static func merc_to_latlon(pt: Vector2) -> Vector2:
	var lon := pt.x / WORLD_SCALE
	var merc_y_rad := deg_to_rad(-pt.y / WORLD_SCALE)
	var lat := rad_to_deg(2.0 * atan(exp(merc_y_rad)) - PI * 0.5)
	return Vector2(lon, clampf(lat, -90.0, 90.0))

static func triangulated_area_deg(poly: PackedVector2Array) -> Dictionary:
	## Runs the 3D-globe path: earcut in lon/lat space. Returns {area, tris, empty}.
	var tris := Geometry2D.triangulate_polygon(poly)
	if tris.is_empty():
		return {"area": 0.0, "tris": 0, "empty": true}
	var area := 0.0
	for i in range(0, tris.size(), 3):
		var a := poly[tris[i]]
		var b := poly[tris[i + 1]]
		var c := poly[tris[i + 2]]
		area += tri_area(a, b, c)
	return {"area": area, "tris": tris.size() / 3, "empty": false}

static func mercator_path_area_deg(poly: PackedVector2Array) -> float:
	## Runs the 2D-plan path: Mercator convert (with its dedupe), earcut, back-map, area in deg^2.
	var merc := PackedVector2Array()
	var last := Vector2(1e12, 1e12)
	var has_last := false
	for pt in poly:
		var m := latlon_to_merc(pt)
		if has_last and last.distance_squared_to(m) <= 0.0001:
			continue
		merc.append(m)
		last = m
		has_last = true
	if merc.size() >= 2 and merc[0].distance_squared_to(merc[merc.size() - 1]) <= 0.0001:
		merc.remove_at(merc.size() - 1)
	if merc.size() < 3:
		return 0.0
	var tris := Geometry2D.triangulate_polygon(merc)
	if tris.is_empty():
		return -1.0 # fallback offset path in-game; report as failure
	var area := 0.0
	for i in range(0, tris.size(), 3):
		var a := merc_to_latlon(merc[tris[i]])
		var b := merc_to_latlon(merc[tris[i + 1]])
		var c := merc_to_latlon(merc[tris[i + 2]])
		area += tri_area(a, b, c)
	return area

static func count_vertex_collisions(poly: PackedVector2Array) -> int:
	## Globe shared-vertex dedupe quantizes to 1e-4 deg; count duplicate keys.
	var seen := {}
	var dup := 0
	for pt in poly:
		var key := Vector2i(roundi(pt.x * 10000.0), roundi(pt.y * 10000.0))
		if seen.has(key):
			dup += 1
		else:
			seen[key] = true
	return dup

static func bbox_of(poly: PackedVector2Array) -> String:
	var minx := 999.0; var maxx := -999.0; var miny := 999.0; var maxy := -999.0
	for pt in poly:
		if pt.x < minx: minx = pt.x
		if pt.x > maxx: maxx = pt.x
		if pt.y < miny: miny = pt.y
		if pt.y > maxy: maxy = pt.y
	return "[lon %.1f..%.1f lat %.1f..%.1f]" % [minx, maxx, miny, maxy]

func _process(_delta: float) -> bool:
	if _done:
		return false
	var gs: Node = root.get_node_or_null("GameState")
	if gs == null:
		return false
	var countries: Dictionary = gs.get("countries")
	if countries.is_empty():
		return false
	_done = true
	var worst: Array = [] # dicts for sorting
	var total_missing_ll := 0.0
	var total_missing_merc := 0.0
	var codes_with_ll_holes := 0
	var codes_with_merc_holes := 0

	for code: String in countries.keys():
		var polys: Array = countries[code]["polygons"]
		var c_missing_ll := 0.0
		var c_missing_merc := 0.0
		var c_empty := 0
		var c_collisions := 0
		for pi in range(polys.size()):
			var poly: PackedVector2Array = polys[pi]
			if poly.size() < 3:
				continue
			var a_poly := shoelace(poly)
			if a_poly < 1e-9:
				continue
			var ll: Dictionary = triangulated_area_deg(poly)
			var cov_ll: float = float(ll["area"]) / a_poly
			var merc_area: float = mercator_path_area_deg(poly)
			var merc_cov: float = merc_area / a_poly
			var missing_ll := maxf(0.0, a_poly - ll["area"])
			var missing_merc := maxf(0.0, a_poly - merc_area)
			c_missing_ll += missing_ll
			c_missing_merc += missing_merc
			if ll["empty"]:
				c_empty += 1
			c_collisions += count_vertex_collisions(poly)
			# Report any polygon losing >0.5% area in either path, or with empty triangulation
			if cov_ll < 0.995 or (merc_cov >= 0.0 and merc_cov < 0.995) or ll["empty"]:
				worst.append({
					"code": code, "idx": pi, "pts": poly.size(),
					"area": a_poly, "cov_ll": cov_ll, "cov_merc": merc_cov,
					"empty": ll["empty"], "bbox": bbox_of(poly),
				})
		if c_missing_ll > 0.05:
			codes_with_ll_holes += 1
		if c_missing_merc > 0.05:
			codes_with_merc_holes += 1
		if c_missing_ll > 0.5 or c_missing_merc > 0.5 or c_empty > 0 or c_collisions > 0:
			_log("%s: missing_ll=%.3f deg^2  missing_merc=%.3f deg^2  empty_tris=%d  vertex_collisions=%d" % [code, c_missing_ll, c_missing_merc, c_empty, c_collisions])

	_log("")
	_log("=== Per-country totals ===")
	_log("Countries with lon/lat-path missing area > 0.05 deg^2: %d" % codes_with_ll_holes)
	_log("Countries with mercator-path missing area > 0.05 deg^2: %d" % codes_with_merc_holes)
	_log("")
	_log("=== Worst polygons (sorted by lon/lat missing area) ===")
	worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["area"] * (1.0 - minf(a["cov_ll"], 1.0)) > b["area"] * (1.0 - minf(b["cov_ll"], 1.0))
	)
	for i in range(mini(40, worst.size())):
		var w: Dictionary = worst[i]
		_log("#%d %s poly#%d pts=%d area=%.2f cov_lonlat=%.4f cov_merc=%.4f empty=%s %s" % [
			i, w["code"], w["idx"], w["pts"], w["area"], w["cov_ll"], w["cov_merc"], w["empty"], w["bbox"]])

	# RUS focus detail
	_log("")
	_log("=== RUS per-polygon detail ===")
	var rus_polys: Array = countries["RUS"]["polygons"]
	for pi in range(rus_polys.size()):
		var poly: PackedVector2Array = rus_polys[pi]
		if poly.size() < 3:
			continue
		var a_poly := shoelace(poly)
		var ll: Dictionary = triangulated_area_deg(poly)
		var merc_area: float = mercator_path_area_deg(poly)
		var cov_ll: float = float(ll["area"]) / a_poly if a_poly > 1e-9 else 1.0
		var cov_merc: float = merc_area / a_poly if a_poly > 1e-9 else 1.0
		if cov_ll < 0.999 or cov_merc < 0.999 or ll["empty"]:
			_log("RUS poly#%d pts=%d area=%.3f cov_lonlat=%.4f cov_merc=%.4f empty=%s %s" % [
				pi, poly.size(), a_poly, cov_ll, cov_merc, ll["empty"], bbox_of(poly)])

	var f := FileAccess.open("E:/Projects/idk-demo/diag_holes.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_out_lines))
		f.close()
	print("DIAG_DONE lines=", _out_lines.size())
	quit(0)
	return false