extends SceneTree
## Repro for the conquest-country stale-key crash (the "CHN_ai_green" error).
##
## Builds the exact state a conquest leaves behind when a split country is erased
## from GameState.countries WITHOUT its troop label being cleared (what
## restore_base_countries()/clear_game_state() do on load / new-game / MP start):
##   1. a conquest country "ZZZ_ai_green" exists and has a Label3D registered in
##      main.country_labels + a dirty flag,
##   2. the country is then erased from GameState.countries (label left stale),
##   3. the label flush runs.
## If main._real_update_country_label reads GameState.countries[code] without a
## countries.has() guard, this crashes with "Invalid access to key 'ZZZ_ai_green'".
## Prints LABELCRASH_SURVIVED + exits 0 when the stale entry is handled safely.
##
## Run: godot --headless --path new-game-project --log-file out.log -s res://tools/diag_conquest_label_crash.gd

var _main: Node = null
var _gs: Node = null
var _frames := 0
var _survived := false

func _initialize() -> void:
	print("LABELCRASH_START")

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
	_run()
	quit(0 if _survived else 1)
	return true

func _run() -> void:
	var countries: Dictionary = _gs.get("countries")
	var labels: Dictionary = _main.get("country_labels")
	var dirty: Dictionary = _main.get("dirty_country_labels")
	var fake := "ZZZ_ai_green"

	# 1. Conquest country exists (as split_country_state creates it).
	countries[fake] = {
		"id": fake, "name": "Repro Conquest", "owner": "ai_green",
		"home_faction": "ai_green", "army_strength": 5,
		"center_2d": Vector2(10.0, 50.0), "polygons": [], "bounds": [],
	}

	# 2. Register its troop label exactly as spawn_labels_for_new_country does.
	var container: Node = _main.get("globe_mesh").get_node_or_null("CountryLabels")
	var lbl := Label3D.new()
	lbl.text = "5"
	if container:
		container.add_child(lbl)
	labels[fake] = lbl
	(_main.get("_label_normals") as Dictionary)[fake] = Vector3(0.0, 1.0, 0.0)
	dirty[fake] = true
	_main.set("_dirty_labels_pending_flush", true)
	print("stale label registered=", labels.has(fake))

	# 3. Erase the country from GameState.countries but leave the label stale
	#    (restore_base_countries() / clear_game_state() behavior, no label cleanup).
	countries.erase(fake)

	# 4. Flush labels. An unguarded countries[fake] read crashes here.
	_main.call("_update_labels_and_dirty")

	_survived = true
	print("LABELCRASH_SURVIVED")