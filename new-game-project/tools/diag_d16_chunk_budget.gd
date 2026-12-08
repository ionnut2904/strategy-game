extends SceneTree

## diag_d16_chunk_budget.gd — D16 leg 2b 120 ms per-chunk performance gate (READ-ONLY).
##
## The 120 ms invariant is PER FRAME, not total: one streaming chunk is
## SUBNATIONAL_BUILD_CHUNK regions on the 2D-plan vector path (vector_map_2d.gd) and
## SUBNATIONAL_SCALED_CHUNK regions on the globe pixel path (map_2d.gd), both 24.
## A larger region count only lengthens the one-time streaming window; it must NOT raise
## the per-chunk spike. This probe boots the real scene and drives both chunked
## subnational builders one chunk per call (exactly as _process does each frame), then
## reports chunk count, total, average, per-chunk MAX and the slowest chunks.
##
## PASS requires every chunk of BOTH paths <= GATE_MS (120 ms). CPU-side only (headless
## has no GPU rasterization) — the same measurement class as render_profile and the
## alpha.34 baseline (max 41 ms vector / 80 ms pixel at 938 regions).
##
## Run: godot --headless --path new-game-project --log-file d16_leg2b_chunk_budget.log -s res://tools/diag_d16_chunk_budget.gd
## Prints CHUNKBUDGET_PASS / CHUNKBUDGET_FAIL (exit 0 / 1).

const GATE_MS := 120.0        # the A3 per-frame stall invariant
const SLOW_CHUNK_REPORT := 6  # slowest chunks printed per path
const HEAVY_REGION_REPORT := 10  # heaviest regions timed individually (pixel path)
const MAX_FRAMES := 900

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _m2d: Node = null
var _frames := 0
var _ok := true


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > MAX_FRAMES:
		print("CHUNKBUDGET|TIMEOUT|frame=", _frames)
		quit(1)
		return true
	if _main == null:
		if _frames < 2:
			return false
		var scene: PackedScene = load("res://scenes/main.tscn")
		_main = scene.instantiate()
		root.add_child(_main)
		current_scene = _main
		return false
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("subnational_regions").is_empty():
			return false
	if _vm == null or _m2d == null:
		_vm = _main.get("vector_map_2d")
		_m2d = _main.get("map_2d")
		if _vm == null or _m2d == null or _m2d.get("_subdivision_mesh_instance") == null:
			return false
		_run()
		print("CHUNKBUDGET_" + ("PASS" if _ok else "FAIL"))
		quit(0 if _ok else 1)
		return true
	return false


func _run() -> void:
	var n_regions: int = _gs.get("subnational_regions").size()
	var vector_chunk := _script_constant(_vm, "SUBNATIONAL_BUILD_CHUNK")
	var pixel_chunk := _script_constant(_m2d, "SUBNATIONAL_SCALED_CHUNK")
	print("CHUNKBUDGET|REGIONS|", n_regions, "|vector_chunk=", vector_chunk, "|pixel_chunk=", pixel_chunk,
		"|vector_chunks_expected=", ceili(float(n_regions) / float(maxi(1, vector_chunk))),
		"|pixel_chunks_expected=", ceili(float(n_regions) / float(maxi(1, pixel_chunk))))
	_run_vector_path(n_regions)
	_run_pixel_path(n_regions)
	_report_heaviest_regions()


func _script_constant(node: Node, name: String) -> int:
	var script: GDScript = node.get_script() as GDScript
	if script == null:
		return 0
	var constants: Dictionary = script.get_script_constant_map()
	return int(constants.get(name, 0))


func _run_vector_path(n_regions: int) -> void:
	_vm.call("_ensure_subnational_built")
	if not bool(_vm.get("_sub_building")):
		_fail("vector", "build did not start (_sub_building false)")
		return
	var queue: Array = _vm.get("_sub_queue")
	var chunk_size := _script_constant(_vm, "SUBNATIONAL_BUILD_CHUNK")
	var durations: Array = []
	var starts: Array = []
	var weights: Array = []
	var guard := 0
	while not bool(_vm.get("_subnational_built")) and guard < n_regions * 2:
		var index := int(_vm.get("_sub_queue_idx"))
		starts.append(String(queue[index]) if index < queue.size() else "")
		weights.append(_chunk_geometry(queue, index, chunk_size))
		var t0 := Time.get_ticks_usec()
		_vm.call("_sub_process_chunk")
		durations.append(Time.get_ticks_usec() - t0)
		guard += 1
	_report_path("vector", durations, starts, weights, bool(_vm.get("_subnational_built")),
		int((_vm.get("sub_merc_polys") as Dictionary).size()), n_regions)


func _run_pixel_path(n_regions: int) -> void:
	_m2d.call("_ensure_subnational_scaled")
	if not bool(_m2d.get("_sub_scaled_building")):
		_fail("pixel", "build did not start (_sub_scaled_building false)")
		return
	var queue: Array = _m2d.get("_sub_scaled_queue")
	var chunk_size := _script_constant(_m2d, "SUBNATIONAL_SCALED_CHUNK")
	var durations: Array = []
	var starts: Array = []
	var weights: Array = []
	var guard := 0
	while not bool(_m2d.get("_subnational_scaled_ready")) and guard < n_regions * 2:
		var index := int(_m2d.get("_sub_scaled_queue_idx"))
		starts.append(String(queue[index]) if index < queue.size() else "")
		weights.append(_chunk_geometry(queue, index, chunk_size))
		var t0 := Time.get_ticks_usec()
		_m2d.call("_sub_scaled_process_chunk")
		durations.append(Time.get_ticks_usec() - t0)
		guard += 1
	_report_path("pixel", durations, starts, weights, bool(_m2d.get("_subnational_scaled_ready")),
		int((_m2d.get("subnational_polygons_scaled") as Dictionary).size()), n_regions)


