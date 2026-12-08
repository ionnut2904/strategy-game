extends SceneTree
## Profiles the render effects triggered by USER actions (hover, click, select, camera
## rotation, 2D-plan enter/exit/pan) and CPU actions (growth tick, AI decisions, combat
## resolution, fog-of-war rebuilds), so the laggy ones can be identified.
##
## How it works:
##  - Boots the REAL main scene headless and drives the real game flow:
##    menu -> starting_selection -> claim -> first move -> playing.
##  - Then FREEZES the live loops (main / hud / globe vector map) and invokes each
##    effect's core work directly, timed with Time.get_ticks_usec() (best + average).
##  - GPU/rasterization time is NOT measured headless; this isolates the CPU-side cost
##    of each effect (GDScript loops, geometry emission, mesh builds, font measuring).
##
## NOTE: -s scripts compile before autoloads register, so autoloads are reached via
## root.get_node() and cross-script members via .get()/.set()/.call() (same pattern as
## diag_border_scan_perf.gd).
##
## Run:
##   godot --headless --path new-game-project --log-file render_profile.log -s res://tools/render_profile.gd
## Output lines: PROFILE|id|name|runs=N|best_us=X|avg_us=Y   (plus PROFILE_NOTE / RANK)

const RUNS_HEAVY := 2
const RUNS_MED := 5
const RUNS_LIGHT := 10
const MAX_FRAMES := 900

var _phase := 0
var _frame := 0
var _wait_frames := 0
var _main: Node = null
var _gs: Node = null
var _gr: Node = null
var _hud: Node = null
var _start_code := ""
var _neighbor_code := ""
var _target_code := ""
var _grown_from_tick: Array = []
var _bench_index := 0
var _benches: Array = []
var _results: Array = []

func _initialize() -> void:
	print("PROFILE_START godot=", Engine.get_version_info().string)

func _process(_delta: float) -> bool:
	_frame += 1
	if _frame > MAX_FRAMES:
		print("PROFILE_TIMEOUT frame=", _frame)
		quit(1)
		return true
	match _phase:
		0: _phase_wait_loaded()
		1: _phase_boot_main()
		2: _phase_start_game()
		3: _phase_run_benches()
	return false

# ── Phase 0: wait for the GameState autoload to finish loading data, boot main scene ──

func _phase_wait_loaded() -> void:
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
	if _gs == null:
		return
	var countries: Dictionary = _gs.get("countries")
	if countries == null or countries.is_empty():
		return
	_gr = root.get_node_or_null("GameRules")
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	root.add_child(_main)
	current_scene = _main
	_hud = _main.get("hud")
	_wait_frames = 4
	_phase = 1
	print("PHASE main_scene_booted")

# ── Phase 1: let the scene settle, then start the selection phase ──

func _phase_boot_main() -> void:
	if _wait_frames > 0:
		_wait_frames -= 1
		return
	if _main.get("globe_vector_map") == null or _main.get("vector_map_2d") == null:
		print("PHASE_ERROR vector maps missing")
		quit(1)
		return
	var caps: Dictionary = _gs.get("capital_cities")
	var subs: Dictionary = _gs.get("subnational_regions")
	print("PROFILE_HEADER countries=", _gs.get("countries").size(), " subregions=", subs.size(), " capitals=", caps.size())
	_main.call("start_selection_phase")
	_phase = 2
	print("PHASE selection_started")

# ── Phase 2: claim a start country, launch a first move, freeze loops ──

func _phase_start_game() -> void:
	var phase: String = _gs.get("current_phase")
	if phase != "starting_selection":
		return
	if not bool(_main.get("can_select_yet")):
		return
	for code: String in _gs.get("countries").keys():
		_start_code = code
		break
	_main.call("claim_starting_country", _start_code)
	var nbrs: Array = _gr.call("get_neighbors", _start_code)
	if not nbrs.is_empty():
		_neighbor_code = str(nbrs[0])
	if _neighbor_code == "":
		for code: String in _gs.get("countries").keys():
			if code != _start_code:
				_neighbor_code = code
				break
	_target_code = _neighbor_code
	# First move: an invasion op against the neighbour (keeps active_operations non-empty
	# for the combat-layer benches). Mirrors _on_action_button_pressed.
	_main.call("start_operation", [_start_code], _target_code)
	_gs.set("current_phase", "playing")
	# Freeze the live per-frame loops; benches invoke effects manually.
	_main.set_process(false)
	if _hud:
		_hud.set_process(false)
	var gvm: Node = _main.get("globe_vector_map")
	if gvm:
		gvm.set_process(false)
	print("PHASE playing start=", _start_code, " target=", _target_code)
	_build_bench_list()
	_phase = 3

