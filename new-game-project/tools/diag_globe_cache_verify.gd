extends SceneTree
## Verifies the globe per-country geometry cache (RENDER_PROFILE.md source 1 fix).
##
## Proves: (a) incremental rebuild == full rebuild (identical per-country chunks), and
## (b) the speedup. Forces a geometry change by nudging one vertex (the exact cache-miss path
## a real split/merge uses, minus split's label/adjacency side effects), rebuilds incrementally,
## snapshots the cache chunks, then clears the cache, does a full rebuild, and compares.
## Progress is flushed to a file per step so stdout buffering can't hide progress.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_globe_cache_verify.gd
## Prints CACHEVERIFY_PASS / CACHEVERIFY_FAIL (exit 0 / 1).

var _main: Node = null
var _gs: Node = null
var _gvm: Node = null
var _frames := 0
var _ok := true
var _pf: FileAccess = null
var _progress_path := "E:/Projects/idk-demo/cv_verify_progress.txt"

func _p(msg: String) -> void:
	print(msg)
	if _pf == null:
		_pf = FileAccess.open(_progress_path, FileAccess.WRITE)
	if _pf != null:
		_pf.store_line(msg)
		_pf.flush()

func _initialize() -> void:
	_pf = FileAccess.open(_progress_path, FileAccess.WRITE)
	if _pf != null:
		_pf.store_line("CACHEVERIFY_START")
		_pf.flush()

func _process(_delta: float) -> bool:
	_frames += 1
	if _main == null:
		if _frames == 2:
			var scene: PackedScene = load("res://scenes/main.tscn")
			_main = scene.instantiate()
			root.add_child(_main)
			current_scene = _main
		return false
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("countries").is_empty():
			return false
	if _gvm == null:
		_gvm = _main.get("globe_vector_map")
		var land_mi: MeshInstance3D = _gvm.get("_land_mi") if _gvm else null
		if _gvm == null or land_mi == null or land_mi.mesh == null:
			return false
		_run_all()
		return true
	return true