## Rings/points the 24 regions of a chunk carry — the pixel path's cleanup/simplify cost
## scales with geometry weight, so this explains a slow chunk (the region COUNT per chunk is
## constant by design; the dataset's geometry per region is what grows).
func _chunk_geometry(queue: Array, start: int, chunk_size: int) -> Dictionary:
	var regions: Dictionary = _gs.get("subnational_regions")
	var rings := 0
	var points := 0
	var max_code := ""
	var max_points := 0
	var end := mini(queue.size(), start + chunk_size)
	for i: int in range(start, end):
		var code: String = queue[i]
		if not regions.has(code):
			continue
		var region_points := 0
		for poly in regions[code]["polygons"]:
			rings += 1
			region_points += poly.size()
		points += region_points
		if region_points > max_points:
			max_points = region_points
			max_code = code
	return {"rings": rings, "points": points, "max_code": max_code, "max_points": max_points}


## The heaviest regions timed one at a time on the pixel path. This separates "a chunk of 24
## light regions is slow" from "one merged region is heavy enough to break the gate alone" —
## the distinction decides whether a chunk-size/budget fix is sufficient or the geometry
## itself must shrink.
func _report_heaviest_regions() -> void:
	var regions: Dictionary = _gs.get("subnational_regions")
	var ranked: Array = []
	for code: String in regions.keys():
		var points := 0
		for poly in regions[code]["polygons"]:
			points += poly.size()
		ranked.append([points, code])
	ranked.sort_custom(func(a, b) -> bool: return int(a[0]) > int(b[0]))
	# Drop the finished build arrays so the per-region ribbon append is not measured against
	# a multi-megabyte array (would inflate the timings).
	_m2d.set("_sub_scaled_verts", PackedVector2Array())
	_m2d.set("_sub_scaled_uvs", PackedVector2Array())
	_m2d.set("_sub_scaled_indices", PackedInt32Array())
	var shown := mini(HEAVY_REGION_REPORT, ranked.size())
	for i: int in shown:
		var code: String = String(ranked[i][1])
		var t0 := Time.get_ticks_usec()
		_m2d.call("_build_subnational_scaled_region", code)
		var dt := Time.get_ticks_usec() - t0
		print("CHUNKBUDGET|pixel|HEAVY_REGION|rank=", i + 1, "|", code,
			"|points=", int(ranked[i][0]), "|ms=", snappedf(float(dt) / 1000.0, 0.1))


func _report_path(label: String, durations: Array, starts: Array, weights: Array, completed: bool,
		cache_size: int, n_regions: int) -> void:
	if not completed or cache_size != n_regions:
		_fail(label, "build incomplete (completed=" + str(completed) + " cache=" + str(cache_size)
			+ " expected=" + str(n_regions) + ")")
	var total_us := 0
	var max_us := 0
	var max_index := 0
	for i: int in durations.size():
		var dt: int = int(durations[i])
		total_us += dt
		if dt > max_us:
			max_us = dt
			max_index = i
	if durations.is_empty():
		_fail(label, "no chunks measured")
		return
	var avg_us := total_us / durations.size()
	var total_rings := 0
	var total_points := 0
	for w: Dictionary in weights:
		total_rings += int(w["rings"])
		total_points += int(w["points"])
	print("CHUNKBUDGET|", label, "|chunks=", durations.size(),
		"|total_ms=", snappedf(float(total_us) / 1000.0, 0.1),
		"|avg_ms=", snappedf(float(avg_us) / 1000.0, 0.1),
		"|max_ms=", snappedf(float(max_us) / 1000.0, 0.1),
		"|max_chunk=", max_index, "|max_chunk_start=", String(starts[max_index]),
		"|rings=", total_rings, "|points=", total_points)
	var order: Array = []
	for i: int in durations.size():
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool: return int(durations[a]) > int(durations[b]))
	var shown := mini(SLOW_CHUNK_REPORT, order.size())
	for k: int in shown:
		var i: int = int(order[k])
		var w: Dictionary = weights[i] if i < weights.size() else {}
		print("CHUNKBUDGET|", label, "|SLOW|rank=", k + 1, "|chunk=", i, "|start=", String(starts[i]),
			"|ms=", snappedf(float(durations[i]) / 1000.0, 0.1),
			"|rings=", int(w.get("rings", 0)), "|points=", int(w.get("points", 0)),
			"|max_region=", String(w.get("max_code", "")), "(", int(w.get("max_points", 0)), "pts)")
	var gate_us := int(GATE_MS * 1000.0)
	if max_us > gate_us:
		_ok = false
		print("CHUNKBUDGET|", label, "|GATE|FAIL|max_ms=", snappedf(float(max_us) / 1000.0, 0.1),
			"|gate_ms=", GATE_MS, "|over_by_ms=", snappedf(float(max_us - gate_us) / 1000.0, 0.1))
	else:
		print("CHUNKBUDGET|", label, "|GATE|PASS|max_ms=", snappedf(float(max_us) / 1000.0, 0.1),
			"|gate_ms=", GATE_MS, "|headroom_ms=", snappedf(float(gate_us - max_us) / 1000.0, 0.1))


func _fail(label: String, message: String) -> void:
	_ok = false
	print("CHUNKBUDGET|", label, "|ERROR|", message)