# ── Phase 3: run benches, one per frame ──

func _phase_run_benches() -> void:
	if _bench_index >= _benches.size():
		_results.sort_custom(func(a, b): return float(a[0]) > float(b[0]))
		for r in _results:
			print("RANK|", r[1], "|", r[2], "|runs=", r[3], "|best_us=", r[4], "|avg_us=", r[0])
		print("PROFILE_DONE")
		quit(0)
		return
	var b: Array = _benches[_bench_index]
	(b[3] as Callable).call()
	_bench_index += 1

func _report(id: String, name: String, runs: int, best_us: int, total_us: int) -> void:
	var avg := float(total_us) / float(runs)
	_results.append([avg, id, name, runs, best_us])
	print("PROFILE|", id, "|", name, "|runs=", runs, "|best_us=", best_us, "|avg_us=", int(avg))

# ── Bench list ──

func _build_bench_list() -> void:
	_benches = [
		# USER — 3D globe
		["U00", "3D frame: globe hover/selection check + palette/highlight rebuild (mouse moved)", RUNS_MED, Callable(self, "_b_gvm_frame")],
		["U01", "3D frame: main idle (camera still, delta=0)", RUNS_MED, Callable(self, "_b_main_idle")],
		["U02", "3D frame: main while globe rotating (right-drag; labels+capitals+buildings cull)", RUNS_MED, Callable(self, "_b_main_rotating")],
		["U03", "3D: country label cull + text refresh, all 201 dirty", RUNS_MED, Callable(self, "_b_labels_full_dirty")],
		["U04", "3D: country label visibility cull only (camera moved)", RUNS_MED, Callable(self, "_b_labels_cam_move")],
		["U05", "3D: capitals overlay update (174 capitals, MultiMesh)", RUNS_MED, Callable(self, "_b_capitals_overlay")],
		["U06", "3D: building icon labels refresh after construction (24 regions)", RUNS_MED, Callable(self, "_b_building_labels_refresh")],
		["U07", "3D: building icon labels per-frame cull pass", RUNS_MED, Callable(self, "_b_building_labels_cull")],
		["U08", "3D: hover pick over OCEAN (worst case: full 201-country polygon scan)", RUNS_MED, Callable(self, "_b_pick_ocean")],
		["U09", "3D: hover pick over LAND, alternating countries (realistic mouse move)", RUNS_MED, Callable(self, "_b_pick_land_alt")],
		["U10", "3D: subnational scaled-polygon BUILD (first subnational pick, 8510 rings)", RUNS_HEAVY, Callable(self, "_b_sub_build")],
		["U11", "3D: subnational pick query (parent-scoped, borders on)", RUNS_MED, Callable(self, "_b_sub_query")],
		["U12", "3D: hover-change redraw chain (highlight sync + palette + update_hud)", RUNS_MED, Callable(self, "_b_hover_chain")],
		["U13", "USER: select neutral country (left click)", RUNS_MED, Callable(self, "_b_select_neutral")],
		["U14", "USER: launch attack (start_operation + floating text)", RUNS_HEAVY, Callable(self, "_b_start_operation")],
		["U15", "3D: full globe geometry rebuild ( conquest/split path)", RUNS_HEAVY, Callable(self, "_b_globe_geometry")],
		["U16", "CPU: polygon rescale + split cleanup (post-conquest cache rebuild)", RUNS_MED, Callable(self, "_b_split_cleanup")],
		["U17", "3D: starfield/light uniform update", RUNS_LIGHT, Callable(self, "_b_v05")],
		# CPU — game loop
		["C01", "CPU: fog-of-war vision COLD rebuild (BFS over owned + radar)", RUNS_MED, Callable(self, "_b_vision_cold")],
		["C02", "CPU: fog-of-war vision cache hit", RUNS_LIGHT, Callable(self, "_b_vision_hot")],
		["C03", "CPU: forced game tick delta=1.05 (growth + AI decisions + ops progress)", RUNS_HEAVY, Callable(self, "_b_tick_forced")],
		["C04", "CPU: growth label flush (all grown regions re-labelled)", RUNS_MED, Callable(self, "_b_growth_flush")],
		["C05", "CPU: leaderboard update", RUNS_LIGHT, Callable(self, "_b_leaderboard")],
		["C06", "CPU: update_hud full", RUNS_LIGHT, Callable(self, "_b_update_hud")],
		["C07", "CPU: faction income recalculation", RUNS_LIGHT, Callable(self, "_b_incomes")],
		["C08", "CPU: country building-cache rebuild (1086 regions)", RUNS_MED, Callable(self, "_b_building_cache")],
		["C09", "CPU: combat event visualization (flash + floating text + status)", RUNS_MED, Callable(self, "_b_combat_event")],
		["C10", "CPU: floating combat text spawn", RUNS_MED, Callable(self, "_b_floating_text")],
		["C11", "CPU: small pipeline tick delta=0.05 (no events fire)", RUNS_LIGHT, Callable(self, "_b_tick_small")],
		# USER — 2D plan
		["U18", "USER: enter 2D plan mode (geometry + 1086-region subnational build)", RUNS_HEAVY, Callable(self, "_b_enter_2d")],
		["U19", "USER: 2D vector geometry rebuild (201 countries, meridian splits, triangulation)", RUNS_HEAVY, Callable(self, "_b_2d_geometry")],
		["U20", "USER: 2D hover pick over OCEAN (worst case)", RUNS_MED, Callable(self, "_b_2d_pick_ocean")],
		["U21", "USER: 2D hover pick over LAND, alternating", RUNS_MED, Callable(self, "_b_2d_pick_land")],
		["U22", "USER: 2D subnational pick (parent-scoped)", RUNS_MED, Callable(self, "_b_2d_sub_pick")],
		["U23", "USER: 2D palette refresh (201 colors + texture upload)", RUNS_MED, Callable(self, "_b_2d_colors")],
		["U24", "USER: 2D highlight border-mesh build (hover + selected)", RUNS_MED, Callable(self, "_b_2d_highlight_build")],
		["U25", "USER: 2D screen-space text overlay draw (region names + troops + capitals)", RUNS_MED, Callable(self, "_b_2d_overlay_draw")],
		["U26", "USER: 2D graticule draw", RUNS_MED, Callable(self, "_b_2d_graticule")],
		["U27", "USER: 2D pan/zoom frame (_process logic)", RUNS_MED, Callable(self, "_b_2d_pan_frame")],
		["U28", "USER: 2D combat layer draw (arrows + pulse borders)", RUNS_MED, Callable(self, "_b_2d_combat_draw")],
		["U29", "USER: exit 2D plan mode (instant)", RUNS_HEAVY, Callable(self, "_b_exit_2d")],
		["U30", "USER: label flush after re-entering 3D", RUNS_MED, Callable(self, "_b_flush_after_exit")],
		# CPU — map_2d overlay frame (runs whenever flashes/operations are active)
		["C12", "CPU: map_2d overlay frame (active flash + operations tick)", RUNS_MED, Callable(self, "_b_map2d_frame")],
	]