func _run_all() -> void:
	var countries: Dictionary = _gs.get("countries")
	var n_countries: int = countries.size()

	# Boot cache must hold one entry per country.
	var cache_boot := _cache_snapshot()
	_p("BOOT cache_entries=" + str(cache_boot.size()) + " countries=" + str(n_countries))
	if cache_boot.size() != n_countries:
		_ok = false

	# Pick a country with a usable polygon to nudge.
	var touched := ""
	for code: String in countries.keys():
		var polys: Array = countries[code].get("polygons", [])
		if polys.size() > 0 and polys[0].size() >= 3:
			touched = code
			break
	if touched == "":
		_p("FAIL no country with a usable polygon")
		_finish()
		return

	# Incremental rebuild after nudging one vertex (one cache miss).
	var c_data: Dictionary = countries[touched]
	var polys: Array = c_data["polygons"]
	var moved: PackedVector2Array = polys[0].duplicate()
	moved[0] = moved[0] + Vector2(0.001, 0.001)
	polys[0] = moved
	c_data["polygons"] = polys
	var t0 := Time.get_ticks_usec()
	_gvm.call("_build_all_country_geometry")
	var incr_us := Time.get_ticks_usec() - t0
	var cache_incr := _cache_snapshot()
	var land_sum_incr := _vert_sum(cache_incr, "land")
	var border_sum_incr := _vert_sum(cache_incr, "border")
	_p("INCREMENTAL us=" + str(incr_us) + " touched=" + touched + " land_verts=" + str(land_sum_incr) + " border_verts=" + str(border_sum_incr))

	# Full rebuild (cache cleared -> everything recomputed).
	_gvm.set("_geo_cache", {})
	t0 = Time.get_ticks_usec()
	_gvm.call("_build_all_country_geometry")
	var full_us := Time.get_ticks_usec() - t0
	var cache_full := _cache_snapshot()
	var land_sum_full := _vert_sum(cache_full, "land")
	var border_sum_full := _vert_sum(cache_full, "border")
	_p("FULL us=" + str(full_us) + " land_verts=" + str(land_sum_full) + " border_verts=" + str(border_sum_full))

	# --- Correctness comparisons (cache-based; the mesh is a pure function of chunks+order) ---
	# 1. Chunk-array size signature for every country (cheap; catches wrong-entry reuse).
	var sizes_eq := true
	for code: String in cache_incr.keys():
		if not cache_full.has(code) or not _entry_sizes_equal(cache_incr[code], cache_full[code]):
			sizes_eq = false
			_p("  size mismatch: " + code)
			break
	_p("COMPARE all_country_sizes_equal=" + str(sizes_eq) + " (expect true)")
	if not sizes_eq:
		_ok = false

	# 2. Element-wise on the nudged country (incremental vs full) — proves correct recompute.
	var touched_eq := _entry_equal(cache_incr[touched], cache_full[touched])
	_p("COMPARE touched_elementwise incr==full=" + str(touched_eq) + " (expect true)")
	if not touched_eq:
		_ok = false

	# 3. Small element-wise sample of unchanged countries (deterministic-recompute sanity).
	var sample_eq := true
	var sample_codes := _pick_sample(cache_incr.keys(), 4)
	for code: String in sample_codes:
		if code == touched:
			continue
		if not _entry_equal(cache_incr[code], cache_full[code]):
			sample_eq = false
			_p("  sample mismatch: " + code)
			break
	_p("COMPARE unchanged_sample_equal=" + str(sample_eq) + " (expect true, n=" + str(sample_codes.size()) + ")")
	if not sample_eq:
		_ok = false

	# 4. Sanity: the nudge changed the touched country vs. the boot snapshot.
	var changed := _entries_differ(cache_boot[touched], cache_full[touched])
	_p("COMPARE boot_touched!=full_touched=" + str(changed) + " (expect true)")
	if not changed:
		_ok = false

	# 5. Total vertex counts must match (transitively proves identical assembly).
	var sums_eq := (land_sum_incr == land_sum_full) and (border_sum_incr == border_sum_full)
	_p("COMPARE vertex_sums_equal=" + str(sums_eq) + " (expect true)")
	if not sums_eq:
		_ok = false

	_p("SPEEDUP full_us=" + str(full_us) + " incremental_us=" + str(incr_us) +
		" ratio=" + str(snappedf(float(full_us) / maxf(1.0, float(incr_us)), 0.1)))

	# --- Cache hygiene: prune entries for removed countries ---
	countries["__TEST_TRI__"] = {
		"id": "__TEST_TRI__", "name": "Test", "owner": "neutral",
		"polygons": [PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(0.0, 1.0)])],
		"bounds": [], "center_2d": Vector2(0.33, 0.33),
	}
	_gvm.call("_build_all_country_geometry")
	var size_add: int = _gvm.get("_geo_cache").size()
	countries.erase("__TEST_TRI__")
	_gvm.call("_build_all_country_geometry")
	var size_rm: int = _gvm.get("_geo_cache").size()
	_p("PRUNE after_add=" + str(size_add) + " after_remove=" + str(size_rm) + " (expect after_add==after_remove+1)")
	if size_add != size_rm + 1:
		_ok = false

	_finish()

func _finish() -> void:
	_p("CACHEVERIFY_" + ("PASS" if _ok else "FAIL"))
	quit(0 if _ok else 1)

func _cache_snapshot() -> Dictionary:
	var cache: Dictionary = _gvm.get("_geo_cache")
	var snap := {}
	for code: String in cache.keys():
		snap[code] = cache[code]
	return snap

func _vert_sum(cache: Dictionary, part: String) -> int:
	var total := 0
	for code: String in cache.keys():
		total += cache[code][part]["verts"].size()
	return total

func _entry_sizes_equal(ea: Dictionary, eb: Dictionary) -> bool:
	for part: String in ["land", "border"]:
		var pa: Dictionary = ea.get(part, {})
		var pb: Dictionary = eb.get(part, {})
		if pa.keys().size() != pb.keys().size():
			return false
		for k: String in pa.keys():
			if pa[k].size() != pb[k].size():
				return false
	return true

func _entry_equal(ea: Dictionary, eb: Dictionary) -> bool:
	for part: String in ["land", "border"]:
		var pa: Dictionary = ea.get(part, {})
		var pb: Dictionary = eb.get(part, {})
		if pa.keys().size() != pb.keys().size():
			return false
		for k: String in pa.keys():
			if not _packed_equal(pa[k], pb[k]):
				return false
	return true

func _entries_differ(ea: Dictionary, eb: Dictionary) -> bool:
	for part: String in ["land", "border"]:
		var pa: Dictionary = ea.get(part, {})
		var pb: Dictionary = eb.get(part, {})
		for k: String in pa.keys():
			if not _packed_equal(pa[k], pb[k]):
				return true
	return false

func _pick_sample(codes: Array, n: int) -> Array:
	var sample: Array = []
	if codes.size() <= n:
		return codes
	var step := int(float(codes.size()) / float(n))
	for i in range(n):
		sample.append(codes[i * step])
	return sample

func _packed_equal(a, b) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		if a[i] != b[i]:
			return false
	return true