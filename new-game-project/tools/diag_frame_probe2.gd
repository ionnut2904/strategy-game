extends Node
## TEMPORARY focused diagnostic (autoload DiagFrameProbe2; REMOVE after use).
## Answers why the live frame probe never saw the heavy rebuild stalls:
##  S1: direct enter_2d_plan_mode call  -> does the ~1.5s build stall the frame?
##  S2: direct exit_2d_plan_mode call
##  S3: KEY_M injection                 -> does the injected key reach main._unhandled_input?
##  S4: forced split conquest           -> does split_country_state run, does it set the
##      globe/2D geometry-dirty flags, and does the rebuild stall a frame?
## Run: godot --path new-game-project --resolution 1280x720
## Output: E:/Projects/idk-demo/frame_probe2.txt, then quits.

const OUT_PATH := "E:/Projects/idk-demo/frame_probe2.txt"
const STEP_NAMES := ["boot", "direct_2d_enter", "direct_2d_exit", "mkey_enter", "split_test", "done"]
const STEP_DUR := [0.0, 2.5, 1.0, 3.0, 12.0, 0.0]

var _main: Node = null
var _gs: Node = null
var _gr: Node = null
var _gvm: Node = null
var _vm: Node = null
var _boot_step := 0
var _src := ""
var _split_tgt := ""
var _step := 0
var _step_t := 0.0
var _tick := 0.0
var _mkey_done := false
var _lines: Array = []
var _frames: Dictionary = {}  # step_name -> Array of delta_ms
var _op_resolved := false
var _post_t := 0.0

func _process(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if _main == null:
		_main = get_tree().root.get_node_or_null("Main")
		if _main == null:
			return
		_gs = get_node_or_null("/root/GameState")
		_gr = get_node_or_null("/root/GameRules")
		if _gs == null or _gs.get("countries").is_empty():
			return
		_gvm = _main.get("globe_vector_map")
		_vm = _main.get("vector_map_2d")
		_log("boot ok gvm=" + str(_gvm != null) + " vm=" + str(_vm != null))
		_drive_boot()
		return

	if _boot_step < 3 or _gs.get("current_phase") != "playing":
		_drive_boot()
		return

	if _step >= STEP_NAMES.size() - 1:
		_write()
		get_tree().quit(0)
		return

	var name: String = str(STEP_NAMES[_step])
	if not _frames.has(name):
		_frames[name] = []
	_frames[name].append(delta * 1000.0)
	_step_t += delta
	_tick += delta

	if name == "mkey_enter" and not _mkey_done and _step_t >= 0.25:
		_mkey_done = true
		_inject_key(KEY_M, true)
		_inject_key(KEY_M, false)
		_log("mkey injected at t=" + str(snappedf(_step_t, 0.01)))

	if name == "split_test" and not _op_resolved:
		var ops: Array = _gr.get("active_operations")
		if ops.is_empty():
			_op_resolved = true
			_post_t = 0.0
			_log("split op resolved; countries=" + str(_gs.get("countries").size())
				+ " gvm_dirty=" + str(_gvm.get("_geometry_dirty"))
				+ " vm_dirty=" + str(_vm.get("_geometry_dirty")))
	elif name == "split_test":
		_post_t += delta

	var dur := float(STEP_DUR[_step])
	var done := false
	if name == "split_test":
		done = (_op_resolved and _post_t >= 3.0) or _step_t >= dur
	else:
		done = _step_t >= dur
	if done:
		_finish_step()

func _drive_boot() -> void:
	match _boot_step:
		0:
			_main.call("start_selection_phase")
			_boot_step = 1
		1:
			if bool(_main.get("can_select_yet")):
				_src = str(_gs.get("countries").keys()[0])
				_main.call("claim_starting_country", _src)
				_boot_step = 2
		2:
			var nbrs: Array = _gr.call("get_neighbors", _src)
			var tgt := _src
			for n in nbrs:
				tgt = str(n)
				break
			_main.call("start_operation", [_src], tgt)
			_gs.set("current_phase", "playing")
			_boot_step = 3
			_log("playing src=" + _src + " first_target=" + tgt)

func _finish_step() -> void:
	var name: String = str(STEP_NAMES[_step])
	var arr: Array = _frames.get(name, [])
	if not arr.is_empty():
		arr.sort()
		var total := 0.0
		for d in arr:
			total += float(d)
		_log("STEP " + name + " frames=" + str(arr.size())
			+ " avg_ms=" + str(snappedf(total / float(arr.size()), 0.1))
			+ " max_ms=" + str(snappedf(float(arr[arr.size() - 1]), 0.1)))
	if name == "mkey_enter":
		_log("mkey result: vm.is_active=" + str(_vm.get("is_active")))
		if bool(_vm.get("is_active")):
			_main.call("exit_2d_plan_mode", Vector2(10.0, 20.0), false, true)
			_log("exited after mkey test: vm.is_active=" + str(_vm.get("is_active")))
	if name == "split_test":
		_log("split final: countries=" + str(_gs.get("countries").size())
			+ " gvm_dirty=" + str(_gvm.get("_geometry_dirty"))
			+ " vm_dirty=" + str(_vm.get("_geometry_dirty"))
			+ " gvm_visible=" + str(_gvm.get("visible")))
	_step += 1
	_step_t = 0.0
	_tick = 0.0
	_start_step(_step)

func _start_step(idx: int) -> void:
	if idx >= STEP_NAMES.size():
		return
	match str(STEP_NAMES[idx]):
		"direct_2d_enter":
			var ll: Vector2 = _main.call("_get_3d_camera_lon_lat")
			var t0 := Time.get_ticks_usec()
			_main.call("enter_2d_plan_mode", ll, 1.2, 0.9, 0.8)
			_log("enter_2d_plan_mode sync cost us=" + str(Time.get_ticks_usec() - t0)
				+ " vm.is_active=" + str(_vm.get("is_active")))
		"direct_2d_exit":
			var t0 := Time.get_ticks_usec()
			_main.call("exit_2d_plan_mode", Vector2(10.0, 20.0), false, true)
			_log("exit_2d_plan_mode sync cost us=" + str(Time.get_ticks_usec() - t0)
				+ " vm.is_active=" + str(_vm.get("is_active")))
		"split_test":
			_launch_split()

func _launch_split() -> void:
	_gr.get("cooldowns").clear()
	var src_c: Dictionary = _gs.get("countries")[_src]
	src_c["army_strength"] = 30
	var nbrs: Array = _gr.call("get_neighbors", _src)
	_split_tgt = ""
	var best := 999999.0
	for n in nbrs:
		var c: Dictionary = _gs.get("countries")[str(n)]
		if str(c["owner"]) == "player":
			continue
		if float(c["army_strength"]) < best:
			best = float(c["army_strength"])
			_split_tgt = str(n)
	if _split_tgt == "" and not nbrs.is_empty():
		_split_tgt = str(nbrs[0])
	_gs.get("countries")[_split_tgt]["army_strength"] = 40
	_log("split launching: src=" + _src + "(30) tgt=" + _split_tgt + "(40) countries_before="
		+ str(_gs.get("countries").size()))
	_main.call("start_operation", [_src], _split_tgt)
	_op_resolved = false

func _inject_key(keycode: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)

func _log(s: String) -> void:
	_lines.append(s)
	print("PROBE2 " + s)

func _write() -> void:
	_lines.append("PROBE2_DONE")
	var text := "\n".join(_lines)
	var f := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
	print("PROBE2 wrote " + OUT_PATH)