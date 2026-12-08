extends Node
## TEMPORARY live 2D Plan FPS probe (autoload Diag2DFpsLive; REMOVE after use).
##
## Drives the REAL game window through four steady-state 2D Plan stages and records true
## per-frame wall time with the 60 fps cap / VSync lifted AT RUNTIME ONLY (measurement):
##   country_idle  - zoomed to the starting country, camera still
##   country_pan   - same zoom, keyboard-speed horizontal pan every frame
##   world_idle    - MIN_ZOOM world view, camera still
##   world_pan     - MIN_ZOOM world view, panning (crosses the +-180 deg wrap)
##
## Recorded per frame: delta frame time, Performance TIME_PROCESS, draw calls, primitives,
## and (sampled) the visible border-chunk vertex counts. Writes:
##   2d_fps_live_<tag>.txt   summary + stage aggregates
##   2d_fps_live_<tag>.csv   raw per-frame samples
## with <tag> from the FPS_PROBE_TAG env var (default "run").
##
## Run: godot --path new-game-project --disable-vsync --resolution 1920x1080
## The probe starts the real game flow (menu -> selection -> playing), enters 2D Plan,
## waits for the streamed subnational build, then measures and quits.

const OUT_DIR := "E:/Projects/idk-demo"
const STAGES := [
	{ "name": "country_idle", "duration": 2.4, "settle": 1.2, "zoom": 1.3, "pan": false, "center": "start" },
	{ "name": "country_pan", "duration": 2.6, "settle": 0.5, "zoom": 1.3, "pan": true, "center": "start" },
	{ "name": "world_idle", "duration": 2.4, "settle": 1.2, "zoom": 0.06, "pan": false, "center": "world" },
	{ "name": "world_pan", "duration": 2.6, "settle": 0.5, "zoom": 0.06, "pan": true, "center": "world" },
	{ "name": "dateline_idle", "duration": 2.0, "settle": 0.8, "zoom": 1.3, "pan": false, "center": "dateline" },
	{ "name": "owned_low_zoom", "duration": 2.0, "settle": 0.8, "zoom": 0.12, "pan": false, "center": "start" },
]
const PAN_SPEED_PX_S := 750.0
const BUILD_TIMEOUT_S := 25.0
const CHUNK_SAMPLE_EVERY := 10

var _main: Node = null
var _gs: Node = null
var _gr: Node = null
var _vm: Node = null
var _m2d: Node = null
var _boot_step := 0
var _boot_t := 0.0
var _start_code := ""
var _start_center := Vector2.ZERO
var _entered := false

var _stage := 0
var _stage_t := 0.0
var _measuring := false
var _last_usec := 0
var _warmup_until := 0.0
var _samples: Array = []          # [stage, delta_ms, wall_ms, proc_ms, draws, prims, fps_monitor, zoom]
var _chunk_samples: Array = []     # [stage_name, sub_nodes, sub_vis_nodes, sub_verts, sub_vis_verts, country...]
var _chunk_vert_cache: Dictionary = {}
var _orig_max_fps := 0
var _orig_vsync := 0
var _cap_applied := false
var _tag := "run"

func _initialize() -> void:
	_tag = OS.get_environment("FPS_PROBE_TAG")
	if _tag == "":
		for arg: String in OS.get_cmdline_user_args():
			if arg != "":
				_tag = arg
				break
	if _tag == "":
		_tag = "run"
	print("LIVE2D_FPS_START tag=", _tag, " godot=", Engine.get_version_info().string)

