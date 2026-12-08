extends SceneTree

## diag_ne_admin1_keyhole.gd — D16 Leg 2a keyhole triangulation probe (READ-ONLY).
##
## Verifies the provisional Natural Earth admin-1 dataset with the adopted
## keyhole hole policy:
##   - every ring triangulates directly in lon/lat space (the 3D globe path);
##   - triangulated area matches shoelace area (the slit adds no area and the
##     enclave is not filled);
##   - the 2D-plan pixel path (to_pixel -> clean_pixel_polygon 0.2 px ->
##     simplify_polyline 0.15 px) still triangulates and preserves keyholed
##     enclaves where they are above sub-pixel size;
##   - every keyholed enclave test point from the parser sidecar is OUTSIDE the
##     host ring, while sub-pixel dropped holes remain INSIDE (the documented
##     fallback: the host fill covers them);
##   - each recorded bridge slit vertex pair is present in the ring.
##
## Inputs:
##   --regions=<res:// or absolute path>  (default provisional keyhole output)
##   --holes=<res:// or absolute path>    (parser --hole-report sidecar)
##   --label=<text>                       (printed in the summary)
## Args go after `--` on the Godot command line.  No writes, no autoloads.
##
## Run from repo root:
##   $g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
##   & $g --headless --log-file d16_leg2a_keyhole_probe.log --path new-game-project -s res://tools/diag_ne_admin1_keyhole.gd
##   & $g --headless --log-file d16_leg2a_keyhole_all_probe.log --path new-game-project -s res://tools/diag_ne_admin1_keyhole.gd -- --regions=res://assets/data_sources/provisional/_scratch_keyhole_all.json --holes=res://assets/data_sources/provisional/_scratch_keyhole_all_report.json --label=keyhole-all

const DEFAULT_REGIONS := "res://assets/data_sources/provisional/ne_admin1_regions.json"
const DEFAULT_HOLES := "res://assets/data_sources/provisional/ne_admin1_keyhole_report.json"

# 2D-plan pixel path constants (mirror scenes/map_2d.gd).
const MAP_WIDTH := 8192.0
const MAP_HEIGHT := 4096.0
const SCALE_X := MAP_WIDTH / 360.0
const SCALE_Y := MAP_HEIGHT / 180.0
const CLEAN_PIXEL_EPS := 0.2
const SIMPLIFY_PIXEL_EPS := 0.15
const CLEAN_GEO_EPS := 0.001

# Probe tolerances / caps (no magic numbers at call sites).
const COVERAGE_MIN := 0.995
const AREA_EPS := 1e-9
const FAILURE_PRINT_CAP := 40

var _failures: Array[String] = []
var _pixel_failures: Array[String] = []
var _low_coverage: Array[String] = []
var _lines := PackedStringArray()


