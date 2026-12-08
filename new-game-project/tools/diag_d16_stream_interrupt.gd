extends SceneTree

## diag_d16_stream_interrupt.gd — D16 leg 2c streaming cancellation/determinism probe (READ-ONLY).
##
## Verifies the geometry-budget streamers in both chunked subnational builders:
##  1. a full build populates every region's cache and builds the mesh;
##  2. cancelling the build mid-stream through the real reset path (map_2d.scale_polygons() /
##     vector_map_2d.build_vector_geometry()) leaves no cursor or pending geometry behind;
##  3. rebuilding from that cancellation produces a byte-identical cache + mesh signature
##     (build order preserved, no half-built region leaking into the next build).
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_d16_stream_interrupt.gd
## Prints STREAMINT_PASS / STREAMINT_FAIL (exit 0 / 1).

const MAX_FRAMES := 600
const MAX_STREAM_CALLS := 500
const CANCEL_AFTER_CALLS := 5

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _m2d: Node = null
var _frames := 0
var _ok := true
var _ran := false


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > MAX_FRAMES:
		print("STREAMINT|TIMEOUT|frame=", _frames)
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
		if _gs == null or (_gs.get("subnational_regions") as Dictionary).is_empty():
			return false
	if _vm == null or _m2d == null:
		_vm = _main.get("vector_map_2d")
		_m2d = _main.get("map_2d")
		if _vm == null or _m2d == null or _m2d.get("_subdivision_mesh_instance") == null:
			return false
		_run()
		print("STREAMINT_" + ("PASS" if _ok else "FAIL"))
		quit(0 if _ok else 1)
		return true
	return false


func _run() -> void:
	if _ran:
		return
	_ran = true
	_check_pixel_stream()
	_check_vector_stream()


# ── Pixel path (map_2d `_sub_scaled_process_chunk`) ──

func _check_pixel_stream() -> void:
	# The probe drives the streamer directly; keep the visibility toggle from auto-restarting it.
	_m2d.set("show_subdivisions", false)
	_m2d.call("_ensure_subnational_scaled")
	var calls_a := _drive_pixel(MAX_STREAM_CALLS)
	if not _pixel_complete():
		_fail("pixel", "first build incomplete after " + str(calls_a) + " calls")
		return
	var sig_a := _pixel_signature()

	# Real cancellation path: a conquest calls scale_polygons(), which resets the streamed build.
	_m2d.call("scale_polygons")
	if not _pixel_cursor_clean():
		_fail("pixel", "cursor/pending state leaked after scale_polygons() reset")
		return
	_m2d.call("_ensure_subnational_scaled")
	_drive_pixel(CANCEL_AFTER_CALLS)
	_m2d.call("scale_polygons")
	if not _pixel_cursor_clean():
		_fail("pixel", "cursor/pending state leaked after mid-build cancellation")
		return
	if bool(_m2d.get("_subnational_scaled_ready")):
		_fail("pixel", "cancelled build left the ready flag set")
		return

	_m2d.call("_ensure_subnational_scaled")
	var calls_b := _drive_pixel(MAX_STREAM_CALLS)
	if not _pixel_complete():
		_fail("pixel", "rebuild incomplete after " + str(calls_b) + " calls")
		return
	var sig_b := _pixel_signature()
	if sig_a != sig_b:
		_fail("pixel", "rebuild signature differs (geometry/build order not preserved)")
		return
	print("STREAMINT|pixel|OK|calls=", calls_a, "/", calls_b, "|sig=", sig_a.substr(0, 16))


func _drive_pixel(limit: int) -> int:
	var calls := 0
	while bool(_m2d.get("_sub_scaled_building")) and calls < limit:
		_m2d.call("_sub_scaled_process_chunk")
		calls += 1
	return calls


func _pixel_cursor_clean() -> bool:
	return not bool(_m2d.get("_sub_scaled_building")) \
		and (_m2d.get("_sub_scaled_queue") as Array).is_empty() \
		and int(_m2d.get("_sub_scaled_queue_idx")) == 0 \
		and int(_m2d.get("_sub_scaled_ring_idx")) == 0 \
		and (_m2d.get("_sub_scaled_pending_polys") as Array).is_empty() \
		and (_m2d.get("_sub_scaled_pending_bounds") as Array).is_empty() \
		and (_m2d.get("_sub_scaled_pending_closed") as Array).is_empty() \
		and not bool(_m2d.get("_subnational_scaled_ready"))


func _pixel_complete() -> bool:
	var n: int = (_gs.get("subnational_regions") as Dictionary).size()
	return bool(_m2d.get("_subnational_scaled_ready")) \
		and (_m2d.get("subnational_polygons_scaled") as Dictionary).size() == n \
		and (_m2d.get("subnational_polygons_bounds") as Dictionary).size() == n \
		and (_m2d.get("subnational_polygons_closed") as Dictionary).size() == n \
		and (_m2d.get("subnational_by_parent") as Dictionary).size() > 0 \
		and _m2d.get("_subdivision_mesh_instance").get("mesh") != null