func _process(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if _main == null:
		_main = get_tree().root.get_node_or_null("Main")
		if _main == null:
			return
		_gs = get_node_or_null("/root/GameState")
		_gr = get_node_or_null("/root/GameRules")
		if _gs == null or (_gs.get("countries") as Dictionary).is_empty():
			return
		_vm = _main.get("vector_map_2d")
		_m2d = _main.get("map_2d")
		if _vm == null or _m2d == null:
			print("LIVE2D_FPS_FAIL|missing vector maps")
			get_tree().quit(1)
			return
		_orig_max_fps = Engine.max_fps
		_orig_vsync = DisplayServer.window_get_vsync_mode()
		Engine.max_fps = 0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		print("LIVE2D_FPS_CAPS|orig_max_fps=", _orig_max_fps, "|orig_vsync=", _orig_vsync,
			"|runtime_max_fps=", Engine.max_fps, "|runtime_vsync=", DisplayServer.window_get_vsync_mode(),
			"|driver=", RenderingServer.get_current_rendering_driver_name(),
			"|method=", RenderingServer.get_current_rendering_method(),
			"|adapter=", RenderingServer.get_video_adapter_name(),
			"|viewport=", get_viewport().get_visible_rect().size)
		return

	if not _entered:
		_boot(delta)
		return
	if _stage >= STAGES.size():
		_finish()
		return

	_tick_stage(delta)

func _boot(delta: float) -> void:
	_boot_t += delta
	if _boot_step == 0:
		_main.call("start_selection_phase")
		_boot_step = 1
		return
	if _boot_step == 1:
		if bool(_main.get("can_select_yet")):
			for code: String in (_gs.get("countries") as Dictionary).keys():
				_start_code = code
				break
			_main.call("claim_starting_country", _start_code)
			var c: Dictionary = (_gs.get("countries") as Dictionary)[_start_code]
			_start_center = VectorMap2D.lon_lat_to_mercator(c["center_2d"].x, c["center_2d"].y)
			_gs.set("current_phase", "playing")
			_boot_step = 2
		return
	if _boot_step == 2:
		var ll: Vector2 = _main.call("_get_3d_camera_lon_lat")
		_main.call("enter_2d_plan_mode", ll, 1.3, 1.3, 0.8)
		_boot_step = 3
		print("LIVE2D_FPS_ENTER|start=", _start_code)
		return
	if _boot_step == 3:
		var built := bool(_vm.get("_subnational_built"))
		var building := bool(_vm.get("_sub_building"))
		if built and not building:
			# The entry tween is 0.20 s; hold one warm-up second so GPU clocks are boosted
			# before the first stage starts.
			if _boot_t < 1.2:
				return
			if _warmup_until == 0.0:
				_warmup_until = _boot_t + 1.5
				print("LIVE2D_FPS_WARMUP|seconds=1.5")
				return
			if _boot_t < _warmup_until:
				return
			_entered = true
			Engine.max_fps = 0
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			_cap_applied = true
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
			DisplayServer.window_move_to_foreground()
			get_window().grab_focus()
			# Steady-state render measurement: freeze game-logic/AI ticks (same isolation as
			# tools/render_profile.gd) so conquest rebuild hitches do not pollute the sample.
			_main.set_process(false)
			var hud_node = _main.get("hud")
			if hud_node:
				hud_node.set_process(false)
			var gvm_node = _main.get("globe_vector_map")
			if gvm_node:
				gvm_node.set_process(false)
			_last_usec = Time.get_ticks_usec()
			var sub_layers := -1
			var sub_chunk_dict = _vm.get("_sub_border_chunks")
			if sub_chunk_dict != null:
				sub_layers = (sub_chunk_dict as Dictionary).size()
			print("LIVE2D_FPS_BUILT|regions=", (_vm.get("sub_merc_polys") as Dictionary).size(),
				"|sub_layers=", sub_layers)
			_prime_chunk_vert_cache()
			print("LIVE2D_FPS_PRESENT|max_fps=", Engine.max_fps,
				"|vsync=", DisplayServer.window_get_vsync_mode(),
				"|window=", DisplayServer.window_get_size(),
				"|focused=", get_window().has_focus(),
				"|screen=", DisplayServer.screen_get_size(),
				"|refresh=", DisplayServer.screen_get_refresh_rate())
			_apply_hide_mode()
			_test_regions_button()
			_enter_stage(0)
			return
		if _boot_t >= BUILD_TIMEOUT_S:
			print("LIVE2D_FPS_FAIL|subnational build timeout built=", built, " building=", building)
			_finish()
		return

## Exercises the Regions HUD slot end-to-end (visible in 2D, toggles the VM preference).
func _test_regions_button() -> void:
	var hud_node = _main.get("hud")
	if hud_node == null:
		print("LIVE2D_FPS_REGIONS_BUTTON|hud missing")
		return
	var bottom = hud_node.get("bottom_hud")
	if bottom == null or not bottom.has_method("_on_slot_pressed"):
		print("LIVE2D_FPS_REGIONS_BUTTON|bottom_hud missing")
		return
	var slots: Array = bottom.get("slots")
	var visible_2d: bool = slots.size() > 6 and slots[6].visible
	var before := bool(_vm.get("show_owned_regions_at_low_zoom"))
	bottom.call("_on_slot_pressed", 6)
	var after := bool(_vm.get("show_owned_regions_at_low_zoom"))
	bottom.call("_on_slot_pressed", 6)
	var restored := bool(_vm.get("show_owned_regions_at_low_zoom"))
	print("LIVE2D_FPS_REGIONS_BUTTON|slot_visible_in_2d=", visible_2d,
		"|before=", before, "|after_toggle=", after, "|restored=", restored)

func _apply_hide_mode() -> void:
	var mode := OS.get_environment("FPS_PROBE_HIDE")
	if mode == "":
		return
	var country_mi: MeshInstance2D = _vm.get("_country_borders_mesh_instance")
	var fill_mi: MeshInstance2D = _vm.get("_fill_mesh_instance")
	match mode:
		"sub":
			_m2d.set("show_subdivisions", false)
		"borders":
			_m2d.set("show_subdivisions", false)
			if country_mi != null:
				country_mi.visible = false
		"all":
			_m2d.set("show_subdivisions", false)
			if country_mi != null:
				country_mi.visible = false
			if fill_mi != null:
				fill_mi.visible = false
	print("LIVE2D_FPS_HIDE|mode=", mode)

func _enter_stage(idx: int) -> void:
	_stage = idx
	_stage_t = 0.0
	_measuring = false
	if idx >= STAGES.size():
		return
	var st: Dictionary = STAGES[idx]
	var zoom := float(st["zoom"])
	var center := _start_center if str(st["center"]) == "start" else Vector2.ZERO
	if str(st["center"]) == "dateline":
		# Chukotka side of the +-180 seam: exercises wrap-copy chunks and the label grid.
		center = VectorMap2D.lon_lat_to_mercator(179.0, 62.0)
	center = Vector2(center.x, clampf(center.y, -15500.0, 15500.0))
	_vm.set("target_zoom", zoom)
	_vm.set("target_pos", center)
	var cam: Camera2D = _vm.get("camera_2d")
	cam.zoom = Vector2(zoom, zoom)
	cam.position = center
	_vm.set("_last_border_zoom", -1.0)
	_vm.set("_last_grid_zoom", -1.0)
	_vm.set("_last_grid_rect", Rect2())
	_vm.set("_grid_dirty", true)
	_vm.set("_last_overlay_zoom", -1.0)
	_vm.set("_last_overlay_pos", Vector2(1e9, 1e9))
	_last_usec = Time.get_ticks_usec()
	print("LIVE2D_FPS_STAGE_BEGIN|", st["name"], "|zoom=", zoom, "|center=", center,
		"|sub_visible=", _vm.get("_sub_borders_mesh_instance").get("visible"),
		"|vsync=", DisplayServer.window_get_vsync_mode(),
		"|max_fps=", Engine.max_fps,
		"|focused=", get_window().has_focus())

func _tick_stage(delta: float) -> void:
	var now := Time.get_ticks_usec()
	var wall_ms := float(now - _last_usec) / 1000.0
	_last_usec = now
	var st: Dictionary = STAGES[_stage]
	var zoom := float(st["zoom"])
	if bool(st["pan"]):
		var dx := (PAN_SPEED_PX_S / zoom) * delta
		var tp: Vector2 = _vm.get("target_pos")
		_vm.set("target_pos", tp + Vector2(dx, 0.0))

	_stage_t += delta
	var settle := float(st["settle"])
	if not _measuring and _stage_t >= settle:
		_measuring = true
		_stage_t = settle
		_record_chunk_sample(str(st["name"]), false)
	if _measuring:
		# Performance.TIME_PROCESS is already in milliseconds (verified with a known 10 ms
		# delay: raw 0.000025 = 25 us, i.e. ms units, not seconds).
		var proc_ms := float(Performance.get_monitor(Performance.TIME_PROCESS))
		var cam: Camera2D = _vm.get("camera_2d")
		_samples.append([
			str(st["name"]),
			delta * 1000.0,
			wall_ms,
			proc_ms,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
			Performance.get_monitor(Performance.TIME_FPS),
			float(cam.zoom.x),
		])
		if wall_ms > 33.0:
			print("LIVE2D_FPS_HITCH|", st["name"], "|ms=", snappedf(wall_ms, 0.01),
				"|delta_ms=", snappedf(delta * 1000.0, 0.01),
				"|t=", snappedf(_stage_t, 0.01), "|zoom=", snappedf(cam.zoom.x, 0.001),
				"|pos=", cam.position)
		if _samples.size() % CHUNK_SAMPLE_EVERY == 0:
			_record_chunk_sample(str(st["name"]), true)
	if _stage_t >= settle + float(st["duration"]):
		_record_chunk_sample(str(st["name"]), false)
		_capture_stage_png(str(st["name"]))
		print("LIVE2D_FPS_STAGE_END|", st["name"])
		_enter_stage(_stage + 1)

func _chunk_vertex_count(node: MeshInstance2D) -> int:
	if node == null or node.mesh == null or node.mesh.get_surface_count() == 0:
		return 0
	var key := node.get_instance_id()
	if _chunk_vert_cache.has(key):
		return int(_chunk_vert_cache[key])
	var arr: Array = node.mesh.surface_get_arrays(0)
	var count: int = (arr[Mesh.ARRAY_VERTEX] as PackedVector2Array).size()
	_chunk_vert_cache[key] = count
	return count

## Reads every chunk mesh once BEFORE measurement: surface_get_arrays() on the full chunk set
## is a one-off hundreds-of-ms stall that must not be attributed to the first measured frame.
func _prime_chunk_vert_cache() -> void:
	var t0 := Time.get_ticks_usec()
	for dict_key in ["_sub_border_chunks", "_country_border_chunks"]:
		var chunks = _vm.get(dict_key)
		if chunks is Dictionary:
			for key in (chunks as Dictionary).keys():
				_chunk_vertex_count((chunks as Dictionary)[key])
	print("LIVE2D_FPS_PRIMED|ms=", snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.1))

