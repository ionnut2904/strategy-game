extends Node
## TEMPORARY diagnostic autoload: drives the LIVE game window through user actions
## (globe rotation, wheel zoom, hover, 2D-plan enter/exit/pan, attacks) and CPU actions
## (growth/AI ticks, split conquest, full conquest), recording real per-frame wall time
## so render-effect lag can be confirmed end-to-end (real GPU + real draw calls included).
##
## Wired into project.godot as autoload DiagFrameProbe. REMOVE the autoload line after use.
## Run:  godot --path new-game-project --resolution 1280x720
## Output: E:/Projects/idk-demo/render_profile_live.txt  (STAGE/WORST lines), then quits.
##
## NOTE: reaches autoloads via get_node() (same pattern as diag_game_capture.gd).
## State perturbations used to make effects deterministic (documented in the report):
##  - auto_2d_on_scroll disabled during wheel stages (isolates 3D zoom from the 2D switch)
##  - cooldowns cleared before each conquest stage (lets the probe chain attacks)
##  - armies set directly before conquest stages (forces split vs. full conquest)

const OUT_PATH := "E:/Projects/idk-demo/render_profile_live.txt"

const STAGES := [
	["idle_3d", 2.0],
	["rotate_drag", 2.0],
	["wheel_zoom_3d", 2.0],
	["hover_globe", 2.5],
	["enter_2d_plan", 3.0],
	["pan_zoom_2d", 2.5],
	["hover_2d", 1.5],
	["exit_2d_plan", 2.0],
	["split_conquest", 14.0],
	["conquest_in_2d", 20.0],
	["full_conquest", 12.0],
	["play_cpu", 6.0],
]

var _main: Node = null
var _gs: Node = null
var _gr: Node = null
var _boot_step := 0
var _src_code := ""
var _stage := 0
var _stage_t := 0.0
var _tick := 0.0
var _dragging_2d := false
var _post_split := false
var _post_t := 0.0
var _post_full := false
var _post_2d := false
var _2d_entry_pending := false
var _records: Array = []  # [stage_name, delta_ms, proc_ms]
var _busy: Array = []     # [stage_name, building, geometry_dirty] per frame

func _process(delta: float) -> void:
	# Inert in headless mode (-s tool scripts must not be disturbed by this probe)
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
		_gs.set("auto_2d_on_scroll", false)
		print("FRAMEPROBE booting")
		return

	if _boot_step < 3:
		_drive_boot()
		return
	if _gs.get("current_phase") != "playing":
		return

	if _stage >= STAGES.size():
		_write_results()
		get_tree().quit(0)
		return

	var st: Array = STAGES[_stage]
	var st_name: String = str(st[0])
	var st_dur: float = float(st[1])
	_records.append([st_name, delta * 1000.0, Performance.get_monitor(Performance.TIME_PROCESS)])
	var gvm_ref = _main.get("globe_vector_map")
	if gvm_ref:
		_busy.append([st_name, bool(gvm_ref.get("_building")), bool(gvm_ref.get("_geometry_dirty"))])
	_stage_t += delta
	_tick += delta

	# Continuous per-stage actions
	match st_name:
		"rotate_drag":
			var cc: Node = _main.get("camera_controller")
			if cc:
				var ry: float = float(cc.get("target_rotation_y")) + 0.02
				cc.set("target_rotation_y", wrapf(ry, -PI, PI))
		"wheel_zoom_3d":
			if _tick >= 0.12:
				_tick = 0.0
				var vp := get_viewport().get_visible_rect().size
				var btn := MOUSE_BUTTON_WHEEL_UP if fmod(_stage_t, 0.48) < 0.24 else MOUSE_BUTTON_WHEEL_DOWN
				_inject_wheel(btn, vp * 0.5)
		"hover_globe":
			if _tick >= 0.06:
				_tick = 0.0
				var vp := get_viewport().get_visible_rect().size
				var u := 0.35 + 0.30 * fmod(_stage_t / 2.5, 1.0)
				_inject_motion(vp * Vector2(u, 0.45 + 0.08 * sin(_stage_t * 2.0)))
		"pan_zoom_2d":
			var vm: Node = _main.get("vector_map_2d")
			if vm and bool(vm.get("is_active")):
				if not _dragging_2d and _stage_t < 1.0:
					_dragging_2d = true
					var vp := get_viewport().get_visible_rect().size
					_inject_button(MOUSE_BUTTON_RIGHT, true, vp * 0.5)
				elif _dragging_2d and _stage_t < 1.0:
					if _tick >= 0.05:
						_tick = 0.0
						_inject_motion(get_viewport().get_visible_rect().size * 0.5, Vector2(-14.0, -6.0))
				elif _dragging_2d:
					_dragging_2d = false
					var vp2 := get_viewport().get_visible_rect().size
					_inject_button(MOUSE_BUTTON_RIGHT, false, vp2 * 0.5)
				if _stage_t >= 1.0 and _tick >= 0.15:
					_tick = 0.0
					var vp3 := get_viewport().get_visible_rect().size
					_inject_wheel(MOUSE_BUTTON_WHEEL_UP if fmod(_stage_t, 0.6) < 0.3 else MOUSE_BUTTON_WHEEL_DOWN, vp3 * 0.5)
		"hover_2d":
			if _tick >= 0.06:
				_tick = 0.0
				var vp := get_viewport().get_visible_rect().size
				var u := 0.30 + 0.40 * fmod(_stage_t / 1.5, 1.0)
				_inject_motion(vp * Vector2(u, 0.50))
		"split_conquest":
			if not _post_split:
				var ops: Array = _gr.get("active_operations")
				if ops.is_empty():
					_post_split = true
					_post_t = 0.0
					print("FRAMEPROBE split op resolved; recording 2.5s post-conquest")
			else:
				_post_t += delta
		"full_conquest":
			if not _post_full:
				var ops2: Array = _gr.get("active_operations")
				if ops2.is_empty():
					_post_full = true
					_post_t = 0.0
					print("FRAMEPROBE full-conquest op resolved; recording 2.5s post-conquest")
			else:
				_post_t += delta
		"conquest_in_2d":
			if _2d_entry_pending:
				_2d_entry_pending = false
				_launch_2d_conquest()
			elif not _post_2d:
				var ops4: Array = _gr.get("active_operations")
				if ops4.is_empty():
					_post_2d = true
					_post_t = 0.0
					print("FRAMEPROBE 2D conquest resolved; frame_ms=", snappedf(delta * 1000.0, 0.1),
						"; recording 2.5s post-conquest")
			else:
				_post_t += delta

	# Stage exit
	var early := false
	if st_name == "split_conquest" and _post_split and _post_t >= 2.5:
		early = true
	if st_name == "full_conquest" and _post_full and _post_t >= 2.5:
		early = true
	if st_name == "conquest_in_2d" and _post_2d and _post_t >= 2.5:
		early = true
	if _stage_t >= st_dur or early:
		if st_name == "conquest_in_2d":
			var vm4: Node = _main.get("vector_map_2d")
			if vm4 and bool(vm4.get("is_active")):
				_main.call("toggle_2d_plan_mode")
		_stage_t = 0.0
		_tick = 0.0
		_stage += 1
		_on_stage_enter(_stage)