func _pixel_signature() -> String:
	return _hash_payload([
		_m2d.get("subnational_polygons_scaled"),
		_m2d.get("subnational_polygons_bounds"),
		_m2d.get("subnational_polygons_closed"),
		_m2d.get("_sub_scaled_verts"),
		_m2d.get("_sub_scaled_uvs"),
		_m2d.get("_sub_scaled_indices"),
	])


# ── Vector path (vector_map_2d `_sub_process_chunk`) ──

func _check_vector_stream() -> void:
	_vm.call("_ensure_subnational_built")
	var calls_a := _drive_vector(MAX_STREAM_CALLS)
	if not _vector_complete():
		_fail("vector", "first build incomplete after " + str(calls_a) + " calls")
		return
	var sig_a := _vector_signature()

	# Real cancellation path: entering 2D/rebuilding geometry calls build_vector_geometry(),
	# which resets the streamed subnational build.
	_vm.call("build_vector_geometry")
	if not _vector_cursor_clean():
		_fail("vector", "cursor/pending state leaked after build_vector_geometry() reset")
		return
	_vm.call("_ensure_subnational_built")
	_drive_vector(CANCEL_AFTER_CALLS)
	_vm.call("build_vector_geometry")
	if not _vector_cursor_clean():
		_fail("vector", "cursor/pending state leaked after mid-build cancellation")
		return
	if bool(_vm.get("_subnational_built")):
		_fail("vector", "cancelled build left the built flag set")
		return

	_vm.call("_ensure_subnational_built")
	var calls_b := _drive_vector(MAX_STREAM_CALLS)
	if not _vector_complete():
		_fail("vector", "rebuild incomplete after " + str(calls_b) + " calls")
		return
	var sig_b := _vector_signature()
	if sig_a != sig_b:
		_fail("vector", "rebuild signature differs (geometry/build order not preserved)")
		return
	print("STREAMINT|vector|OK|calls=", calls_a, "/", calls_b, "|sig=", sig_a.substr(0, 16))


func _drive_vector(limit: int) -> int:
	var calls := 0
	while bool(_vm.get("_sub_building")) and calls < limit:
		_vm.call("_sub_process_chunk")
		calls += 1
	return calls


func _vector_cursor_clean() -> bool:
	return not bool(_vm.get("_sub_building")) \
		and (_vm.get("_sub_queue") as Array).is_empty() \
		and int(_vm.get("_sub_queue_idx")) == 0 \
		and int(_vm.get("_sub_ring_idx")) == 0 \
		and not bool(_vm.get("_sub_ribbons_started")) \
		and int(_vm.get("_sub_ribbon_offset_idx")) == 0 \
		and int(_vm.get("_sub_ribbon_ring_idx")) == 0 \
		and (_vm.get("_sub_pending_merc") as Array).is_empty() \
		and (_vm.get("_sub_pending_closed") as Array).is_empty() \
		and (_vm.get("_sub_pending_bounds") as Array).is_empty() \
		and (_vm.get("_sub_pending_wrap_offsets") as Array).is_empty() \
		and not bool(_vm.get("_subnational_built"))


func _vector_complete() -> bool:
	var n: int = (_gs.get("subnational_regions") as Dictionary).size()
	var chunks: Dictionary = _vm.get("_sub_border_chunks")
	if chunks.is_empty():
		return false
	for key in chunks.keys():
		var chunk_mi: MeshInstance2D = chunks[key]
		if chunk_mi == null or chunk_mi.mesh == null:
			return false
	return bool(_vm.get("_subnational_built")) \
		and (_vm.get("sub_merc_polys") as Dictionary).size() == n \
		and (_vm.get("sub_merc_closed") as Dictionary).size() == n \
		and (_vm.get("sub_merc_bounds") as Dictionary).size() == n \
		and (_vm.get("sub_merc_center") as Dictionary).size() == n \
		and (_vm.get("_sub_wrap_offsets") as Dictionary).size() == n \
		and (_vm.get("sub_by_parent") as Dictionary).size() > 0


func _vector_signature() -> String:
	return _hash_payload([
		_vm.get("sub_merc_polys"),
		_vm.get("sub_merc_closed"),
		_vm.get("sub_merc_bounds"),
		_vm.get("_sub_total_bounds"),
		_vm.get("sub_merc_center"),
		_vm.get("_sub_wrap_offsets"),
		_vm.get("sub_by_parent"),
		_sub_chunk_signature(),
	])


## Deterministic identity + geometry of the chunked sub border meshes (alpha.49 split the
## single SubdivisionBordersMesh into per-cell MeshInstance2D children).
func _sub_chunk_signature() -> Array:
	var chunks: Dictionary = _vm.get("_sub_border_chunks")
	var keys: Array = chunks.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y)
	var out: Array = []
	for key: Vector2i in keys:
		var mi: MeshInstance2D = chunks[key]
		var arrays: Array = []
		if mi != null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			arrays = mi.mesh.surface_get_arrays(0)
		out.append([key, arrays])
	return out


# ── Helpers ──

func _hash_payload(payload: Array) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(payload))
	return ctx.finish().hex_encode()


func _fail(path: String, message: String) -> void:
	_ok = false
	print("STREAMINT|", path, "|FAIL|", message)