func _record_chunk_sample(stage_name: String, mid: bool) -> void:
	var sub_chunks = _vm.get("_sub_border_chunks")
	var country_chunks = _vm.get("_country_border_chunks")
	var sub_dict: Dictionary = sub_chunks if sub_chunks is Dictionary else {}
	var country_dict: Dictionary = country_chunks if country_chunks is Dictionary else {}
	var sub_nodes := 0
	var sub_vis := 0
	var sub_verts := 0
	var sub_vis_verts := 0
	var country_nodes := 0
	var country_vis := 0
	var country_verts := 0
	var country_vis_verts := 0
	if not sub_dict.is_empty():
		for key in sub_dict.keys():
			var mi: MeshInstance2D = sub_dict[key]
			sub_nodes += 1
			sub_verts += _chunk_vertex_count(mi)
			if mi.visible:
				sub_vis += 1
				sub_vis_verts += _chunk_vertex_count(mi)
	else:
		# Pre-chunk baseline: one mesh, visible flag only.
		var sub_mi: MeshInstance2D = _vm.get("_sub_borders_mesh_instance")
		var sub_total := _chunk_vertex_count(sub_mi)
		sub_nodes = 1 if sub_total > 0 else 0
		sub_verts = sub_total
		if sub_mi != null and sub_mi.visible:
			sub_vis = sub_nodes
			sub_vis_verts = sub_total
	# Chunk children keep their last visible flags when the LOD parent is hidden; the parent
	# gates them, so a hidden sub layer draws zero vertices regardless of child flags.
	var sub_parent: MeshInstance2D = _vm.get("_sub_borders_mesh_instance")
	if sub_parent == null or not sub_parent.visible:
		sub_vis = 0
		sub_vis_verts = 0
	if not country_dict.is_empty():
		for key in country_dict.keys():
			var mi: MeshInstance2D = country_dict[key]
			country_nodes += 1
			country_verts += _chunk_vertex_count(mi)
			if mi.visible:
				country_vis += 1
				country_vis_verts += _chunk_vertex_count(mi)
	else:
		var c_mi: MeshInstance2D = _vm.get("_country_borders_mesh_instance")
		var c_total := _chunk_vertex_count(c_mi)
		country_nodes = 1 if c_total > 0 else 0
		country_verts = c_total
		country_vis = country_nodes
		country_vis_verts = c_total
	_chunk_samples.append([stage_name, sub_nodes, sub_vis, sub_verts, sub_vis_verts,
		country_nodes, country_vis, country_verts, country_vis_verts, mid])

