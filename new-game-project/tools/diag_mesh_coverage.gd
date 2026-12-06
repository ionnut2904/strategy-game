extends SceneTree
## Replicates GlobeVectorMap's exact land-emission pipeline offline:
##   split_at_meridian -> triangulate_polygon -> _emit_subdivided_tri with per-country
##   shared-vertex dedupe (1e-4 deg keys) and degenerate-skip.
## Compares emitted triangle area (lon/lat deg^2) against raw polygon shoelace area.
## Any shortfall = holes in the 3D land mesh; skipped-triangle centroids locate them.
## Run: godot --path new-game-project --headless -s res://tools/diag_mesh_coverage.gd

const MAX_TRI_EDGE_DEG: float = 4.8
const MAX_TRI_SUBDIV_DEPTH: int = 3

var _lines: PackedStringArray = PackedStringArray()
var _done := false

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

## Emission state for one country (mirrors globe_vector_map.gd)
class EmitState:
	var vmap := {} # Vector2i -> {lon, lat}
	var tris: Array = [] # Array of [Vector2 a, Vector2 b, Vector2 c] actually emitted
	var skipped := 0
	var skipped_pts: Array = [] # centroids of skipped degenerate tris

	func key(pt: Vector2) -> Vector2i:
		return Vector2i(roundi(pt.x * 10000.0), roundi(pt.y * 10000.0))

	func vertex(pt: Vector2) -> int:
		var k := key(pt)
		if vmap.has(k):
			return vmap[k]["idx"]
		var idx := vmap.size()
		vmap[k] = {"idx": idx, "pt": pt}
		return idx

func emit_tri(a: Vector2, b: Vector2, c: Vector2, depth: int, st: EmitState) -> void:
	if depth < MAX_TRI_SUBDIV_DEPTH:
		var s_ab := maxf(absf(b.x - a.x), absf(b.y - a.y)) > MAX_TRI_EDGE_DEG
		var s_bc := maxf(absf(c.x - b.x), absf(c.y - b.y)) > MAX_TRI_EDGE_DEG
		var s_ca := maxf(absf(a.x - c.x), absf(a.y - c.y)) > MAX_TRI_EDGE_DEG
		var count := int(s_ab) + int(s_bc) + int(s_ca)
		if count == 3:
			var mab := (a + b) * 0.5
			var mbc := (b + c) * 0.5
			var mca := (c + a) * 0.5
			emit_tri(a, mab, mca, depth + 1, st)
			emit_tri(mab, b, mbc, depth + 1, st)
			emit_tri(mca, mbc, c, depth + 1, st)
			emit_tri(mab, mbc, mca, depth + 1, st)
			return
		elif count == 2:
			var p0 := a; var p1 := b; var p2 := c
			if not s_ca:
				p0 = b; p1 = c; p2 = a
			elif not s_ab:
				p0 = c; p1 = a; p2 = b
			var m01 := (p0 + p1) * 0.5
			var m20 := (p2 + p0) * 0.5
			emit_tri(p0, m01, m20, depth + 1, st)
			if m01.distance_squared_to(p2) <= m20.distance_squared_to(p1):
				emit_tri(m01, p1, p2, depth + 1, st)
				emit_tri(m01, p2, m20, depth + 1, st)
			else:
				emit_tri(m01, p1, m20, depth + 1, st)
				emit_tri(m20, p1, p2, depth + 1, st)
			return
		elif count == 1:
			var p0 := a; var p1 := b; var p2 := c
			if s_bc:
				p0 = b; p1 = c; p2 = a
			elif s_ca:
				p0 = c; p1 = a; p2 = b
			var m01 := (p0 + p1) * 0.5
			emit_tri(p0, m01, p2, depth + 1, st)
			emit_tri(m01, p1, p2, depth + 1, st)
			return

	var ia := st.vertex(a)
	var ib := st.vertex(b)
	var ic := st.vertex(c)
	if ia == ib or ib == ic or ic == ia:
		st.skipped += 1
		st.skipped_pts.append((a + b + c) / 3.0)
		return
	st.tris.append([a, b, c])

func _split_at_meridian(poly: PackedVector2Array) -> Array:
	var has_wrap := false
	for i in range(poly.size()):
		if absf(poly[(i + 1) % poly.size()].x - poly[i].x) > 180.0:
			has_wrap = true
			break
	if not has_wrap:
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

	var worst: Array = []
	for code: String in countries.keys():
		var polys: Array = countries[code]["polygons"]
		var st := EmitState.new()
		var poly_area := 0.0
		var emit_area := 0.0
		var poly_info := [] # [centroid, area, bbox] per polygon for locating holes
		for raw_poly in polys:
			var poly: PackedVector2Array = raw_poly
			if poly.size() < 3:
				continue
			poly_area += shoelace(poly)
			for sp: PackedVector2Array in _split_at_meridian(poly):
				if sp.size() < 3:
					continue
				var tris := Geometry2D.triangulate_polygon(sp)
				if tris.is_empty():
					continue # globe uses offset fallback here; skip in this test
				for i in range(0, tris.size(), 3):
					emit_tri(sp[tris[i]], sp[tris[i + 1]], sp[tris[i + 2]], 0, st)
		for t: Array in st.tris:
			emit_area += tri_area(t[0], t[1], t[2])
		var missing := poly_area - emit_area
		if st.skipped > 0 or missing > 0.01:
			_lines.append("%s: poly_area=%.3f emit_area=%.3f missing=%.4f (%.3f%%) skipped_tris=%d" % [
				code, poly_area, emit_area, missing, 100.0 * missing / maxf(1e-9, poly_area), st.skipped])
			for p: Vector2 in st.skipped_pts:
				_lines.append("   SKIP centroid lon=%.3f lat=%.3f" % [p.x, p.y])
			if missing > 0.05:
				worst.append({"code": code, "missing": missing, "skipped": st.skipped})

	_lines.append("")
	_lines.append("=== Countries with missing emitted area > 0.05 deg^2 ===")
	worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["missing"] > b["missing"])
	for w in worst:
		_lines.append("%s missing=%.3f skipped=%d" % [w["code"], w["missing"], w["skipped"]])
	_lines.append("Total countries with any skipped triangles or missing area: %d" % worst.size())

	var f := FileAccess.open("E:/Projects/idk-demo/diag_mesh_coverage.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_lines))
		f.close()
	print("DIAG2_DONE lines=", _lines.size())
	quit(0)
	return false