extends SceneTree
## Breakdown of the cached-globe assembly cost (profiling pass 2026-12-07).
##
## The in-play rebuild streams across frames (globe_vector_map.BUILD_BUDGET_US);
## this probe measures the pieces it is slicing, using the LIVE _geo_cache:
##
##   A. land vertex-array appends (C-level append_array of 4 arrays)
##   B. land index rebase loop (GDScript per-index offset)
##   C. border vertex/color/uv appends
##   D. border index rebase loop
##   E. _pack_border_mesh (ArrayMesh border surface)
##   F. land ArrayMesh add_surface_from_arrays
##   G. _refresh_palette
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_geo_assembly.gd
## Prints GEOASSEMBLY_* lines; does not modify state.

const REPS := 3

var _main: Node = null
var _gs: Node = null
var _gvm: Node = null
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
	if _gvm == null:
		_gvm = _main.get("globe_vector_map")
		var land_mi = _gvm.get("_land_mi") if _gvm else null
		if _gvm == null or land_mi == null or land_mi.mesh == null:
			return false
		_run()
		_done = true
		quit(0)
		return true
	return false

func _run() -> void:
	var cache: Dictionary = _gvm.get("_geo_cache")
	var codes: Array = cache.keys()
	var land_v := 0
	var land_i := 0
	var b_v := 0
	var b_i := 0
	for code in codes:
		var e: Dictionary = cache[code]
		land_v += (e["land"]["verts"] as PackedVector3Array).size()
		land_i += (e["land"]["indices"] as PackedInt32Array).size()
		b_v += (e["border"]["verts"] as PackedVector3Array).size()
		b_i += (e["border"]["indices"] as PackedInt32Array).size()
	print("GEOASSEMBLY counts countries=", codes.size(), " land_verts=", land_v, " land_indices=", land_i,
		" border_verts=", b_v, " border_indices=", b_i)

	var t_append_land := 0
	var t_rebase_land := 0
	var t_append_border := 0
	var t_rebase_border := 0
	var t_pack := 0
	var t_mesh := 0
	var t_palette := 0

	for rep in REPS:
		var lv := PackedVector3Array()
		var ln := PackedVector3Array()
		var lu := PackedVector2Array()
		var lu2 := PackedVector2Array()
		var li := PackedInt32Array()
		var t0 := Time.get_ticks_usec()
		for code in codes:
			var land: Dictionary = cache[code]["land"]
			lv.append_array(land["verts"])
			ln.append_array(land["normals"])
			lu.append_array(land["uvs"])
			lu2.append_array(land["uv2s"])
		var t1 := Time.get_ticks_usec()
		var base_run := 0
		for code in codes:
			var land: Dictionary = cache[code]["land"]
			var base_local := base_run
			base_run += (land["verts"] as PackedVector3Array).size()
			for idx in land["indices"]:
				li.append(idx + base_local)
		var t2 := Time.get_ticks_usec()
		t_append_land += t1 - t0
		t_rebase_land += t2 - t1

		var bv := PackedVector3Array()
		var bn := PackedVector3Array()
		var bc := PackedColorArray()
		var bu := PackedVector2Array()
		var bi := PackedInt32Array()
		var t3 := Time.get_ticks_usec()
		for code in codes:
			var bd: Dictionary = cache[code]["border"]
			bv.append_array(bd["verts"])
			bn.append_array(bd["normals"])
			bc.append_array(bd["cols"])
			bu.append_array(bd["uvs"])
		var t4 := Time.get_ticks_usec()
		var bbase_run := 0
		for code in codes:
			var bd: Dictionary = cache[code]["border"]
			var bbase_local := bbase_run
			bbase_run += (bd["verts"] as PackedVector3Array).size()
			for idx in bd["indices"]:
				bi.append(idx + bbase_local)
		var t5 := Time.get_ticks_usec()
		t_append_border += t4 - t3
		t_rebase_border += t5 - t4

		var t6 := Time.get_ticks_usec()
		var border_mesh: ArrayMesh = _gvm.call("_pack_border_mesh", bv, bn, bc, bu, bi)
		var t7 := Time.get_ticks_usec()
		t_pack += t7 - t6

		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = lv
		arrays[Mesh.ARRAY_NORMAL] = ln
		arrays[Mesh.ARRAY_TEX_UV] = lu
		arrays[Mesh.ARRAY_TEX_UV2] = lu2
		arrays[Mesh.ARRAY_INDEX] = li
		var land_mesh := ArrayMesh.new()
		var t8 := Time.get_ticks_usec()
		land_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var t9 := Time.get_ticks_usec()
		t_mesh += t9 - t8

		var t10 := Time.get_ticks_usec()
		_gvm.call("_refresh_palette")
		var t11 := Time.get_ticks_usec()
		t_palette += t11 - t10

	print("GEOASSEMBLY_AVG land_append_us=", t_append_land / REPS, " land_rebase_us=", t_rebase_land / REPS,
		" border_append_us=", t_append_border / REPS, " border_rebase_us=", t_rebase_border / REPS)
	print("GEOASSEMBLY_AVG border_pack_us=", t_pack / REPS, " land_mesh_us=", t_mesh / REPS, " palette_us=", t_palette / REPS)
	var total := (t_append_land + t_rebase_land + t_append_border + t_rebase_border + t_pack + t_mesh + t_palette) / REPS
	print("GEOASSEMBLY_TOTAL_AVG_us=", total)
	print("GEOASSEMBLY_DONE")
