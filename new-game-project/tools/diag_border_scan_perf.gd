extends SceneTree
## Profiles the interior-border-edge scan added in 2.0.0-alpha.31 (merged-split-line fix).
## The scan (_collect_interior_border_edges) runs inside _build_all_country_geometry() for
## every country that stores more than one polygon. This probe times (a) that scan across all
## multi-polygon countries and (b) the full globe geometry rebuild, so the scan's overhead can
## be judged against the work it is added to. Uses the real 201-country dataset.
## NOTE: a -s SceneTree script compiles before autoloads register, so GameState is reached via
## the node tree (root.get_node) rather than as a global identifier.
## Run: godot --path new-game-project -s res://tools/diag_border_scan_perf.gd

class FakeMap2D extends Node2D:
	var show_subdivisions := false
	var hovered_country_id := ""
	var hovered_subnational_id := ""
	var selected_countries_ids: Array = []
	var active_flashes := {}

const RUNS := 4

var _phase := 0
var _gvm: Node = null
var _fake: Node2D = null
var _ov_tex: Texture2D = null

func _initialize() -> void:
	var gvm_node := Node3D.new()
	gvm_node.name = "GlobeVectorMap"
	gvm_node.set_script(load("res://scenes/globe_vector_map.gd"))
	root.add_child(gvm_node)
	_gvm = gvm_node
	_fake = FakeMap2D.new()
	root.add_child(_fake)
	var ov_img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	ov_img.fill(Color(0, 0, 0, 0))
	_ov_tex = ImageTexture.create_from_image(ov_img)

func _process(_delta: float) -> bool:
	if _phase == 0:
		var gs: Node = root.get_node_or_null("GameState")
		if gs == null or gs.get("countries").is_empty():
			return false
		var main_node := Node.new()
		root.add_child(main_node)
		_gvm.call("setup", main_node, _fake, Vector3(0.5, 0.7, 0.5).normalized(), _ov_tex)
		_phase = 1
		return false
	if _phase == 1:
		var gs: Node = root.get_node("GameState")
		var countries: Dictionary = gs.get("countries")
		var multi := 0
		var multi_polys := 0
		for code in countries:
			var polys: Array = countries[code].get("polygons", [])
			if polys.size() > 1:
				multi += 1
				multi_polys += polys.size()
		# (a) interior-edge scan over all multi-polygon countries (best of RUNS).
		var scan_best := 1e18
		for _r in RUNS:
			var t0 := Time.get_ticks_usec()
			for code in countries:
				var polys: Array = countries[code].get("polygons", [])
				if polys.size() > 1:
					_gvm.call("_collect_interior_border_edges", polys, code)
			scan_best = mini(scan_best, Time.get_ticks_usec() - t0)
		# (b) full geometry rebuild (best of RUNS).
		var build_best := 1e18
		for _r in RUNS:
			var t0 := Time.get_ticks_usec()
			_gvm.call("_build_all_country_geometry")
			build_best = mini(build_best, Time.get_ticks_usec() - t0)
		print("PERF countries=", countries.size(), " multi_poly_countries=", multi, " multi_polygons=", multi_polys)
		print("PERF scan_best_us=", scan_best, " build_best_us=", build_best)
		quit(0)
		return false
	return false