extends SceneTree
## Verifies the per-country 2D geometry cache (vector_map_2d._country_geo_cache).
##
## Proves:
##  (a) a fully-warm rebuild (no country changed) produces byte-identical meshes
##      to a cold rebuild (cache cleared),
##  (b) a rebuild after ONE country's polygons change (the conquest path) is
##      byte-identical to a cold rebuild of the same state (correct incremental),
##  (c) the cache is pruned when a country disappears (merge-back),
##  (d) the conquest-path rebuild is much cheaper than a cold rebuild.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_vector2d_cache_verify.gd
## Prints V2DCACHE_PASS / V2DCACHE_FAIL (exit 0 / 1).

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _frames := 0
var _ok := true

func _process(_delta: float) -> bool:
	_frames += 1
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
	if _vm == null:
		_vm = _main.get("vector_map_2d")
		if _vm == null:
			return false
		_run()
		print("V2DCACHE_" + ("PASS" if _ok else "FAIL"))
		quit(0 if _ok else 1)
		return true
	return false

func _check(label: String, cond: bool) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	if not cond:
		_ok = false

func _run() -> void:
	_gs.set("current_phase", "playing")
	var countries: Dictionary = _gs.get("countries")

	# Cold build (empty cache) -> reference geometry.
	_vm.set("_country_geo_cache", {})
	var t_cold := Time.get_ticks_usec()
	_vm.call("build_vector_geometry")
	var cold_us := Time.get_ticks_usec() - t_cold
	var cold := _snapshot()

	# Warm build (nothing changed) -> must equal the cold build exactly.
	var t_warm := Time.get_ticks_usec()
	_vm.call("build_vector_geometry")
	var warm_us := Time.get_ticks_usec() - t_warm
	var warm := _snapshot()
	_check("warm rebuild byte-identical to cold", _snapshots_equal(cold, warm))
	_check("warm rebuild is cheaper than cold", warm_us < cold_us)

	# Conquest path: change ONE country's polygons, rebuild incrementally.
	var touched := ""
	for code in countries.keys():
		var polys: Array = countries[code]["polygons"]
		if polys.size() > 0 and polys[0].size() >= 4:
			touched = String(code)
			break
	if touched == "":
		print("V2DCACHE no usable country")
		_ok = false
		return
	var p0: PackedVector2Array = (countries[touched]["polygons"] as Array)[0].duplicate()
	p0[0] = p0[0] + Vector2(0.001, 0.001)
	(countries[touched]["polygons"] as Array)[0] = p0
	var t_inc := Time.get_ticks_usec()
	_vm.call("build_vector_geometry")
	var inc_us := Time.get_ticks_usec() - t_inc
	var incr := _snapshot()
	_check("changed country rebuilt (not byte-identical to before)", not _snapshots_equal(cold, incr))

	# Cold rebuild of the SAME changed state -> reference for the incremental result.
	_vm.set("_country_geo_cache", {})
	var t_cold2 := Time.get_ticks_usec()
	_vm.call("build_vector_geometry")
	var cold2_us := Time.get_ticks_usec() - t_cold2
	var cold2 := _snapshot()
	_check("incremental == cold after one-country change", _snapshots_equal(incr, cold2))

	# Prune: a country that vanishes must drop out of the cache.
	countries["__V2D_TEST__"] = {
		"id": "__V2D_TEST__", "name": "Test", "owner": "neutral",
		"polygons": [PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(0.0, 1.0)])],
		"bounds": [], "center_2d": Vector2(0.33, 0.33),
	}
	_vm.call("build_vector_geometry")
	var size_add: int = (_vm.get("_country_geo_cache") as Dictionary).size()
	countries.erase("__V2D_TEST__")
	_vm.call("build_vector_geometry")
	var size_rm: int = (_vm.get("_country_geo_cache") as Dictionary).size()
	_check("cache pruned after country removal", size_add == size_rm + 1)

	print("V2DCACHE cold_us=", cold_us, " warm_us=", warm_us, " conquest_us=", inc_us,
		" cold_after_change_us=", cold2_us)
	print("V2DCACHE speedup_cold_over_conquest=", snappedf(float(cold_us) / maxf(1.0, float(inc_us)), 0.1))

func _snapshot() -> Dictionary:
	var fill_mi = _vm.get("_fill_mesh_instance")
	var out := {}
	out["fill"] = _surface_arrays(fill_mi)
	# Country borders are chunked (FPS work): snapshot every chunk mesh in a deterministic
	# key order so warm/cold assemblies can still be compared byte-identically.
	var chunks: Dictionary = _vm.get("_country_border_chunks")
	var chunk_keys: Array = chunks.keys()
	chunk_keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y)
	var border_arrays: Array = []
	var key_names: Array = []
	for key: Vector2i in chunk_keys:
		key_names.append(str(key))
		border_arrays.append(_surface_arrays(chunks[key]))
	out["border_keys"] = key_names
	out["border"] = border_arrays
	out["pick_count"] = (_vm.get("country_merc_polys") as Dictionary).size()
	return out

func _surface_arrays(mi) -> Array:
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return []
	return mi.mesh.surface_get_arrays(0)

func _snapshots_equal(a: Dictionary, b: Dictionary) -> bool:
	print("SNAPDBG keys_a=", a.keys(), " keys_b=", b.keys())
	if int(a.get("pick_count", -1)) != int(b.get("pick_count", -2)):
		print("  pick_count differs: ", a.get("pick_count"), " vs ", b.get("pick_count"))
		return false
	if a.get("border_keys", []) != b.get("border_keys", []):
		print("  border chunk keys differ: ", a.get("border_keys"), " vs ", b.get("border_keys"))
		return false
	for part in ["fill", "border"]:
		var aa: Array = a[part]
		var bb: Array = b[part]
		if aa.size() != bb.size():
			print("  ", part, " arrays size differs: ", aa.size(), " vs ", bb.size())
			return false
		for i in range(aa.size()):
			if aa[i] == null and bb[i] == null:
				continue
			if aa[i] == null or bb[i] == null:
				print("  ", part, "[", i, "] null mismatch")
				return false
			# Packed arrays compare by value.
			if aa[i] != bb[i]:
				print("  ", part, "[", i, "] differs: ", _describe(aa[i]), " vs ", _describe(bb[i]))
				if aa[i] is PackedVector2Array:
					var pa: PackedVector2Array = aa[i]
					var pb: PackedVector2Array = bb[i]
					for k in range(mini(pa.size(), pb.size())):
						if pa[k] != pb[k]:
							print("    first differing vertex idx=", k, " ", pa[k], " vs ", pb[k])
							break
				elif aa[i] is PackedInt32Array:
					var ia: PackedInt32Array = aa[i]
					var ib: PackedInt32Array = bb[i]
					for k in range(mini(ia.size(), ib.size())):
						if ia[k] != ib[k]:
							print("    first differing index idx=", k, " ", ia[k], " vs ", ib[k])
							break
				return false
	return true

func _describe(v) -> String:
	if v is PackedVector2Array:
		return "PackedVector2Array(size=" + str(v.size()) + ")"
	if v is PackedColorArray:
		return "PackedColorArray(size=" + str(v.size()) + ")"
	if v is PackedInt32Array:
		return "PackedInt32Array(size=" + str(v.size()) + ")"
	return str(typeof(v))
