extends SceneTree
## Verifies the _process-driven chunk streaming (RENDER_PROFILE.md sources 2-3 fix).
##
## Unlike the manual-drive verify tools, this kicks off the map_2d subnational pixel build and
## then lets REAL frames run — map_2d._process drives _sub_scaled_process_chunk() each frame.
## Confirms the build streams to completion on its own (the real-gameplay path), not just when
## driven manually. map_2d._process runs unconditionally every frame, so this is the clean test
## of the driver mechanism both chunked builds rely on.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_subnational_process_verify.gd
## Prints SUBPROC_VERIFY_PASS / SUBPROC_VERIFY_FAIL (exit 0 / 1).

var _main: Node = null
var _gs: Node = null
var _m2d: Node = null
var _frames := 0
var _kickoff_frame := -1
var _done_frame := 0
var _ok := true
var _pf: FileAccess = null
var _progress_path := "E:/Projects/idk-demo/cv_proc_progress.txt"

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
		_pf.store_line("SUBPROC_VERIFY_START")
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
	if _m2d == null:
		_m2d = _main.get("map_2d")
		if _m2d == null or _m2d.get("_subdivision_mesh_instance") == null:
			return false
		# Kick off the chunked build; from here REAL frames drive it via map_2d._process.
		_m2d.set("_subnational_scaled_ready", false)
		_m2d.set("_sub_scaled_building", false)
		_m2d.call("_ensure_subnational_scaled")
		_kickoff_frame = _frames
		_p("KICKOFF at frame " + str(_frames) + " building=" + str(bool(_m2d.get("_sub_scaled_building"))) + " processing=" + str(_m2d.call("is_processing")))
		if not bool(_m2d.get("_sub_scaled_building")):
			_ok = false
			_p("FAIL build did not start")
			_finish()
			return true
		return false
	# Let real frames run; check for completion each frame.
	if (_frames - _kickoff_frame) % 50 == 0:
		_p("PROBE frame=" + str(_frames) + " idx=" + str(_m2d.get("_sub_scaled_queue_idx")) + " qsize=" + str(_m2d.get("_sub_scaled_queue").size()) + " building=" + str(bool(_m2d.get("_sub_scaled_building"))))
	if bool(_m2d.get("_subnational_scaled_ready")):
		if _done_frame == 0:
			_done_frame = _frames
			_p("DONE streamed to completion in " + str(_frames - _kickoff_frame) + " real frames (kickoff frame " + str(_kickoff_frame) + ")")
			return false # keep observing a few frames to confirm the idle re-pause
		if _frames - _done_frame >= 5:
			var processing_now: bool = _m2d.call("is_processing")
			var mesh = _m2d.get("_subdivision_mesh_instance").get("mesh")
			var cache: int = _m2d.get("subnational_polygons_scaled").size()
			_p("AFTER mesh_null=" + str(mesh == null) + " cache=" + str(cache) + " is_processing=" + str(processing_now))
			if mesh == null or cache != _gs.get("subnational_regions").size():
				_ok = false
			if processing_now:
				_ok = false
				_p("FAIL map_2d did not re-pause after the build (expected the idle self-pause)")
			_finish()
			return true
		return false
	if _frames - _kickoff_frame > 300:
		_p("FAIL build did not complete within 300 real frames (ready=" + str(bool(_m2d.get("_subnational_scaled_ready"))) + " building=" + str(bool(_m2d.get("_sub_scaled_building"))) + ")")
		_ok = false
		_finish()
		return true
	return false

func _finish() -> void:
	_p("SUBPROC_VERIFY_" + ("PASS" if _ok else "FAIL"))
	quit(0 if _ok else 1)