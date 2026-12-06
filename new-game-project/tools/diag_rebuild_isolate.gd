extends SceneTree
## Isolates the three globe rebuild paths (reuse-only, nudge/cache-miss, full) with timing,
## logging progress to a file with explicit flush so stdout buffering can't hide progress.
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_rebuild_isolate.gd

var _main: Node = null
var _gs: Node = null
var _gvm: Node = null
var _frames := 0
var _pf: FileAccess = null
var _progress_path := "E:/Projects/idk-demo/cv_progress.txt"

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
		_pf.store_line("ISOLATE_START")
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
		if _gs == null or _gs.get("countries").is_empty():
			return false
	if _gvm == null:
		_gvm = _main.get("globe_vector_map")
		var land_mi: MeshInstance3D = _gvm.get("_land_mi") if _gvm else null
		if _gvm == null or land_mi == null or land_mi.mesh == null:
			return false
		_p("BOOT_OK countries=" + str(_gs.get("countries").size()))

		# Path 1: reuse-only rebuild (cache fully populated from boot, nothing changed).
		var t0 := Time.get_ticks_usec()
		_gvm.call("_build_all_country_geometry")
		_p("REBUILD_REUSE_DONE us=" + str(Time.get_ticks_usec() - t0))

		# Path 2: nudge one vertex -> one cache miss -> recompute one country.
		var countries: Dictionary = _gs.get("countries")
		var code: String = countries.keys()[0]
		var polys: Array = countries[code]["polygons"]
		var moved: PackedVector2Array = polys[0].duplicate()
		moved[0] = moved[0] + Vector2(0.001, 0.001)
		polys[0] = moved
		countries[code]["polygons"] = polys
		_p("NUDGED " + code)
		t0 = Time.get_ticks_usec()
		_gvm.call("_build_all_country_geometry")
		_p("REBUILD_NUDGE_DONE us=" + str(Time.get_ticks_usec() - t0))

		# Path 3: full rebuild (cache cleared -> everything recomputed).
		_gvm.set("_geo_cache", {})
		t0 = Time.get_ticks_usec()
		_gvm.call("_build_all_country_geometry")
		_p("REBUILD_FULL_DONE us=" + str(Time.get_ticks_usec() - t0))

		_p("ISOLATE_DONE")
		quit(0)
		return true
	return true