# ── Helpers ──

func _time_call(c: Callable) -> int:
	var t0 := Time.get_ticks_usec()
	c.call()
	return Time.get_ticks_usec() - t0

func _first_neutral() -> String:
	var countries: Dictionary = _gs.get("countries")
	for code: String in countries.keys():
		if str(countries[code]["owner"]) == "neutral":
			return code
	return ""

func _sub_of_start() -> String:
	var subs: Dictionary = _gs.get("subnational_regions")
	for code: String in subs.keys():
		if str(subs[code].get("parent_country", "")) == _start_code:
			return code
	return ""

# ── USER: 3D globe benches ──

func _b_gvm_frame() -> void:
	var gvm: Node = _main.get("globe_vector_map")
	var m2d: Node = _main.get("map_2d")
	var codes: Array = _gs.get("countries").keys()
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		# Alternate hovered country so gvm's per-frame change detection fires every frame
		m2d.set("hovered_country_id", str(codes[i % codes.size()]))
		var t0 := Time.get_ticks_usec()
		gvm.call("_process", 0.016)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U00", "3D frame: globe hover check + palette/highlight rebuild", RUNS_MED, best, total)

func _b_main_idle() -> void:
	# Flush pending label state once so the idle path is measured cleanly
	_main.call("_process_dirty_labels")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		_main.call("_process", 0.0)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U01", "3D frame: main idle (camera still)", RUNS_MED, best, total)

