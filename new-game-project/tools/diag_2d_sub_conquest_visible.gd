extends SceneTree

## Regression probe for the alpha.48 2D Plan subnational visibility fix.
##
## Region polygons derive from the static GameState.subnational_regions dataset, never from
## country ownership. The probe verifies:
##  1. a full streamed build ends BUILT + VISIBLE on its own (no zoom change needed);
##  2. a real conquest (map_2d.split_country_state() -> vector_map_2d.mark_geometry_dirty())
##     rebuilds the country fills but keeps the committed region caches, the mesh and its
##     visibility intact, and re-indexes sub_by_parent;
##  3. a conquest DURING an in-flight region stream does not cancel it (the stream completes
##     built + visible);
##  4. merging the split child back keeps the same region layer;
##  5. a dataset reload (GameState.load_subnational_regions() bumps
##     subnational_dataset_revision) still tears down + restreams the layer (no stale polygons).
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_2d_sub_conquest_visible.gd
## Prints SUBCONQ_PASS / SUBCONQ_FAIL (exit 0 / 1).

const MAX_FRAMES := 600
const MAX_CHUNK_CALLS := 4000
const CONQUEST_FACTION := "ai_green"

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _m2d: Node = null
var _frames := 0
var _checks := 0
var _failures := 0
var _ran := false


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > MAX_FRAMES:
		print("SUBCONQ|TIMEOUT|frame=", _frames)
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
		if _vm == null or _m2d == null:
			_expect(false, "main exposes vector_map_2d + map_2d")
			_finish()
			return true
		_run()
		_finish()
		return true
	return false


func _run() -> void:
	_gs.set("current_phase", "playing")
	_m2d.set("show_subdivisions", true)
	_m2d.call("scale_polygons")
	# mark_geometry_dirty() rebuilds immediately only while the 2D Plan renderer is active,
	# which is exactly the state in which the invisible-fills bug was reported.
	_vm.set("is_active", true)

	# 1. Full streamed build, as enter_2d_plan_mode() starts it.
	_vm.call("_update_zoom_shader_uniforms", 1.0)
	var first_calls := _drive_vector(MAX_CHUNK_CALLS)
	var region_total: int = (_gs.get("subnational_regions") as Dictionary).size()
	_expect(_vector_complete(region_total), "baseline streamed build completes")
	_expect(_sub_visible(), "baseline sub layer is visible without a zoom change")
	print("SUBCONQ|baseline|calls=", first_calls,
		"|regions=", (_vm.get("sub_merc_polys") as Dictionary).size(),
		"|visible=", _sub_visible())

	var mesh_before := _chunk_signature()
	var regions_before := (_vm.get("sub_merc_polys") as Dictionary).size()
	var index_before := _index_signature()
	var countries_before: int = (_gs.get("countries") as Dictionary).size()
	var pair := _pick_split_pair()
	var target: String = pair[0]
	var source: String = pair[1]
	_expect(target != "" and source != "", "found a country pair for the conquest simulation")

	# 2. Partial conquest: the real split path, no direct renderer calls.
	_m2d.call("split_country_state", target, source, 0.40, CONQUEST_FACTION)
	var child := target + "_" + CONQUEST_FACTION
	_expect((_gs.get("countries") as Dictionary).has(child), "split created the conquest country")
	_expect(int((_gs.get("countries") as Dictionary).size()) == countries_before + 1,
		"country set changed (+1) for the conquest")
	_expect(bool(_vm.get("_subnational_built")), "conquest did NOT cancel the built sub layer")
	_expect(not bool(_vm.get("_sub_building")), "conquest did NOT restart the sub stream")
	_expect(int((_vm.get("sub_merc_polys") as Dictionary).size()) == regions_before,
		"conquest kept every committed region cache")
	_expect(_chunk_signature() == mesh_before,
		"conquest kept the built sub border chunk meshes")
	_expect(_sub_visible(), "sub layer still visible after the conquest")
	_expect(_index_signature() == index_before,
		"sub_by_parent re-indexed to the same static parent map")
	_expect((_vm.get("_country_palette_ids") as Dictionary).has(target), "country fills were rebuilt")
	print("SUBCONQ|conquest|target=", target, "|child=", child,
		"|regions=", (_vm.get("sub_merc_polys") as Dictionary).size(),
		"|visible=", _sub_visible())

	# 3. Full conquest: merge the child back; the same layer must survive.
	_m2d.call("merge_back_split_countries", target, CONQUEST_FACTION)
	_expect(not (_gs.get("countries") as Dictionary).has(child), "merge removed the conquest country")
	_expect(int((_gs.get("countries") as Dictionary).size()) == countries_before,
		"country set restored after the merge")
	_expect(bool(_vm.get("_subnational_built")) and not bool(_vm.get("_sub_building")),
		"merge did NOT restart the sub stream")
	_expect(int((_vm.get("sub_merc_polys") as Dictionary).size()) == regions_before,
		"merge kept every committed region cache")
	_expect(_chunk_signature() == mesh_before,
		"merge kept the built sub border chunk meshes")
	_expect(_sub_visible(), "sub layer still visible after the merge")
	_expect(_index_signature() == index_before, "sub_by_parent still matches the static parent map")

	# 4. Conquest while the region stream is still in flight: it must not be cancelled.
	_vm.call("build_vector_geometry")
	_expect(not bool(_vm.get("_subnational_built"))
		and (_vm.get("sub_merc_polys") as Dictionary).is_empty(),
		"full rebuild cleared the sub layer for the mid-stream case")
	_vm.call("_update_zoom_shader_uniforms", 1.0)
	_drive_vector(5)
	var mid_committed := (_vm.get("sub_merc_polys") as Dictionary).size()
	_expect(bool(_vm.get("_sub_building")), "sub stream is running mid-build")
	_m2d.call("split_country_state", target, source, 0.30, CONQUEST_FACTION)
	_expect(bool(_vm.get("_sub_building")), "mid-stream conquest did NOT cancel the stream")
	_expect(int((_vm.get("sub_merc_polys") as Dictionary).size()) >= mid_committed,
		"mid-stream conquest kept the already committed regions")
	var rest_calls := _drive_vector(MAX_CHUNK_CALLS)
	_expect(_vector_complete(region_total), "mid-stream conquest still completes the stream")
	_expect(_sub_visible(), "mid-stream build finalizes visible")
	print("SUBCONQ|mid_stream|committed_at_conquest=", mid_committed,
		"|rest_calls=", rest_calls, "|built=", bool(_vm.get("_subnational_built")),
		"|visible=", _sub_visible())
	_m2d.call("merge_back_split_countries", target, CONQUEST_FACTION)

	# 5. Dataset reload is the one event that MUST restream the static region layer.
	var revision_before: int = int(_gs.get("subnational_dataset_revision"))
	_gs.call("load_subnational_regions")
	var revision_after: int = int(_gs.get("subnational_dataset_revision"))
	_expect(revision_after == revision_before + 1, "dataset reload bumped the geometry revision")
	_m2d.call("split_country_state", target, source, 0.30, CONQUEST_FACTION)
	_expect(not bool(_vm.get("_subnational_built")),
		"dataset change invalidated the built sub layer")
	_expect((_vm.get("sub_merc_polys") as Dictionary).is_empty(),
		"dataset change dropped the committed region caches")
	_expect((_vm.get("_sub_border_chunks") as Dictionary).is_empty(),
		"dataset change dropped the sub border chunk meshes")
	_expect(bool(_vm.get("_sub_building")),
		"dataset change restarted the stream while the 2D Plan is active")
	_vm.call("_update_zoom_shader_uniforms", 1.0)
	var rebuild_calls := _drive_vector(MAX_CHUNK_CALLS)
	_expect(_vector_complete(region_total), "dataset change restreamed the region layer")
	_expect(_sub_visible(), "restreamed sub layer is visible")
	print("SUBCONQ|dataset_reload|revision=", revision_before, "->", revision_after,
		"|rebuild_calls=", rebuild_calls, "|visible=", _sub_visible())
	_m2d.call("merge_back_split_countries", target, CONQUEST_FACTION)


