extends SceneTree
## Verification tool for the _sync_split_map_cleanup guard (RENDER_PROFILE.md source 4 fix).
##
## Check 1 (no splits): pixel-cache size == countries size -> cleanup must NOT mark the
##          globe geometry dirty (skips the redundant ~1.3 s rebuild).
## Check 2 (split state): pixel cache carries an extra split entry (the state left behind
##          by restore_base_countries(), which erases children from GameState.countries
##          but not from map_2d's caches) -> cleanup must resync via scale_polygons
##          (stale entry dropped) AND mark the globe geometry dirty.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_split_cleanup_fix.gd
## Prints CHECKFIX_PASS or CHECKFIX_FAIL (exit 0 / 1).

var _main: Node = null
var _gs: Node = null
var _frames := 0
var _ok := true

func _initialize() -> void:
	print("CHECKFIX_START")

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
	if _frames < 6:
		return false
	_run_checks()
	quit(0 if _ok else 1)
	return true

func _run_checks() -> void:
	var m2d: Node = _main.get("map_2d")
	var gvm: Node = _main.get("globe_vector_map")
	var countries_size: int = _gs.get("countries").size()

	# Check 1: no split state — sizes match, cleanup must not mark globe dirty
	gvm.set("_geometry_dirty", false)
	_main.call("_sync_split_map_cleanup")
	var dirty1: bool = bool(gvm.get("_geometry_dirty"))
	print("CHECK1 no-split cleanup -> gvm_dirty=", dirty1, " (expect false)")
	if dirty1:
		_ok = false

	# Check 2: split state — pixel cache carries an extra entry
	var cache: Dictionary = m2d.get("country_polygons_scaled")
	cache["__TEST_SPLIT__"] = []
	gvm.set("_geometry_dirty", false)
	_main.call("_sync_split_map_cleanup")
	var dirty2: bool = bool(gvm.get("_geometry_dirty"))
	var resynced: bool = cache.size() == countries_size
	print("CHECK2 split-state cleanup -> gvm_dirty=", dirty2, " (expect true) resynced=", resynced,
		" (expect true) cache=", cache.size(), " countries=", countries_size)
	if not dirty2 or not resynced:
		_ok = false

	print("CHECKFIX_", "PASS" if _ok else "FAIL")