func _b_main_rotating() -> void:
	var cam_ctrl: Node = _main.get("camera_controller")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var rot: Vector3 = cam_ctrl.get("rotation")
		rot.y += 0.004
		cam_ctrl.set("rotation", rot)
		var t0 := Time.get_ticks_usec()
		_main.call("_process", 0.0)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U02", "3D frame: main while globe rotating", RUNS_MED, best, total)

func _b_labels_full_dirty() -> void:
	var labels: Dictionary = _main.get("country_labels")
	var dirty: Dictionary = _main.get("dirty_country_labels")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		for code in labels.keys():
			dirty[code] = true
		_main.set("_dirty_labels_pending_flush", true)
		_main.set("_last_label_cam_local_pos", Vector3(9999.0, 9999.0, 9999.0))
		var t0 := Time.get_ticks_usec()
		_main.call("_update_labels_and_dirty")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U03", "3D: label cull + text refresh, all dirty", RUNS_MED, best, total)

func _b_labels_cam_move() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		_main.set("_dirty_labels_pending_flush", false)
		_main.set("_last_label_cam_local_pos", Vector3(9999.0, 9999.0, 9999.0))
		var t0 := Time.get_ticks_usec()
		_main.call("_update_labels_and_dirty")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U04", "3D: label visibility cull only (camera moved)", RUNS_MED, best, total)

func _b_capitals_overlay() -> void:
	if _main.get("_capital_labels_container") == null:
		_report("U05", "3D: capitals overlay (container missing - skipped)", 1, 0, 0)
		return
	var sel: Array = _main.get("selected_countries")
	if sel.is_empty():
		sel.append(_start_code)
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		_main.set("_cap_overlay_dirty", true)
		var t0 := Time.get_ticks_usec()
		_main.call("_update_globe_capitals_overlay")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U05", "3D: capitals overlay update", RUNS_MED, best, total)

func _b_building_labels_refresh() -> void:
	# Build fortifications in up to 24 regions of the start country, then refresh globe icons
	var subs: Dictionary = _gs.get("subnational_regions")
	var built := 0
	for region_code in subs.keys():
		if built >= 24:
			break
		var r: Dictionary = subs[region_code]
		if str(r.get("parent_country", "")) != _start_code:
			continue
		_gs.call("increment_region_building", str(region_code), "fortification")
		built += 1
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		_main.call("refresh_building_labels")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U06", "3D: building labels refresh (built=" + str(built) + ")", RUNS_MED, best, total)

func _b_building_labels_cull() -> void:
	if _main.get("_building_labels").is_empty():
		_report("U07", "3D: building labels cull (no labels built - skipped)", 1, 0, 0)
		return
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		_main.set("_building_labels_dirty", true)
		var t0 := Time.get_ticks_usec()
		_main.call("_update_building_labels_overlay")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U07", "3D: building labels cull pass", RUNS_MED, best, total)

func _b_pick_ocean() -> void:
	var m2d: Node = _main.get("map_2d")
	var ocean_px: Vector2 = m2d.call("to_pixel", Vector2(-150.0, 10.0))
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		# Beat both caches so every query does the full worst-case scan
		m2d.set("_last_query_pixel", Vector2(-9999.0, -9999.0))
		m2d.set("_last_query_result", "")
		var t0 := Time.get_ticks_usec()
		m2d.call("get_country_at_pixel", ocean_px)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U08", "3D: hover pick over ocean (full scan)", RUNS_MED, best, total)