func _drive_boot() -> void:
	match _boot_step:
		0:
			_main.call("start_selection_phase")
			_boot_step = 1
		1:
			if bool(_main.get("can_select_yet")):
				_src_code = str(_gs.get("countries").keys()[0])
				_main.call("claim_starting_country", _src_code)
				_boot_step = 2
		2:
			var nbrs: Array = _gr.call("get_neighbors", _src_code)
			var tgt := _src_code
			for n in nbrs:
				tgt = str(n)
				break
			_main.call("start_operation", [_src_code], tgt)
			_gs.set("current_phase", "playing")
			_boot_step = 3
			print("FRAMEPROBE playing; src=", _src_code, " first_target=", tgt)

func _on_stage_enter(idx: int) -> void:
	if idx >= STAGES.size():
		return
	var st_name: String = str(STAGES[idx][0])
	print("FRAMEPROBE stage ", st_name)
	match st_name:
		"enter_2d_plan":
			_inject_key(KEY_M, true)
			_inject_key(KEY_M, false)
		"exit_2d_plan":
			_inject_key(KEY_M, true)
			_inject_key(KEY_M, false)
		"split_conquest":
			# Force a PARTIAL conquest (split): defender strong enough that force < defense,
			# but ratio >= 0.05 so split_country_state runs -> geometry rebuild on resolve.
			_gr.get("cooldowns").clear()
			var src: Dictionary = _gs.get("countries")[_src_code]
			src["army_strength"] = 30
			var nbrs: Array = _gr.call("get_neighbors", _src_code)
			var tgt := ""
			var best := 999999.0
			for n in nbrs:
				var c: Dictionary = _gs.get("countries")[str(n)]
				if str(c["owner"]) == "player":
					continue
				if float(c["army_strength"]) < best:
					best = float(c["army_strength"])
					tgt = str(n)
			if tgt == "" and not nbrs.is_empty():
				tgt = str(nbrs[0])
			_gs.get("countries")[tgt]["army_strength"] = 40
			_main.call("start_operation", [_src_code], tgt)
			_post_split = false
			print("FRAMEPROBE split op launched: src=", _src_code, "(30 troops) tgt=", tgt, "(40 troops)")
		"conquest_in_2d":
			# Force a partial conquest while the 2D Plan is open — the per-country cache
			# path (2026-12-07 live-test report: 2D conquest FPS drop). Enter on this
			# frame (2D entry build), launch the op on the next one so the entry cost
			# is not mixed into the conquest-resolution frame.
			_post_2d = false
			_2d_entry_pending = true
			_main.call("toggle_2d_plan_mode")
		"full_conquest":
			# Force a FULL conquest: force (150) > effective defense -> owner change + merge path.
			_gr.get("cooldowns").clear()
			var src2: Dictionary = _gs.get("countries")[_src_code]
			src2["army_strength"] = 300
			var nbrs2: Array = _gr.call("get_neighbors", _src_code)
			var tgt2 := ""
			for n in nbrs2:
				if str(_gs.get("countries")[str(n)]["owner"]) != "player":
					tgt2 = str(n)
					break
			if tgt2 == "":
				for code in _gs.get("countries").keys():
					if str(_gs.get("countries")[code]["owner"]) != "player":
						tgt2 = str(code)
						break
			_main.call("start_operation", [_src_code], tgt2)
			_post_full = false
			print("FRAMEPROBE full-conquest op launched: tgt=", tgt2)

