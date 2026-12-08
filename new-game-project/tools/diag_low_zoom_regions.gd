extends SceneTree
## Regression probe for the zoomed-out owned/pinned region overlay (2D Plan).
##
## Verifies:
##  1. default: at low zoom the full subnational chunk layer is hidden but the player-owned
##     country's region overlay is shown;
##  2. a foreign country is NOT shown by default;
##  3. Regions toggle OFF hides the overlay (unless a country is pinned);
##  4. Shift-pin adds a foreign country's overlay, unpin removes it;
##  5. build mode (Regional Construction Hub open) force-shows the owned overlay;
##  6. zooming back in hides the overlay and shows the full chunk layer.
##
## Run: godot --headless --path new-game-project -s res://tools/diag_low_zoom_regions.gd
## Prints LOWZOOM_PASS / LOWZOOM_FAIL (exit 0 / 1).

const MAX_FRAMES := 600
const MAX_CHUNK_CALLS := 4000
const LOW_ZOOM := 0.06

var _main: Node = null
var _gs: Node = null
var _vm: Node = null
var _hud: Node = null
var _frames := 0
var _checks := 0
var _failures := 0
var _start_code := ""
var _foreign_code := ""

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames > MAX_FRAMES:
		print("LOWZOOM|TIMEOUT")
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
		if _gs == null or (_gs.get("countries") as Dictionary).is_empty():
			return false
		_vm = _main.get("vector_map_2d")
		_hud = _main.get("hud")
		if _vm == null or _hud == null:
			_expect(false, "main exposes vector_map_2d + hud")
			_finish()
			return true
		_run()
		_finish()
		return true
	return false

func _run() -> void:
	_claim_start_country()
	_gs.set("current_phase", "playing")
	var m2d: Node = _main.get("map_2d")
	m2d.set("show_subdivisions", true)
	_vm.set("is_active", true)
	_vm.call("build_vector_geometry")
	_vm.call("_update_zoom_shader_uniforms", 1.0)
	_drive_vector(MAX_CHUNK_CALLS)
	_expect(bool(_vm.get("_subnational_built")), "subnational layer built")
	_pick_foreign_country()
	_expect(_start_code != "" and _foreign_code != "", "found player + foreign countries")

	# End-to-end Shift+left-click input path (not just the toggle method).
	var foreign_point := _foreign_point()
	var cam: Camera2D = _vm.get("camera_2d")
	cam.zoom = Vector2(1.3, 1.3)
	cam.position = foreign_point
	var vp_size := root.get_visible_rect().size
	var shift_click := InputEventMouseButton.new()
	shift_click.button_index = MOUSE_BUTTON_LEFT
	shift_click.pressed = true
	shift_click.shift_pressed = true
	shift_click.position = vp_size * 0.5
	shift_click.global_position = shift_click.position
	_vm.call("_unhandled_input", shift_click)
	var pins: Dictionary = _vm.get("_pinned_region_countries")
	_expect(pins.has(_foreign_code), "shift+left-click input pins the foreign country")
	_vm.call("_unhandled_input", shift_click)
	_expect(not pins.has(_foreign_code), "shift+left-click input unpins it again")

	_set_zoom(LOW_ZOOM)
	_expect(not bool(_vm.get("_sub_borders_mesh_instance").get("visible")),
		"full subnational chunk layer hidden at low zoom")
	_expect(bool(_vm.get("_low_zoom_region_root").get("visible")),
		"owned region overlay visible at low zoom by default")
	var owned_mi: MeshInstance2D = _overlay_mi(_start_code)
	_expect(owned_mi != null and owned_mi.visible and owned_mi.mesh != null,
		"player country has a visible region overlay mesh")
	_expect(_overlay_mi(_foreign_code) == null or not _overlay_mi(_foreign_code).visible,
		"foreign country is not shown by default")

	_vm.call("set_show_owned_regions_at_low_zoom", false)
	_expect(not bool(_vm.get("_low_zoom_region_root").get("visible")),
		"Regions toggle OFF hides the owned overlay")
	_expect(not _overlay_mi(_start_code).visible if _overlay_mi(_start_code) != null else true,
		"owned overlay mesh hidden when toggle OFF")

	var pinned: bool = _vm.call("toggle_pinned_region_country", _foreign_code)
	_expect(pinned, "shift-pin added the foreign country")
	var foreign_mi: MeshInstance2D = _overlay_mi(_foreign_code)
	_expect(foreign_mi != null and foreign_mi.visible and foreign_mi.mesh != null,
		"pinned foreign country overlay visible with Regions toggle OFF")
	_expect(not _overlay_mi(_start_code).visible if _overlay_mi(_start_code) != null else true,
		"owned overlay stays hidden while toggle OFF and foreign country pinned")

	_vm.call("set_show_owned_regions_at_low_zoom", true)
	_expect(bool(_vm.get("_low_zoom_region_root").get("visible")),
		"owned overlay returns when toggle is back ON")

	_vm.call("set_show_owned_regions_at_low_zoom", false)
	_hud.set("buildings_visible", true)
	_vm.call("_update_low_zoom_region_overlay", LOW_ZOOM)
	_expect(bool(_vm.get("_low_zoom_region_root").get("visible")),
		"build hub open force-shows the owned overlay")
	_expect(_overlay_mi(_start_code) != null and _overlay_mi(_start_code).visible,
		"owned overlay mesh visible in build mode")
	_hud.set("buildings_visible", false)

	var unpinned: bool = _vm.call("toggle_pinned_region_country", _foreign_code)
	_expect(not unpinned, "shift-toggle removed the foreign pin")

	_set_zoom(1.3)
	_expect(not bool(_vm.get("_low_zoom_region_root").get("visible")),
		"overlay hidden at country zoom")
	_expect(bool(_vm.get("_sub_borders_mesh_instance").get("visible")),
		"full subnational chunk layer visible at country zoom")
	print("LOWZOOM|owned=", _start_code, "|foreign=", _foreign_code,
		"|owned_verts=", _mesh_verts(_overlay_mi(_start_code)),
		"|foreign_verts=", _mesh_verts(_overlay_mi(_foreign_code)))