func _b_pick_land_alt() -> void:
	var m2d: Node = _main.get("map_2d")
	var countries: Dictionary = _gs.get("countries")
	var codes: Array = [_start_code, _neighbor_code]
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var c: String = str(codes[i % 2])
		var px: Vector2 = m2d.call("to_pixel", countries[c]["center_2d"])
		m2d.set("_last_query_pixel", Vector2(-9999.0, -9999.0))
		var t0 := Time.get_ticks_usec()
		m2d.call("get_country_at_pixel", px)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U09", "3D: hover pick over land (alternating)", RUNS_MED, best, total)

func _b_sub_build() -> void:
	var m2d: Node = _main.get("map_2d")
	var sub_code := _sub_of_start()
	if sub_code == "":
		_report("U10", "3D: subnational build (no sub region for start - skipped)", 1, 0, 0)
		return
	var px: Vector2 = m2d.call("to_pixel", _gs.get("subnational_regions")[sub_code]["center_2d"])
	m2d.set("hovered_country_id", _start_code)
	# Force the chunked scaled-polygon build, drive it to completion (as _process does each
	# frame), and measure the total streamed cost + chunk count (RENDER_PROFILE.md sources 2-3 fix).
	m2d.set("_subnational_scaled_ready", false)
	m2d.set("_sub_scaled_building", false)
	m2d.set("_last_sub_query_pixel", Vector2(-9999.0, -9999.0))
	m2d.set("_last_sub_query_result", "")
	var t0 := Time.get_ticks_usec()
	m2d.call("_ensure_subnational_scaled")
	var chunks := 0
	while not bool(m2d.get("_subnational_scaled_ready")) and chunks < 500:
		m2d.call("_sub_scaled_process_chunk")
		chunks += 1
	var dt := Time.get_ticks_usec() - t0
	_report("U10", "3D: subnational streamed build (" + str(chunks) + " chunks) + first pick", 1, dt, dt)
	m2d.call("get_subnational_region_at_pixel", px)

func _b_sub_query() -> void:
	var m2d: Node = _main.get("map_2d")
	var sub_code := _sub_of_start()
	if sub_code == "" or not bool(m2d.get("_subnational_scaled_ready")):
		_report("U11", "3D: subnational query (build missing - skipped)", 1, 0, 0)
		return
	var px: Vector2 = m2d.call("to_pixel", _gs.get("subnational_regions")[sub_code]["center_2d"])
	m2d.set("hovered_country_id", _start_code)
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		m2d.set("_last_sub_query_pixel", Vector2(-9999.0, -9999.0))
		m2d.set("_last_sub_query_result", "")
		var t0 := Time.get_ticks_usec()
		m2d.call("get_subnational_region_at_pixel", px)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U11", "3D: subnational pick query (parent-scoped)", RUNS_MED, best, total)

func _b_hover_chain() -> void:
	var m2d: Node = _main.get("map_2d")
	var gvm: Node = _main.get("globe_vector_map")
	var codes: Array = _gs.get("countries").keys()
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		m2d.set("hovered_country_id", str(codes[(i + 1) % codes.size()]))
		var t0 := Time.get_ticks_usec()
		m2d.call("queue_highlight_redraw")
		_main.call("update_hud")
		gvm.call("rebuild_if_needed")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U12", "3D: hover-change redraw chain", RUNS_MED, best, total)

func _b_select_neutral() -> void:
	var neutral := _first_neutral()
	if neutral == "":
		_report("U13", "USER: select neutral (none left - skipped)", 1, 0, 0)
		return
	var m2d: Node = _main.get("map_2d")
	var sel: Array = _main.get("selected_countries")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		sel.clear()
		m2d.call("set_selected_countries", [])
		var t0 := Time.get_ticks_usec()
		_main.call("select_country", neutral)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U13", "USER: select neutral country", RUNS_MED, best, total)

