extends SceneTree

## diag_country_parity_probe.gd — country-layer gate: optionally swap a candidate
## world_regions.json before the scene boots, let the streamed startup country build finish,
## then time the 2D texture pass, the 2D Plan cold build/assembly/per-country costs and the 3D
## globe country mesh. READ-ONLY (candidate path from COUNTRY_CANDIDATE; unset = shipped data).
##
## Run (shipped/authoritative):
##   godot --headless --path new-game-project -s res://tools/diag_country_parity_probe.gd
## Run (staged candidate, before install):
##   $env:COUNTRY_CANDIDATE = 'E:\Projects\idk-demo\d16_country_out\world_regions.json'
##   godot --headless --path new-game-project -s res://tools/diag_country_parity_probe.gd
## Set COUNTRY_STREAM_DEBUG=1 for per-frame stream + assembly timings (COUNTRY_STREAM lines).

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _globe: Node = null
var _m2d: Node = null
var _frames := 0
var _loaded := false
var _ran := false
var _load_ms := 0.0
var _swapped := false
var _points := 0


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > 300:
		print("COUNTRY_PARITY|TIMEOUT")
		quit(1)
		return true
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("countries").is_empty():
			return false
		if not _loaded:
			_loaded = true
			_swap_candidate()
		return false
	if _main == null:
		var scene: PackedScene = load("res://scenes/main.tscn")
		_main = scene.instantiate()
		root.add_child(_main)
		current_scene = _main
		return false
	if _vm == null or _m2d == null or _globe == null:
		_vm = _main.get("vector_map_2d")
		_m2d = _main.get("map_2d")
		_globe = _main.get("globe_vector_map")
		if _vm == null or _m2d == null or _globe == null:
			return false
	if not _ran:
		# Let the startup streamed country build finish first; its per-frame timings are
		# emitted by COUNTRY_STREAM_DEBUG, then the sync path below is measured separately.
		if _vm.get("_country_stream_active") == true or _vm.get("_assembly_active") == true:
			return false
		_ran = true
		_run()
		quit(0)
		return true
	return false


func _swap_candidate() -> void:
	var path := OS.get_environment("COUNTRY_CANDIDATE")
	if path.is_empty():
		print("COUNTRY_PARITY|BASELINE|no candidate; using shipped world_regions.json")
		return
	var t0 := Time.get_ticks_usec()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		print("COUNTRY_PARITY|FAIL|cannot open ", path)
		return
	var data = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(data) != TYPE_DICTIONARY:
		print("COUNTRY_PARITY|FAIL|not a dictionary")
		return
	var countries: Dictionary = _gs.get("countries")
	var base: Dictionary = _gs.get("_base_country_geometry")
	var swapped := 0
	for code: String in data.keys():
		if not countries.has(code) or not base.has(code):
			continue
		var polygons: Array = []
		var bounds: Array = []
		for poly_data in data[code].get("polygons", []):
			var points := PackedVector2Array()
			if poly_data.size() == 0:
				continue
			var min_pt := Vector2(float(poly_data[0][0]), float(poly_data[0][1]))
			var max_pt := min_pt
			for pt in poly_data:
				var v := Vector2(float(pt[0]), float(pt[1]))
				points.append(v)
				if v.x < min_pt.x: min_pt.x = v.x
				elif v.x > max_pt.x: max_pt.x = v.x
				if v.y < min_pt.y: min_pt.y = v.y
				elif v.y > max_pt.y: max_pt.y = v.y
			if points.size() < 3:
				continue
			polygons.append(points)
			bounds.append(Rect2(min_pt, max_pt - min_pt))
			_points += points.size()
		countries[code]["polygons"] = polygons
		countries[code]["bounds"] = bounds
		base[code]["polygons"] = polygons.duplicate()
		base[code]["bounds"] = bounds.duplicate()
		swapped += 1
	_gs.set("countries", countries)
	_gs.set("_base_country_geometry", base)
	_load_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	_swapped = true
	print("COUNTRY_PARITY|SWAP|countries=", swapped, "|points=", _points,
		"|load_ms=", snappedf(_load_ms, 0.1))


