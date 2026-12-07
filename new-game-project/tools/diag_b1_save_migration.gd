extends SceneTree

## diag_b1_save_migration.gd — B1 save compatibility probe.
##
## Checks:
##   1. A pre-V11 save whose `subnational_buildings` uses a removed region id is
##      remapped through region_id_map.json onto the merged region.
##   2. A legacy save without `manpower`/`home_faction` gets a full manpower pool
##      and current-owner home (no occupation penalty).
##
## Run with APPDATA redirected inside the workspace when user:// is sandboxed:
##   $env:APPDATA='E:\Projects\idk-demo\.appdata'
##   & $g --headless --log-file b1_save.log --path new-game-project -s res://tools/diag_b1_save_migration.gd
## Prints SAVEMIG_PASS / SAVEMIG_FAIL.

var _frames := 0
var _failures := 0


func _initialize() -> void:
	print("SAVEMIG_START")


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	var gs = root.get_node_or_null("GameState")
	if gs == null or gs.get("countries").is_empty():
		return false
	_run(gs)
	quit(0 if _failures == 0 else 1)
	return true


func _check(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS  ", label)
	else:
		_failures += 1
		print("FAIL  ", label, ("" if detail == "" else "  [" + detail + "]"))


func _run(gs) -> void:
	var old_code := ""
	var target := ""
	for old in gs.region_id_map.keys():
		var mapped := String(gs.region_id_map[old])
		if not gs.subnational_regions.has(old) and gs.subnational_regions.has(mapped):
			old_code = String(old)
			target = mapped
			break
	_check("found a removed region that maps to a live region", old_code != "")
	if old_code == "":
		print("SAVEMIG_", "PASS" if _failures == 0 else "FAIL", " failures=", _failures)
		return
	for key in gs.subnational_regions[target]["buildings"].keys():
		gs.subnational_regions[target]["buildings"][key] = 0.0
	gs.set_country_owner("USA", "player")

	var saved: bool = gs.save_game_to_slot(7)
	_check("save_game_to_slot(7)", saved)
	if not saved:
		print("SAVEMIG_FAIL failures=", _failures)
		return

	var path := "user://saves/slot_7.json"
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_check("save file readable", false)
		return
	var parsed := JSON.new()
	var parse_ok := parsed.parse(file.get_as_text()) == OK
	file.close()
	_check("save json parses", parse_ok)
	if not parse_ok:
		return
	var data: Dictionary = parsed.get_data()
	if not data.has("subnational_buildings") or not (data["subnational_buildings"] is Dictionary):
		data["subnational_buildings"] = {}
	data["subnational_buildings"][old_code] = {
		"fortification": 2.0, "industrial": 0.0, "radar": 0.0, "logistics": 0.0
	}
	# Simulate a pre-B1 save: no manpower/home_faction on a country.
	if data.get("countries", {}).has("USA"):
		data["countries"]["USA"].erase("manpower")
		data["countries"]["USA"].erase("home_faction")

	var writer := FileAccess.open(path, FileAccess.WRITE)
	if writer == null:
		_check("modified save writable", false)
		return
	writer.store_string(JSON.stringify(data))
	writer.close()

	# Simulate the in-memory state of a pre-B1 process too.
	if gs.countries.has("USA"):
		gs.countries["USA"]["home_faction"] = ""

	var loaded: bool = gs.load_game_from_slot(7)
	_check("load_game_from_slot(7)", loaded)
	_check("removed region building remapped to " + target,
		float(gs.subnational_regions[target]["buildings"].get("fortification", 0.0)) >= 2.0)

	if gs.countries.has("USA"):
		var c: Dictionary = gs.countries["USA"]
		_check("legacy manpower defaults to full pool",
			is_equal_approx(float(c.get("manpower", -1.0)), float(c.get("manpower_max", 0.0))),
			str(c.get("manpower", -1.0)) + " vs " + str(c.get("manpower_max", 0.0)))
		_check("legacy home_faction defaults to current owner",
			String(c.get("home_faction", "")) == String(c.get("owner", "")),
			String(c.get("home_faction", "")) + " vs " + String(c.get("owner", "")))

	gs.delete_save_slot(7)
	print("SAVEMIG_", "PASS" if _failures == 0 else "FAIL", " failures=", _failures)