func _claim_start_country() -> void:
	_main.call("start_selection_phase")
	for code: String in (_gs.get("countries") as Dictionary).keys():
		_start_code = code
		break
	_main.call("claim_starting_country", _start_code)

func _pick_foreign_country() -> void:
	for code: String in (_gs.get("countries") as Dictionary).keys():
		if code == _start_code:
			continue
		var owner: String = String((_gs.get("countries") as Dictionary)[code].get("owner", ""))
		if owner == "player":
			continue
		if (_vm.get("sub_by_parent") as Dictionary).has(code):
			_foreign_code = code
			return

func _foreign_point() -> Vector2:
	for region_code in (_vm.get("sub_by_parent") as Dictionary).get(_foreign_code, []):
		return (_vm.get("sub_merc_center") as Dictionary)[region_code]
	return Vector2.ZERO

func _set_zoom(z: float) -> void:
	var cam: Camera2D = _vm.get("camera_2d")
	cam.zoom = Vector2(z, z)
	cam.position = Vector2.ZERO
	_vm.call("_update_zoom_shader_uniforms", z)
	_vm.call("_update_low_zoom_region_overlay", z)

func _drive_vector(limit: int) -> int:
	var calls := 0
	while bool(_vm.get("_sub_building")) and calls < limit:
		_vm.call("_sub_process_chunk")
		calls += 1
	return calls

func _overlay_mi(code: String) -> MeshInstance2D:
	return (_vm.get("_low_zoom_region_meshes") as Dictionary).get(code)

func _mesh_verts(mi: MeshInstance2D) -> int:
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return 0
	var arr: Array = mi.mesh.surface_get_arrays(0)
	return (arr[Mesh.ARRAY_VERTEX] as PackedVector2Array).size()

func _expect(cond: bool, what: String) -> void:
	_checks += 1
	if cond:
		print("LOWZOOM|PASS|", what)
	else:
		_failures += 1
		print("LOWZOOM|FAIL|", what)

func _finish() -> void:
	var ok := _failures == 0
	print("LOWZOOM|checks=", _checks, "|failures=", _failures)
	print("LOWZOOM_" + ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