func _run() -> void:
	# 2D country pass: re-run the same scale/triangulate work the boot already did.
	var t0 := Time.get_ticks_usec()
	_m2d.call("scale_polygons")
	var ms_2d := float(Time.get_ticks_usec() - t0) / 1000.0
	var scaled: Dictionary = _m2d.get("country_polygons_scaled")
	var scaled_rings := 0
	var scaled_points := 0
	var tri_ok := 0
	var tri_empty := 0
	for code: String in scaled.keys():
		var tris: Array = _m2d.get("country_polygons_triangles").get(code, [])
		for i in scaled[code].size():
			scaled_rings += 1
			scaled_points += (scaled[code][i] as PackedVector2Array).size()
			if i < tris.size() and not (tris[i] as PackedInt32Array).is_empty():
				tri_ok += 1
			else:
				tri_empty += 1
	print("COUNTRY_PARITY|2D|ms=", snappedf(ms_2d, 0.1), "|scaled_rings=", scaled_rings,
		"|scaled_points=", scaled_points, "|tri_ok=", tri_ok, "|tri_empty=", tri_empty)

	# 2D Plan (vector_map_2d) cold country rebuild: clear its per-country cache first.
	_vm.set("_country_geo_cache", {})
	t0 = Time.get_ticks_usec()
	_vm.call("_rebuild_vector_geometry", true)
	var ms_plan := float(Time.get_ticks_usec() - t0) / 1000.0
	var plan_polys: Dictionary = _vm.get("country_merc_polys")
	var plan_pts := 0
	for code: String in plan_polys.keys():
		for p in plan_polys[code]:
			plan_pts += (p as PackedVector2Array).size()
	var fill_mi: MeshInstance2D = _vm.get("_fill_mesh_instance")
	var plan_fill_indices := 0
	if fill_mi and fill_mi.mesh is ArrayMesh and (fill_mi.mesh as ArrayMesh).get_surface_count() > 0:
		var parr: Array = (fill_mi.mesh as ArrayMesh).surface_get_arrays(0)
		plan_fill_indices = (parr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	print("COUNTRY_PARITY|2DPLAN|ms=", snappedf(ms_plan, 0.1), "|merc_polys=", plan_polys.size(),
		"|merc_points=", plan_pts, "|fill_indices=", plan_fill_indices)

	# Assembly-only cost: reuse every cached country entry, rebuild the meshes.
	t0 = Time.get_ticks_usec()
	_vm.call("_rebuild_vector_geometry", false)
	var ms_assembly := float(Time.get_ticks_usec() - t0) / 1000.0
	print("COUNTRY_PARITY|2DPLAN_REASSEMBLE|ms=", snappedf(ms_assembly, 0.1))

	# Per-country 2D Plan build cost (cache cleared per country) — worst-chunk evidence.
	var cache: Dictionary = _vm.get("_country_geo_cache")
	var palette: Dictionary = _vm.get("_country_palette_ids")
	var ranked: Array = []
	var country_codes: Array = (_gs.get("countries") as Dictionary).keys()
	for code: String in country_codes:
		cache.erase(code)
		var pid: int = int(palette.get(code, 0))
		var rank_t0 := Time.get_ticks_usec()
		var entry: Dictionary = _vm.call("_ensure_country_geo_2d", code, pid)
		var rank_us := Time.get_ticks_usec() - rank_t0
		var rank_pts := 0
		for p in entry.get("merc_polys", []):
			rank_pts += (p as PackedVector2Array).size()
		ranked.append([rank_us, code, rank_pts])
	ranked.sort_custom(func(a, b) -> bool: return int(a[0]) > int(b[0]))
	for i in mini(10, ranked.size()):
		print("COUNTRY_PARITY|2DPLAN|SLOW|rank=", i + 1, "|", ranked[i][1],
			"|ms=", snappedf(float(ranked[i][0]) / 1000.0, 0.1), "|pts=", ranked[i][2])

	# 3D globe country mesh: synchronous rebuild from the swapped GameState.countries.
	t0 = Time.get_ticks_usec()
	_globe.call("_build_all_country_geometry")
	var ms_3d := float(Time.get_ticks_usec() - t0) / 1000.0
	var land_mesh: ArrayMesh = _globe.get("_land_mi").mesh
	var border_verts: int = (_globe.get("_build_border_verts") as PackedVector3Array).size()
	var land_verts := 0
	var land_indices := 0
	if land_mesh != null and land_mesh.get_surface_count() > 0:
		var arrays: Array = land_mesh.surface_get_arrays(0)
		land_verts = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		land_indices = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	print("COUNTRY_PARITY|3D|ms=", snappedf(ms_3d, 0.1), "|land_verts=", land_verts,
		"|land_indices=", land_indices, "|border_verts=", border_verts)
	print("COUNTRY_PARITY|DONE|candidate=", "yes" if _swapped else "no")
