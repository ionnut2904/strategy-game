extends SceneTree
## Verifies the chunked vector_map_2d subnational build (RENDER_PROFILE.md source 2).
##
## Kicks off the build, then drives _sub_process_chunk() manually (exactly as _process would,
## one chunk per frame) and checks: the build starts, completes, populates all 1086 regions
## (D16 locked count; the check itself is dataset-driven), builds the border mesh, and keeps
## each chunk's work bounded (~SUBNATIONAL_BUILD_CHUNK regions) instead of one synchronous freeze.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_subnational_chunk_verify.gd
## Prints SUBVERIFY_PASS / SUBVERIFY_FAIL (exit 0 / 1).

const MAX_CHUNK_US := 150000 # a single chunk above this means it isn't really streaming

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _frames := 0
var _ok := true
var _pf: FileAccess = null
var _progress_path := "E:/Projects/idk-demo/cv_sub_progress.txt"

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
		_pf.store_line("SUBVERIFY_START")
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
		if _gs == null or _gs.get("subnational_regions").is_empty():
			return false
	if _vm == null:
		_vm = _main.get("vector_map_2d")
		if _vm == null or _vm.get("_sub_borders_mesh_instance") == null:
			return false
		_run()
		return true
	return true

func _run() -> void:
	var n_regions: int = _gs.get("subnational_regions").size()
	_p("REGIONS=" + str(n_regions))

	_vm.call("_ensure_subnational_built")
	if not bool(_vm.get("_sub_building")):
		_p("FAIL build did not start (_sub_building false)")
		_ok = false
		_finish()
		return

	var chunks := 0
	var max_chunk_us := 0
	var total_us := 0
	while not bool(_vm.get("_subnational_built")) and chunks < 500:
		var t0 := Time.get_ticks_usec()
		_vm.call("_sub_process_chunk")
		var dt := Time.get_ticks_usec() - t0
		max_chunk_us = maxi(max_chunk_us, dt)
		total_us += dt
		chunks += 1

	var built: bool = bool(_vm.get("_subnational_built"))
	var mesh = _vm.get("_sub_borders_mesh_instance").get("mesh")
	var cache_size: int = _vm.get("sub_merc_polys").size()
	_p("DONE built=" + str(built) + " chunks=" + str(chunks))
	_p("CHUNK max_us=" + str(max_chunk_us) + " avg_us=" + str(total_us / maxi(1, chunks)))
	_p("MESH mesh_null=" + str(mesh == null) + " cache_regions=" + str(cache_size) + " (expect " + str(n_regions) + ")")

	if not built:
		_ok = false
	if mesh == null:
		_ok = false
	if cache_size != n_regions:
		_ok = false
	if max_chunk_us > MAX_CHUNK_US:
		_p("FAIL a chunk exceeded " + str(MAX_CHUNK_US) + " us (not streaming)")
		_ok = false
	_finish()

func _finish() -> void:
	_p("SUBVERIFY_" + ("PASS" if _ok else "FAIL"))
	quit(0 if _ok else 1)