func _drive_vector(limit: int) -> int:
	var calls := 0
	while bool(_vm.get("_sub_building")) and calls < limit:
		_vm.call("_sub_process_chunk")
		calls += 1
	return calls


func _vector_complete(region_total: int) -> bool:
	var chunks: Dictionary = _vm.get("_sub_border_chunks")
	return bool(_vm.get("_subnational_built")) \
		and not bool(_vm.get("_sub_building")) \
		and (_vm.get("sub_merc_polys") as Dictionary).size() == region_total \
		and (_vm.get("sub_merc_closed") as Dictionary).size() == region_total \
		and (_vm.get("sub_by_parent") as Dictionary).size() > 0 \
		and not chunks.is_empty()


func _sub_visible() -> bool:
	var mi: Node = _vm.get("_sub_borders_mesh_instance")
	if mi == null or not bool(mi.get("visible")):
		return false
	var chunks: Dictionary = _vm.get("_sub_border_chunks")
	for key in chunks.keys():
		var chunk_mi: MeshInstance2D = chunks[key]
		if chunk_mi.visible:
			return true
	return false


## Identity + geometry signature of the committed sub border chunk meshes. Used to prove a
## conquest/merge leaves the built layer untouched (same nodes, same vertices).
func _chunk_signature() -> String:
	var chunks: Dictionary = _vm.get("_sub_border_chunks")
	var keys: Array = chunks.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y)
	var parts: Array = []
	for key: Vector2i in keys:
		var mi: MeshInstance2D = chunks[key]
		var verts := 0
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var arr: Array = mi.mesh.surface_get_arrays(0)
			verts = (arr[Mesh.ARRAY_VERTEX] as PackedVector2Array).size()
		parts.append(str(key) + ":" + str(mi.get_instance_id()) + ":" + str(verts))
	return "|".join(parts)


func _index_signature() -> String:
	var entries: Array = []
	var index: Dictionary = _vm.get("sub_by_parent")
	for parent: String in index.keys():
		for code: String in index[parent]:
			entries.append(parent + ":" + code)
	entries.sort()
	return "|".join(entries)


func _pick_split_pair() -> Array:
	var countries: Dictionary = _gs.get("countries")
	var target := "BLR" if countries.has("BLR") else ""
	if target == "":
		for code in countries.keys():
			if (countries[code]["polygons"] as Array).size() > 0:
				target = String(code)
				break
	var source := ""
	if target != "":
		for n in countries[target].get("neighbors", []):
			source = String(n)
			break
	if source == "":
		for code in countries.keys():
			if String(code) != target:
				source = String(code)
				break
	return [target, source]


func _expect(cond: bool, what: String) -> void:
	_checks += 1
	if cond:
		print("SUBCONQ|PASS|", what)
	else:
		_failures += 1
		print("SUBCONQ|FAIL|", what)


func _finish() -> void:
	var ok := _failures == 0
	print("SUBCONQ|checks=", _checks, "|failures=", _failures)
	print("SUBCONQ_" + ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