func _init() -> void:
	var regions_path := _arg("regions", DEFAULT_REGIONS)
	var holes_path := _arg("holes", DEFAULT_HOLES)
	var label := _arg("label", "keyhole")
	var out_path := _arg("out", "")

	var regions = _load_json(regions_path)
	if typeof(regions) != TYPE_DICTIONARY or (regions as Dictionary).is_empty():
		printerr("PROBE|FATAL|cannot load regions: ", regions_path)
		quit(1)
		return
	var hole_data = _load_json(holes_path)
	var hole_regions: Dictionary = {}
	if typeof(hole_data) == TYPE_DICTIONARY:
		hole_regions = hole_data.get("regions", {})
	_log("PROBE|START|label=%s|regions_json=%s|holes_json=%s" % [label, regions_path, holes_path])
	_log("PROBE|SIDECAR|regions=%d|hole_mode=%s" % [hole_regions.size(), hole_data.get("hole_mode", "?") if typeof(hole_data) == TYPE_DICTIONARY else "ABSENT"])

	var codes: Array = regions.keys()
	codes.sort()
	var ring_total := 0
	var tri_ok := 0
	var tri_fail := 0
	var low_cov := 0
	var worst_cov := 1.0
	var pixel_probed := 0
	var pixel_empty := 0
	var pixel_low_cov := 0
	var pixel_skipped_subpixel := 0
	var pixel_skipped_meridian := 0
	var max_ring_points := 0

	for code: String in codes:
		var rings: Array = regions[code].get("polygons", [])
		for ring_index: int in rings.size():
			var ring := _to_packed(rings[ring_index])
			if ring.size() < 3:
				continue
			ring_total += 1
			max_ring_points = maxi(max_ring_points, ring.size())
			var area := _shoelace(ring)
			if area <= AREA_EPS:
				tri_fail += 1
				_record(_failures, "%s|ring%d|degenerate_area=%.12f" % [code, ring_index, area])
				continue
			var tris := Geometry2D.triangulate_polygon(ring)
			if tris.is_empty():
				tri_fail += 1
				_record(_failures, "%s|ring%d|pts=%d|area=%.6f|EMPTY" % [code, ring_index, ring.size(), area])
			else:
				tri_ok += 1
				var tri_area := _tri_area(ring, tris)
				var cov := tri_area / area
				worst_cov = minf(worst_cov, cov)
				if cov < COVERAGE_MIN:
					low_cov += 1
					_record(_low_coverage, "%s|ring%d|pts=%d|area=%.6f|coverage=%.6f" % [code, ring_index, ring.size(), area, cov])
			# 2D-plan pixel path.  The game first splits meridian-spanning rings and
			# skips polygons under 0.5 px; mirror the latter and account for the former
			# so this probe does not report artefacts as failures.
			if _lon_span(ring) > 180.0:
				pixel_skipped_meridian += 1
				continue
			var pixel_ring := _pixel_polygon(ring)
			if pixel_ring.size() < 3 or _bounds_size(pixel_ring) < 0.5:
				pixel_skipped_subpixel += 1
				continue
			pixel_probed += 1
			var pixel_area := _shoelace(pixel_ring)
			var pixel_tris := Geometry2D.triangulate_polygon(pixel_ring)
			if pixel_tris.is_empty() or pixel_area <= AREA_EPS:
				pixel_empty += 1
				_record(_pixel_failures, "%s|ring%d|pts=%d|pixel_pts=%d|EMPTY" % [code, ring_index, ring.size(), pixel_ring.size()])
			elif _tri_area(pixel_ring, pixel_tris) / pixel_area < COVERAGE_MIN:
				pixel_low_cov += 1
				_record(_pixel_failures, "%s|ring%d|coverage=%.6f" % [code, ring_index, _tri_area(pixel_ring, pixel_tris) / pixel_area])

	_log("PROBE|RINGS|total=%d|tri_ok=%d|tri_fail=%d|low_coverage=%d|worst_coverage=%.6f|max_points=%d" % [ring_total, tri_ok, tri_fail, low_cov, worst_cov, max_ring_points])
	_log("PROBE|PIXEL|probed=%d|empty_or_failed=%d|low_coverage=%d|skipped_sub_pixel=%d|skipped_meridian=%d" % [pixel_probed, pixel_empty, pixel_low_cov, pixel_skipped_subpixel, pixel_skipped_meridian])
	_print_records("PROBE|TRI_FAILURE", _failures)
	_print_records("PROBE|LOW_COVERAGE", _low_coverage)
	_print_records("PROBE|PIXEL_FAILURE", _pixel_failures)

	# ---------------------------------------------------------------- hole evidence
	var holes_keyholed := 0
	var holes_subpixel := 0
	var keyholed_excluded_ll := 0
	var keyholed_excluded_px := 0
	var subpixel_filled_ll := 0
	var keyhole_violations: Array[String] = []
	var subpixel_pixel_filled := 0
	var slits_verified := 0
	var keyhole_regions := 0
	var keyhole_ring_failures := 0
	for code: String in hole_regions.keys():
		if not regions.has(code):
			continue
		var ring_list: Array = regions[code].get("polygons", [])
		var entries: Array = hole_regions[code]
		var holes_here := 0
		var ring_fail_here := 0
		var min_cov_here := 1.0
		for entry: Dictionary in entries:
			var ring_index: int = int(entry.get("polygon", 0))
			var ring := _to_packed(ring_list[ring_index]) if ring_index < ring_list.size() else PackedVector2Array()
			var pixel_ring := _pixel_polygon(ring) if ring.size() >= 3 else PackedVector2Array()
			for hole: Dictionary in entry.get("holes", []):
				holes_here += 1
				var test_point = hole.get("test_point")
				var action: String = str(hole.get("action", ""))
				if action == "keyholed":
					holes_keyholed += 1
					if test_point != null:
						var pt := Vector2(float(test_point[0]), float(test_point[1]))
						var inside_ll := Geometry2D.is_point_in_polygon(pt, ring)
						var inside_px := pixel_ring.size() >= 3 and Geometry2D.is_point_in_polygon(_to_pixel(pt), pixel_ring)
						if inside_ll:
							_record(keyhole_violations, "%s|ring%d|HOLE_POINT_INSIDE_LL|area=%.6f" % [code, ring_index, float(hole.get("area", 0.0))])
						else:
							keyholed_excluded_ll += 1
						if inside_px:
							_record(keyhole_violations, "%s|ring%d|HOLE_POINT_INSIDE_PIXEL|area=%.6f" % [code, ring_index, float(hole.get("area", 0.0))])
						else:
							keyholed_excluded_px += 1
					var slit = hole.get("slit")
					if slit != null and slit.size() == 2:
						var pin := Vector2(float(slit[0][0]), float(slit[0][1]))
						var target := Vector2(float(slit[1][0]), float(slit[1][1]))
						if _ring_has_point(ring, pin) and _ring_has_point(ring, target):
							slits_verified += 1
						else:
							_record(keyhole_violations, "%s|ring%d|SLIT_VERTEX_MISSING" % [code, ring_index])
				elif action == "subpixel_drop":
					holes_subpixel += 1
					if test_point != null:
						var sub_pt := Vector2(float(test_point[0]), float(test_point[1]))
						if Geometry2D.is_point_in_polygon(sub_pt, ring):
							subpixel_filled_ll += 1
						if pixel_ring.size() >= 3 and Geometry2D.is_point_in_polygon(_to_pixel(sub_pt), pixel_ring):
							subpixel_pixel_filled += 1
			# ring-level triangulation for this keyholed host
			if ring.size() >= 3:
				var area := _shoelace(ring)
				var tris := Geometry2D.triangulate_polygon(ring)
				if tris.is_empty() or area <= AREA_EPS:
					ring_fail_here += 1
					keyhole_ring_failures += 1
				else:
					min_cov_here = minf(min_cov_here, _tri_area(ring, tris) / area)
		if holes_here > 0:
			keyhole_regions += 1
			_log("PROBE|KEYHOLE_REGION|%s|holes=%d|ring_points=%d|tri_fail=%d|min_coverage=%.6f" % [code, holes_here,
				_to_packed(ring_list[int(entries[0].get("polygon", 0))]).size() if ring_list.size() > 0 else 0,
				ring_fail_here, min_cov_here])

	_log("PROBE|HOLES|features=%d|keyholed=%d|excluded_ll=%d|excluded_pixel=%d|subpixel=%d|subpixel_filled_ll=%d|subpixel_filled_pixel=%d|slits_verified=%d|keyhole_ring_tri_fail=%d" % [
		keyhole_regions, holes_keyholed, keyholed_excluded_ll, keyholed_excluded_px, holes_subpixel,
		subpixel_filled_ll, subpixel_pixel_filled, slits_verified, keyhole_ring_failures])
	_print_records("PROBE|HOLE_VIOLATION", keyhole_violations)
	_known_case("BEL-4", regions, hole_regions)
	_known_case("MOZ-4", regions, hole_regions)
	_known_case("KAZ-3", regions, hole_regions)
	_known_case("ITA-65", regions, hole_regions)
	_log("PROBE|DONE")
	if out_path != "":
		var file := FileAccess.open(out_path, FileAccess.WRITE)
		if file != null:
			file.store_string("\n".join(_lines) + "\n")
			file.close()
	quit(0)