func _b_start_operation() -> void:
	# Second attack click against a different neighbour (exercises start_multi_operation
	# + label updates + floating text). Cooldown is NOT checked here (UI gates that).
	var nbrs: Array = _gr.call("get_neighbors", _start_code)
	var tgt := _target_code
	for n in nbrs:
		if str(n) != _target_code:
			tgt = str(n)
			break
	var best := 1e18
	var total := 0
	for i in RUNS_HEAVY:
		var t0 := Time.get_ticks_usec()
		_main.call("start_operation", [_start_code], tgt)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U14", "USER: launch attack (start_operation)", RUNS_HEAVY, best, total)

func _b_globe_geometry() -> void:
	var gvm: Node = _main.get("globe_vector_map")
	var best := 1e18
	var total := 0
	for i in RUNS_HEAVY:
		gvm.set("_geometry_dirty", true)
		gvm.set("_build_restart", true) # force a fresh streamed rebuild
		var t0 := Time.get_ticks_usec()
		var steps := 0
		var worst_step := 0
		while steps == 0 or bool(gvm.get("_building")):
			var s0 := Time.get_ticks_usec()
			gvm.call("rebuild_if_needed")
			worst_step = maxi(worst_step, Time.get_ticks_usec() - s0)
			steps += 1
			if steps > 1000:
				break
		var elapsed := Time.get_ticks_usec() - t0
		best = mini(best, elapsed)
		total += elapsed
		print("PROFILE_NOTE U15 streamed_steps=", steps, " worst_step_us=", worst_step, " total_us=", elapsed)
	_report("U15", "3D: globe rebuild streamed (see NOTE worst step)", RUNS_HEAVY, best, total)

func _b_split_cleanup() -> void:
	var m2d: Node = _main.get("map_2d")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		m2d.call("scale_polygons")
		_main.call("_sync_split_map_cleanup")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U16", "CPU: polygon rescale + split cleanup", RUNS_MED, best, total)

func _b_v05() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_main.call("_update_v05_visuals")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U17", "3D: starfield/light uniform update", RUNS_LIGHT, best, total)

# ── CPU benches ──

func _b_vision_cold() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		_gr.call("invalidate_vision_cache")
		var t0 := Time.get_ticks_usec()
		_gr.call("get_visible_countries", "player")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C01", "CPU: fog-of-war vision cold rebuild", RUNS_MED, best, total)

func _b_vision_hot() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_gr.call("get_visible_countries", "player")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C02", "CPU: fog-of-war vision cache hit", RUNS_LIGHT, best, total)

func _b_tick_forced() -> void:
	var t0 := Time.get_ticks_usec()
	var tick: Dictionary = _gr.call("process_game_tick", 1.05)
	var dt := Time.get_ticks_usec() - t0
	_grown_from_tick = tick.get("grown_regions", [])
	print("PROFILE_NOTE C03 grown=", _grown_from_tick.size(),
		" ai_attacks=", tick.get("ai_attacks", []).size(),
		" finished_ops=", tick.get("finished_operations", []).size(),
		" canceled_ops=", tick.get("canceled_operations", []).size())
	_report("C03", "CPU: forced tick (growth + AI + ops)", 1, dt, dt)

func _b_growth_flush() -> void:
	if _grown_from_tick.is_empty():
		_report("C04", "CPU: growth flush (no grown regions - skipped)", 1, 0, 0)
		return
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		for code in _grown_from_tick:
			_main.call("update_country_label", str(code))
		var t0 := Time.get_ticks_usec()
		_main.call("_process_dirty_labels")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C04", "CPU: growth label flush (" + str(_grown_from_tick.size()) + " regions)", RUNS_MED, best, total)

func _b_leaderboard() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_hud.call("update_leaderboard")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C05", "CPU: leaderboard update", RUNS_LIGHT, best, total)

func _b_update_hud() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_main.call("update_hud")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C06", "CPU: update_hud full", RUNS_LIGHT, best, total)

func _b_incomes() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_gs.call("update_faction_incomes")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C07", "CPU: faction income recalc", RUNS_LIGHT, best, total)

func _b_building_cache() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		_gs.call("mark_buildings_dirty")
		var t0 := Time.get_ticks_usec()
		_gs.call("get_country_building_levels", _start_code)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C08", "CPU: building cache rebuild (1086 regions)", RUNS_MED, best, total)

