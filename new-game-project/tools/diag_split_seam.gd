extends SceneTree
## Reproduces the conquest border seam (2026-12-07 live-test report):
## split a country (partial conquest), then merge the split child back (full
## conquest) and inspect the merged parent's polygons + the interior-seam
## suppression used by the globe border chunks.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_split_seam.gd
## Prints SEAM_* diagnostics.

var _main: Node = null
var _gs: Node = null
var _gvm: Node = null
var _m2d: Node = null
var _frames := 0
var _done := false

func _process(_delta: float) -> bool:
	_frames += 1
	if _done:
		return true
	if _frames < 3:
		return false
	if _main == null:
		var scene: PackedScene = load("res://scenes/main.tscn")
		_main = scene.instantiate()
		root.add_child(_main)
		current_scene = _main
		return false
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		return false
	if _m2d == null:
		_m2d = _main.get("map_2d")
		_gvm = _main.get("globe_vector_map")
		if _m2d == null or _gvm == null:
			return false
		_run()
		_done = true
		quit(0)
		return true
	return false

func _run() -> void:
	_gs.set("current_phase", "playing")
	_m2d.call("scale_polygons")
	var countries: Dictionary = _gs.get("countries")
	# Pick a target with a neighbour (the split needs a direction source).
	var target := "BLR" if countries.has("BLR") else ""
	if target == "":
		for code in countries.keys():
			if countries[code]["polygons"].size() > 0:
				target = String(code)
				break
	var source := ""
	for n in countries[target].get("neighbors", []):
		source = String(n)
		break
	if source == "":
		for code in countries.keys():
			if code != target:
				source = String(code)
				break
	print("SEAM target=", target, " source=", source, " phase=", _gs.get("current_phase"))

	var parent_polys_before: int = (countries[target]["polygons"] as Array).size()
	# Repeated captures into the SAME child (is_new=false appends polygons), the way a
	# player capturing several slices of the same country in a row does it.
	_m2d.call("split_country_state", target, source, 0.30, "player")
	_m2d.call("split_country_state", target, source, 0.55, "player")
	_m2d.call("split_country_state", target, source, 0.75, "player")
	var child := target + "_player"
	print("SEAM after_split parent_polys=", (countries[target]["polygons"] as Array).size(),
		" child_exists=", countries.has(child),
		" child_polys=", (countries[child]["polygons"] as Array).size() if countries.has(child) else -1)

	# Full conquest path: merge the child back into the parent.
	var area_before := _area_of(countries[target]["polygons"]) + (_area_of(countries[child]["polygons"]) if countries.has(child) else 0.0)
	_m2d.call("merge_back_split_countries", target, "player")
	var polys: Array = countries[target]["polygons"]
	var area_after := _area_of(polys)
	print("SEAM after_merge parent_polys=", polys.size(), " child_still_exists=", countries.has(child))
	print("SEAM areas before=", snappedf(area_before, 0.001), " after=", snappedf(area_after, 0.001),
		" ratio=", snappedf(area_after / maxf(0.001, area_before), 0.0001))

	var interior: Dictionary = _gvm.call("_collect_interior_border_edges", polys, target)
	print("SEAM exact_interior_edges=", interior.size(), " (before split parent_polys=", parent_polys_before, ")")

	# 3D highlight must follow the merged shape: rebuild the globe (this clears the
	# cached outline meshes), then rebuild the selection outline and compare it to an
	# outline built fresh from the current polygons ("old owner's highlight sticks
	# around" was the live-test symptom).
	_gvm.call("_build_all_country_geometry")
	var outline_cache_before: int = (_gvm.get("_country_border_meshes") as Dictionary).size()
	_m2d.set("selected_countries_ids", [target])
	_gvm.call("_sync_highlights")
	var pool: Array = _gvm.get("_select_border_pool")
	var sel_mesh: ArrayMesh = null
	for mi in pool:
		if mi.visible and mi.mesh != null:
			sel_mesh = mi.mesh
			break
	var fresh: ArrayMesh = _gvm.call("_build_single_outline_mesh", polys, target, 1.0031)
	var sel_verts: int = (sel_mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() if sel_mesh else -1
	var fresh_verts: int = (fresh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	print("SEAM highlight_cache_entries=", outline_cache_before, " sel_visible=", sel_mesh != null,
		" sel_verts=", sel_verts, " fresh_verts=", fresh_verts)
	_m2d.set("selected_countries_ids", [])

	# Tolerant cross-check: how many edges of one polygon lie on another polygon's edges
	# (collinear + overlapping), i.e. seams the exact quantised keying would MISS.
	var total_edges := 0
	var tolerant_matches := 0
	for i in range(polys.size()):
		for j in range(i + 1, polys.size()):
			var ei: Array = _edges_of(polys[i])
			var ej: Array = _edges_of(polys[j])
			total_edges += ei.size()
			for a in ei:
				for b in ej:
					if _segments_nearly_equal(a, b):
						tolerant_matches += 1
						break
	print("SEAM tolerant_interior_edges=", tolerant_matches, " (first-poly edges counted=", total_edges, ")")
	print("SEAM_DONE")

func _area_of(polys: Array) -> float:
	# Shoelace area in degrees² (lon/lat plane) — sanity check that unioning pieces
	# neither loses nor duplicates territory.
	var total := 0.0
	for poly in polys:
		var a := 0.0
		var n: int = (poly as PackedVector2Array).size()
		for i in range(n):
			var p0: Vector2 = poly[i]
			var p1: Vector2 = poly[(i + 1) % n]
			a += p0.x * p1.y - p1.x * p0.y
		total += absf(a) * 0.5
	return total

func _edges_of(raw: PackedVector2Array) -> Array:
	var out: Array = []
	var n := raw.size()
	for i in range(n):
		out.append([raw[i], raw[(i + 1) % n]])
	return out

func _segments_nearly_equal(a: Array, b: Array) -> bool:
	# Same segment in either direction (endpoints within ~0.0005 deg, ~55 m).
	var a0: Vector2 = a[0]
	var a1: Vector2 = a[1]
	var b0: Vector2 = b[0]
	var b1: Vector2 = b[1]
	var fwd := a0.distance_to(b0) < 0.0005 and a1.distance_to(b1) < 0.0005
	var rev := a0.distance_to(b1) < 0.0005 and a1.distance_to(b0) < 0.0005
	if not (fwd or rev):
		return false
	return a0.distance_to(a1) > 0.0001