func _arg(name: String, fallback: String) -> String:
	var prefix := "--" + name + "="
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			return argument.substr(prefix.length())
	return fallback


func _load_json(path: String):
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	return JSON.parse_string(text)


func _to_packed(raw: Array) -> PackedVector2Array:
	var packed := PackedVector2Array()
	for point in raw:
		packed.append(Vector2(float(point[0]), float(point[1])))
	return packed


func _shoelace(poly: PackedVector2Array) -> float:
	var total := 0.0
	var count := poly.size()
	for i: int in count:
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % count]
		total += a.x * b.y - b.x * a.y
	return absf(total) * 0.5


func _tri_area(poly: PackedVector2Array, tris: PackedInt32Array) -> float:
	var total := 0.0
	for i: int in range(0, tris.size(), 3):
		var a: Vector2 = poly[tris[i]]
		var b: Vector2 = poly[tris[i + 1]]
		var c: Vector2 = poly[tris[i + 2]]
		total += absf((b - a).cross(c - a)) * 0.5
	return total


func _to_pixel(point: Vector2) -> Vector2:
	return Vector2((point.x + 180.0) * SCALE_X, (90.0 - point.y) * SCALE_Y)


func _lon_span(ring: PackedVector2Array) -> float:
	var min_x := 1e12
	var max_x := -1e12
	for point: Vector2 in ring:
		min_x = minf(min_x, point.x)
		max_x = maxf(max_x, point.x)
	return max_x - min_x


func _bounds_size(ring: PackedVector2Array) -> float:
	# Mirror map_2d.gd's sub-pixel skip: it rejects when either dimension is < 0.5 px.
	var min_pt: Vector2 = ring[0]
	var max_pt: Vector2 = ring[0]
	for point: Vector2 in ring:
		min_pt.x = minf(min_pt.x, point.x)
		min_pt.y = minf(min_pt.y, point.y)
		max_pt.x = maxf(max_pt.x, point.x)
		max_pt.y = maxf(max_pt.y, point.y)
	return minf(max_pt.x - min_pt.x, max_pt.y - min_pt.y)