func _b_combat_event() -> void:
	var m2d: Node = _main.get("map_2d")
	var event := {
		"sources": [{"code": _start_code, "force": 10}],
		"target_code": _target_code,
		"attacker_faction": "player",
		"defender_faction": str(_gs.get("countries")[_target_code]["owner"]),
		"is_reinforcement": false,
		"conquered": false,
		"attack_force": 10,
	}
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		_main.call("_visualize_multi_combat_event", event)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
		# flash_country re-enables map_2d processing; refreeze for clean benches
		m2d.set_process(false)
	_report("C09", "CPU: combat event visualization", RUNS_MED, best, total)

func _b_floating_text() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		_main.call("spawn_floating_text", _start_code, "-10", Color(1.0, 0.3, 0.2))
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C10", "CPU: floating combat text spawn", RUNS_MED, best, total)

func _b_tick_small() -> void:
	var best := 1e18
	var total := 0
	for i in RUNS_LIGHT:
		var t0 := Time.get_ticks_usec()
		_gr.call("process_game_tick", 0.05)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("C11", "CPU: small pipeline tick (no events)", RUNS_LIGHT, best, total)

# ── USER: 2D plan benches ──

func _b_enter_2d() -> void:
	var ll: Vector2 = _main.call("_get_3d_camera_lon_lat")
	var t0 := Time.get_ticks_usec()
	_main.call("enter_2d_plan_mode", ll, 1.2, 0.9, 0.8)
	var dt := Time.get_ticks_usec() - t0
	_report("U18", "USER: enter 2D plan mode (geometry + subnational build)", 1, dt, dt)

func _b_2d_geometry() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var warm_best := 1e18
	var cold_best := 1e18
	for i in RUNS_HEAVY:
		# Conquest path: per-country cache warm, nothing changed (assembly only).
		var t0 := Time.get_ticks_usec()
		vm.call("build_vector_geometry")
		warm_best = mini(warm_best, Time.get_ticks_usec() - t0)
		# Reference: cold rebuild (cache cleared -> all 201 countries recomputed).
		var saved: Dictionary = (vm.get("_country_geo_cache") as Dictionary).duplicate()
		vm.set("_country_geo_cache", {})
		var t1 := Time.get_ticks_usec()
		vm.call("build_vector_geometry")
		cold_best = mini(cold_best, Time.get_ticks_usec() - t1)
		vm.set("_country_geo_cache", saved)
	print("PROFILE_NOTE U19 warm_us=", warm_best, " cold_us=", cold_best,
		" speedup=", snappedf(float(cold_best) / maxf(1.0, float(warm_best)), 0.1))
	_report("U19", "USER: 2D geometry rebuild (warm per-country cache)", RUNS_HEAVY, warm_best, warm_best * RUNS_HEAVY)

func _b_2d_pick_ocean() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var ocean: Vector2 = vm.call("lon_lat_to_mercator", -150.0, 10.0)
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		vm.set("_last_pick_country", "")
		var t0 := Time.get_ticks_usec()
		vm.call("get_country_at_mercator", ocean)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U20", "USER: 2D hover pick over ocean (full scan)", RUNS_MED, best, total)

func _b_2d_pick_land() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var countries: Dictionary = _gs.get("countries")
	var codes: Array = [_start_code, _neighbor_code]
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var c: String = str(codes[i % 2])
		var merc: Vector2 = vm.call("lon_lat_to_mercator", countries[c]["center_2d"].x, countries[c]["center_2d"].y)
		var t0 := Time.get_ticks_usec()
		vm.call("get_country_at_mercator", merc)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U21", "USER: 2D hover pick over land (alternating)", RUNS_MED, best, total)

func _b_2d_sub_pick() -> void:
	var vm: Node = _main.get("vector_map_2d")
	# U19 cleared the subnational cache; rebuild it once outside the measured window
	vm.call("_ensure_subnational_built")
	var sub_code := _sub_of_start()
	if sub_code == "":
		_report("U22", "USER: 2D sub pick (no sub region - skipped)", 1, 0, 0)
		return
	var pos: Vector2 = vm.get("sub_merc_center")[sub_code]
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		vm.set("_last_pick_sub", "")
		var t0 := Time.get_ticks_usec()
		vm.call("get_subnational_at_mercator", pos, _start_code)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U22", "USER: 2D subnational pick (parent-scoped)", RUNS_MED, best, total)