## Saves one screenshot per stage for visual validation (chunk seams, LOD gate).
func _capture_stage_png(stage_name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + "/2d_fps_" + _tag + "_" + stage_name + ".png"
	img.save_png(path)
	print("LIVE2D_FPS_PNG|", path)

func _finish() -> void:
	if _cap_applied:
		Engine.max_fps = _orig_max_fps
		DisplayServer.window_set_vsync_mode(_orig_vsync)
	_cap_applied = false
	var tag := _tag
	var txt_path := OUT_DIR + "/2d_fps_live_" + tag + ".txt"
	var csv_path := OUT_DIR + "/2d_fps_live_" + tag + ".csv"
	var lines: Array = []
	lines.append("LIVE2D_FPS_START|tag=" + tag + "|godot=" + Engine.get_version_info().string)
	lines.append("LIVE2D_FPS_CAPS|orig_max_fps=" + str(_orig_max_fps) + "|orig_vsync=" + str(_orig_vsync)
		+ "|driver=" + RenderingServer.get_current_rendering_driver_name()
		+ "|method=" + RenderingServer.get_current_rendering_method()
		+ "|adapter=" + RenderingServer.get_video_adapter_name()
		+ "|viewport=" + str(get_viewport().get_visible_rect().size)
		+ "|show_troop_labels=" + str(_gs.get("show_troop_labels"))
		+ "|show_all_capitals=" + str(_m2d.get("show_all_capitals")))
	lines.append("LIVE2D_FPS_PRESENT|max_fps=" + str(Engine.max_fps)
		+ "|vsync=" + str(DisplayServer.window_get_vsync_mode())
		+ "|window=" + str(DisplayServer.window_get_size())
		+ "|screen=" + str(DisplayServer.screen_get_size())
		+ "|refresh=" + str(DisplayServer.screen_get_refresh_rate()))
	for st: Dictionary in STAGES:
		var name := str(st["name"])
		var frames: Array = []
		var deltas: Array = []
		var proc: Array = []
		var draws: Array = []
		var prims: Array = []
		var zooms: Array = []
		var fps_mon: Array = []
		for s: Array in _samples:
			if str(s[0]) != name:
				continue
			frames.append(float(s[2]))
			deltas.append(float(s[1]))
			proc.append(float(s[3]))
			draws.append(float(s[4]))
			prims.append(float(s[5]))
			fps_mon.append(float(s[6]))
			zooms.append(float(s[7]))
		if frames.is_empty():
			lines.append("STAGE|" + name + "|NO_SAMPLES")
			continue
		var agg := _aggregate(frames)
		lines.append("STAGE|" + name
			+ "|frames=" + str(frames.size())
			+ "|avg_ms=" + str(snappedf(float(agg["avg"]), 0.01))
			+ "|p50_ms=" + str(snappedf(float(agg["p50"]), 0.01))
			+ "|p95_ms=" + str(snappedf(float(agg["p95"]), 0.01))
			+ "|max_ms=" + str(snappedf(float(agg["max"]), 0.01))
			+ "|delta_avg_ms=" + str(snappedf(_mean(deltas), 0.01))
			+ "|fps_avg=" + str(snappedf(1000.0 / maxf(0.01, float(agg["avg"])), 0.1))
			+ "|fps_p95=" + str(snappedf(1000.0 / maxf(0.01, float(agg["p95"])), 0.1))
			+ "|fps_min=" + str(snappedf(1000.0 / maxf(0.01, float(agg["max"])), 0.1))
			+ "|fps_monitor_avg=" + str(snappedf(_mean(fps_mon), 0.1))
			+ "|over16_7=" + str(agg["over16"])
			+ "|over33=" + str(agg["over33"])
			+ "|over100=" + str(agg["over100"])
			+ "|proc_avg_ms=" + str(snappedf(_mean(proc), 0.001))
			+ "|draws_avg=" + str(snappedf(_mean(draws), 0.01))
			+ "|prims_avg=" + str(int(_mean(prims)))
			+ "|zoom=" + str(snappedf(_mean(zooms), 0.001)))
		var stage_chunks: Array = []
		for cs: Array in _chunk_samples:
			if str(cs[0]) == name and not bool(cs[9]):
				stage_chunks.append(cs)
		if not stage_chunks.is_empty():
			var last: Array = stage_chunks[stage_chunks.size() - 1]
			lines.append("CHUNKS|" + name
				+ "|sub_nodes=" + str(last[1]) + "|sub_visible=" + str(last[2])
				+ "|sub_verts=" + str(last[3]) + "|sub_visible_verts=" + str(last[4])
				+ "|country_nodes=" + str(last[5]) + "|country_visible=" + str(last[6])
				+ "|country_verts=" + str(last[7]) + "|country_visible_verts=" + str(last[8]))
	lines.append("LIVE2D_FPS_DONE")
	var text := "\n".join(lines)
	print(text)
	var f := FileAccess.open(txt_path, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
	var c := FileAccess.open(csv_path, FileAccess.WRITE)
	if c:
		c.store_string("stage,delta_ms,wall_ms,proc_ms,draw_calls,primitives,fps_monitor,zoom\n")
		for s: Array in _samples:
			c.store_string(str(s[0]) + "," + str(snappedf(float(s[1]), 0.001)) + ","
				+ str(snappedf(float(s[2]), 0.001)) + "," + str(snappedf(float(s[3]), 0.001))
				+ "," + str(s[4]) + "," + str(s[5]) + "," + str(snappedf(float(s[6]), 0.1))
				+ "," + str(snappedf(float(s[7]), 0.0001)) + "\n")
		c.close()
	print("LIVE2D_FPS_WROTE|", txt_path, "|", csv_path)
	get_tree().quit(0)

func _aggregate(values: Array) -> Dictionary:
	var sorted_values: Array = values.duplicate()
	sorted_values.sort()
	var total := 0.0
	var over16 := 0
	var over33 := 0
	var over100 := 0
	for v: float in values:
		total += v
		if v > 16.7:
			over16 += 1
		if v > 33.3:
			over33 += 1
		if v > 100.0:
			over100 += 1
	var size := sorted_values.size()
	return {
		"avg": total / maxf(1.0, float(size)),
		"p50": float(sorted_values[mini(int(float(size) * 0.50), size - 1)]),
		"p95": float(sorted_values[mini(int(float(size) * 0.95), size - 1)]),
		"max": float(sorted_values[size - 1]),
		"over16": over16,
		"over33": over33,
		"over100": over100,
	}

func _mean(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for v: float in values:
		total += v
	return total / float(values.size())