func _launch_2d_conquest() -> void:
	_gr.get("cooldowns").clear()
	var src4: Dictionary = _gs.get("countries")[_src_code]
	src4["army_strength"] = 30
	var nbrs4: Array = _gr.call("get_neighbors", _src_code)
	var tgt4 := ""
	var best4 := 999999.0
	for n in nbrs4:
		var c4: Dictionary = _gs.get("countries")[str(n)]
		if str(c4["owner"]) == "player":
			continue
		if float(c4["army_strength"]) < best4:
			best4 = float(c4["army_strength"])
			tgt4 = str(n)
	if tgt4 == "" and not nbrs4.is_empty():
		tgt4 = str(nbrs4[0])
	_gs.get("countries")[tgt4]["army_strength"] = 40
	_main.call("start_operation", [_src_code], tgt4)
	print("FRAMEPROBE 2D conquest op launched: tgt=", tgt4)

func _inject_motion(pos: Vector2, relative: Vector2 = Vector2.ZERO) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.relative = relative
	Input.parse_input_event(ev)

func _inject_button(btn: int, pressed: bool, pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = pressed
	ev.position = pos
	ev.global_position = pos
	Input.parse_input_event(ev)

func _inject_wheel(btn: int, pos: Vector2) -> void:
	_inject_button(btn, true, pos)
	_inject_button(btn, false, pos)

func _inject_key(keycode: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)

func _write_results() -> void:
	var lines: Array = []
	lines.append("LIVE_PROFILE_START godot=" + Engine.get_version_info().string)
	# Per-stage aggregates
	for st in STAGES:
		var name := str(st[0])
		var deltas: Array = []
		for r in _records:
			if str(r[0]) == name:
				deltas.append(float(r[1]))
		if deltas.is_empty():
			continue
		deltas.sort()
		var total := 0.0
		for d in deltas:
			total += float(d)
		var over33 := 0
		var over100 := 0
		for d in deltas:
			if float(d) > 33.3:
				over33 += 1
			if float(d) > 100.0:
				over100 += 1
		var p95: float = deltas[mini(int(float(deltas.size()) * 0.95), deltas.size() - 1)]
		lines.append("STAGE|" + name + "|frames=" + str(deltas.size())
			+ "|avg_ms=" + str(snappedf(total / float(deltas.size()), 0.1))
			+ "|max_ms=" + str(snappedf(float(deltas[deltas.size() - 1]), 0.1))
			+ "|p95_ms=" + str(snappedf(float(p95), 0.1))
			+ "|over33ms=" + str(over33) + "|over100ms=" + str(over100))
		# Streamed globe rebuild occupancy for this stage.
		var busy_n := 0
		var dirty_n := 0
		var busy_frames := 0
		for b in _busy:
			if str(b[0]) != name:
				continue
			busy_frames += 1
			if bool(b[1]):
				busy_n += 1
			if bool(b[2]):
				dirty_n += 1
		if busy_frames > 0:
			lines.append("BUSY|" + name + "|frames=" + str(busy_frames)
				+ "|building=" + str(busy_n) + "|geometry_dirty=" + str(dirty_n))
	# Worst 15 frames overall
	var indexed: Array = []
	for i in range(_records.size()):
		indexed.append([float(_records[i][1]), str(_records[i][0]), float(_records[i][2]), i])
	indexed.sort_custom(func(a, b): return float(a[0]) > float(b[0]))
	for i in range(mini(15, indexed.size())):
		var r: Array = indexed[i]
		lines.append("WORST|" + str(r[1]) + "|frame_ms=" + str(snappedf(float(r[0]), 0.1))
			+ "|proc_ms=" + str(snappedf(float(r[2]), 0.1)) + "|idx=" + str(r[3]))
	lines.append("LIVE_PROFILE_DONE")
	var text := "\n".join(lines)
	print(text)
	var f := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
		print("FRAMEPROBE wrote ", OUT_PATH)
	else:
		printerr("FRAMEPROBE could not write ", OUT_PATH)