func _b_2d_colors() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		vm.call("_refresh_colors")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U23", "USER: 2D palette refresh", RUNS_MED, best, total)

func _b_2d_highlight_build() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var m2d: Node = _main.get("map_2d")
	m2d.set("hovered_country_id", _neighbor_code)
	m2d.set("selected_countries_ids", [_start_code])
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		# Drop the border-mesh cache so each iteration pays the ribbon-build cost
		vm.set("_country_border_meshes", {})
		var t0 := Time.get_ticks_usec()
		vm.call("_sync_highlight_meshes", 1.2)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U24", "USER: 2D highlight border-mesh build", RUNS_MED, best, total)

func _b_2d_overlay_draw() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var overlay: Node = vm.get("_overlay_control")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		overlay.call("_draw")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U25", "USER: 2D text overlay draw", RUNS_MED, best, total)

func _b_2d_graticule() -> void:
	# _draw_static_borders lives on the VectorMap2D script (connected to the child node's
	# draw signal), so it must be invoked on vm, not on _static_borders_node.
	var vm: Node = _main.get("vector_map_2d")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		vm.call("_draw_static_borders")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U26", "USER: 2D graticule draw", RUNS_MED, best, total)

func _b_2d_pan_frame() -> void:
	var vm: Node = _main.get("vector_map_2d")
	var cam: Camera2D = vm.get("camera_2d")
	var best := 1e18
	var total := 0
	var z := 1.2
	for i in RUNS_MED:
		var tp: Vector2 = vm.get("target_pos")
		tp += Vector2(40.0, 10.0)
		vm.set("target_pos", tp)
		z += 0.01
		vm.set("target_zoom", z)
		cam.zoom = Vector2(z, z)
		var t0 := Time.get_ticks_usec()
		vm.call("_process", 0.016)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U27", "USER: 2D pan/zoom frame logic", RUNS_MED, best, total)

func _b_2d_combat_draw() -> void:
	# _draw_combat lives on the VectorMap2D script (connected to the child node's draw
	# signal), so it must be invoked on vm, not on _combat_node.
	var vm: Node = _main.get("vector_map_2d")
	var ops: Array = _gr.get("active_operations")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		vm.call("_draw_combat")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	print("PROFILE_NOTE U28 active_ops=", ops.size())
	_report("U28", "USER: 2D combat layer draw", RUNS_MED, best, total)

func _b_exit_2d() -> void:
	var t0 := Time.get_ticks_usec()
	_main.call("exit_2d_plan_mode", Vector2(10.0, 20.0), false, true)
	var dt := Time.get_ticks_usec() - t0
	_report("U29", "USER: exit 2D plan mode (instant)", 1, dt, dt)

func _b_flush_after_exit() -> void:
	var labels: Dictionary = _main.get("country_labels")
	var dirty: Dictionary = _main.get("dirty_country_labels")
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		for code in labels.keys():
			dirty[code] = true
		_main.set("_dirty_labels_pending_flush", true)
		_main.set("_last_label_cam_local_pos", Vector3(9999.0, 9999.0, 9999.0))
		var t0 := Time.get_ticks_usec()
		_main.call("_update_labels_and_dirty")
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	_report("U30", "USER: label flush after 3D re-entry", RUNS_MED, best, total)

func _b_map2d_frame() -> void:
	var m2d: Node = _main.get("map_2d")
	# A long flash keeps map_2d processing active for the whole bench
	m2d.call("flash_country", _start_code, Color(1.0, 0.0, 0.0, 1.0), 5.0)
	var best := 1e18
	var total := 0
	for i in RUNS_MED:
		var t0 := Time.get_ticks_usec()
		m2d.call("_process", 0.016)
		var dt := Time.get_ticks_usec() - t0
		best = mini(best, dt)
		total += dt
	m2d.set_process(false)
	_report("C12", "CPU: map_2d overlay frame (flash + ops)", RUNS_MED, best, total)