func _clean_geo_polygon(poly: PackedVector2Array) -> PackedVector2Array:
	var cleaned := PackedVector2Array()
	if poly.size() < 3:
		return cleaned
	cleaned.append(poly[0])
	for i: int in range(1, poly.size()):
		if poly[i].distance_to(cleaned[cleaned.size() - 1]) > CLEAN_GEO_EPS:
			cleaned.append(poly[i])
	while cleaned.size() > 2 and cleaned[cleaned.size() - 1].distance_to(cleaned[0]) < CLEAN_GEO_EPS:
		cleaned.remove_at(cleaned.size() - 1)
	return cleaned


func _clean_pixel_polygon(poly: PackedVector2Array) -> PackedVector2Array:
	# Verbatim behaviour of scenes/map_2d.gd::clean_pixel_polygon.
	var cleaned := PackedVector2Array()
	if poly.size() < 3:
		return cleaned
	cleaned.append(poly[0])
	for i: int in range(1, poly.size()):
		if poly[i].distance_to(cleaned[cleaned.size() - 1]) > CLEAN_PIXEL_EPS:
			cleaned.append(poly[i])
	while cleaned.size() > 2 and cleaned[cleaned.size() - 1].distance_to(cleaned[0]) < CLEAN_PIXEL_EPS:
		cleaned.remove_at(cleaned.size() - 1)
	if cleaned.size() < 3:
		return PackedVector2Array()
	return cleaned


func _simplify_polyline(points: PackedVector2Array, epsilon: float) -> PackedVector2Array:
	# Verbatim behaviour of scenes/map_2d.gd::simplify_polyline (RDP).
	if points.size() < 3:
		return points
	var dmax := 0.0
	var index := 0
	var end := points.size() - 1
	var p1: Vector2 = points[0]
	var p2: Vector2 = points[end]
	var line_vec := p2 - p1
	var line_len := line_vec.length()
	for i: int in range(1, end):
		var point: Vector2 = points[i]
		var distance := 0.0
		if line_len > 0.0001:
			distance = absf(line_vec.x * (p1.y - point.y) - (p1.x - point.x) * line_vec.y) / line_len
		else:
			distance = p1.distance_to(point)
		if distance > dmax:
			index = i
			dmax = distance
	if dmax > epsilon:
		var results1 := _simplify_polyline(points.slice(0, index + 1), epsilon)
		var results2 := _simplify_polyline(points.slice(index), epsilon)
		var final_points := PackedVector2Array()
		final_points.append_array(results1.slice(0, results1.size() - 1))
		final_points.append_array(results2)
		return final_points
	return PackedVector2Array([p1, p2])


func _pixel_polygon(ring: PackedVector2Array) -> PackedVector2Array:
	# Mirrors scenes/map_2d.gd's subnational pixel path except for
	# split_polygon_at_meridian: no keyholed ring spans the antimeridian (only the
	# ATA polar ring does, and it has no holes).
	var geo := _clean_geo_polygon(ring)
	if geo.size() < 3:
		return PackedVector2Array()
	var scaled := PackedVector2Array()
	for point: Vector2 in geo:
		scaled.append(_to_pixel(point))
	scaled = _clean_pixel_polygon(scaled)
	if scaled.size() < 3:
		return PackedVector2Array()
	var simplified := _simplify_polyline(scaled, SIMPLIFY_PIXEL_EPS)
	if simplified.size() >= 3:
		return simplified
	return scaled


func _ring_has_point(ring: PackedVector2Array, point: Vector2) -> bool:
	for candidate: Vector2 in ring:
		if candidate.distance_squared_to(point) < 1e-12:
			return true
	return false


func _record(target: Array[String], line: String) -> void:
	target.append(line)


func _log(line: String) -> void:
	print(line)
	_lines.append(line)


func _print_records(prefix: String, records: Array[String]) -> void:
	var shown := mini(records.size(), FAILURE_PRINT_CAP)
	for i: int in shown:
		_log(prefix + "|" + records[i])
	if records.size() > shown:
		_log(prefix + "|... %d more" % (records.size() - shown))


func _known_case(code: String, regions: Dictionary, hole_regions: Dictionary) -> void:
	if not regions.has(code):
		return
	var rings: Array = regions[code].get("polygons", [])
	var holes := 0
	var slits := 0
	if hole_regions.has(code):
		for entry: Dictionary in hole_regions[code]:
			for hole: Dictionary in entry.get("holes", []):
				holes += 1
				if hole.get("slit") != null:
					slits += 1
	var ring := _to_packed(rings[0])
	var area := _shoelace(ring)
	var tris := Geometry2D.triangulate_polygon(ring)
	var coverage := (_tri_area(ring, tris) / area) if (not tris.is_empty() and area > AREA_EPS) else 0.0
	_log("PROBE|KNOWN_CASE|%s|holes=%d|slits=%d|ring_points=%d|tri_ok=%s|coverage=%.6f" % [code, holes, slits,
		ring.size(), str(not tris.is_empty()), coverage])
