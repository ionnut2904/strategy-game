extends SceneTree

## diag_b1_economy.gd — Milestone B1 data + economy verification (headless).
##
## Checks:
##   1. world_stats coverage: 201 countries / 1086 regions (D16 locked count); every
##      region belongs to a country and country population equals the sum of its regions.
##   2. D8 inequality: scripted faction ownership produces materially different
##      coal/iron/oil incomes from real endowments.
##   3. D7 manpower: mobilize debits money + manpower, refuses at zero pool.
##   4. D7 occupation: first owner is full efficiency, later capture is discounted.
##   5. Casualties: a resolved battle reports losses and depletes both pools.
##   6. Perf: update_faction_incomes stays under the 2 ms budget.
##
## Run from repo root:
##   $g = 'E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe'
##   & $g --headless --log-file b1_econ.log --path new-game-project -s res://tools/diag_b1_economy.gd
## Prints B1ECON_PASS / B1ECON_FAIL (exit 0 / 1).

# D16 Checkpoint 2 locked region count (the dataset + world_stats hooks are keyed to it).
const EXPECTED_REGIONS := 1086

var _frames := 0
var _failures := 0
var _gs: Node = null
var _gr: Node = null


func _initialize() -> void:
	print("B1ECON_START")


func _process(_delta: float) -> bool:
	_frames += 1
	if _gs == null:
		_gs = root.get_node_or_null("GameState")
		if _gs == null or _gs.get("countries").is_empty():
			return false
		_gr = root.get_node_or_null("GameRules")
		if _gr == null:
			_failures += 1
			print("FAIL  GameRules autoload missing")
			_finish()
			return true
		_run_all()
		_finish()
		return true
	return false


func _check(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS  ", label)
	else:
		_failures += 1
		print("FAIL  ", label, ("" if detail == "" else "  [" + detail + "]"))


func _finish() -> void:
	print("B1ECON_", "PASS" if _failures == 0 else "FAIL", " failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _run_all() -> void:
	_test_coverage()
	_test_income_inequality()
	_test_manpower()
	_test_occupation()
	_test_casualties()
	_test_tick()
	_test_perf()


func _test_coverage() -> void:
	print("--- Coverage / sums ---")
	var countries: Dictionary = _gs.get("countries")
	var regions: Dictionary = _gs.get("subnational_regions")
	var country_stats: Dictionary = _gs.get("country_stats")
	var region_stats: Dictionary = _gs.get("region_stats")
	_check("201 countries loaded", countries.size() == 201)
	_check("1086 regions loaded", regions.size() == EXPECTED_REGIONS)
	_check("world_stats has 201 countries", country_stats.size() == 201)
	_check("world_stats has 1086 regions", region_stats.size() == EXPECTED_REGIONS)

	var missing_pop := 0
	for code in countries.keys():
		if float(countries[code].get("population", 0.0)) <= 0.0 and code != "ATA" and code != "KAS":
			missing_pop += 1
	_check("every populated country has real population", missing_pop == 0, "missing=" + str(missing_pop))

	var sums_ok := true
	var bad_sums := ""
	var by_parent := {}
	for rid in regions.keys():
		var parent: String = regions[rid].get("parent_country", "")
		if not countries.has(parent):
			sums_ok = false
			bad_sums = rid
			break
		by_parent[parent] = by_parent.get(parent, 0) + int(regions[rid].get("population", 0))
	for code in countries.keys():
		if int(by_parent.get(code, 0)) != int(countries[code].get("population", 0)):
			sums_ok = false
			bad_sums = code
			break
	_check("region population sums equal country population", sums_ok, bad_sums)


func _test_income_inequality() -> void:
	print("--- D8 income inequality ---")
	var countries: Dictionary = _gs.get("countries")
	for code in countries.keys():
		_gs.set_country_owner(code, "neutral")
	_gs.set_country_owner("USA", "player")
	_gs.set_country_owner("CHN", "ai_red")
	_gs.set_country_owner("SAU", "ai_green")
	_gs.set_country_owner("AUS", "ai_yellow")
	_gs.call("update_faction_incomes")
	var incomes: Dictionary = _gs.get("faction_incomes")
	print("B1ECON|INCOMES|player=", incomes["player"], "|ai_red=", incomes["ai_red"],
		"|ai_green=", incomes["ai_green"], "|ai_yellow=", incomes["ai_yellow"])
	_check("coal income differs materially", float(incomes["ai_red"]["coal"]) > float(incomes["ai_yellow"]["coal"]) * 3.0)
	_check("iron income differs materially", float(incomes["ai_yellow"]["iron"]) > float(incomes["player"]["iron"]) * 3.0)
	_check("oil income differs materially", float(incomes["player"]["oil"]) > float(incomes["ai_red"]["oil"]) * 2.0)
	_check("at least one faction has a non-trivial tax income", float(incomes["player"]["money"]) > 0.0 or float(incomes["ai_red"]["money"]) > 0.0)


func _test_manpower() -> void:
	print("--- D7 manpower / mobilize ---")
	var countries: Dictionary = _gs.get("countries")
	_gs.set_country_owner("USA", "player")
	_gs.faction_stockpiles["player"]["money"] = 1000.0
	countries["USA"]["manpower"] = float(countries["USA"].get("manpower_max", 1000000.0))
	var before_mp := float(countries["USA"]["manpower"])
	var before_troops := int(countries["USA"]["army_strength"])
	var before_money := float(_gs.faction_stockpiles["player"]["money"])
	var result: Dictionary = _gr.call("mobilize_country", "USA", "player")
	_check("mobilize succeeds", bool(result["ok"]), str(result.get("reason", "")))
	_check("mobilize adds 10 troops", int(countries["USA"]["army_strength"]) == before_troops + 10)
	_check("mobilize debits money", float(_gs.faction_stockpiles["player"]["money"]) < before_money)
	_check("mobilize debits manpower", is_equal_approx(float(countries["USA"]["manpower"]), before_mp - 100000.0))
	countries["USA"]["manpower"] = 0.0
	var blocked: Dictionary = _gr.call("can_mobilize_country", "USA", "player")
	_check("mobilize refused at zero manpower", not bool(blocked["ok"]), str(blocked.get("reason", "")))


func _test_occupation() -> void:
	print("--- D7 occupation ---")
	_gs.set_country_owner("MEX", "player")
	var full := float(_gs.call("get_occupation_factor", "MEX"))
	_gs.set_country_owner("MEX", "ai_red")
	var occupied := float(_gs.call("get_occupation_factor", "MEX"))
	_check("first owner is full efficiency", is_equal_approx(full, 1.0))
	_check("later capture is discounted", occupied < 0.999, str(occupied))


func _test_casualties() -> void:
	print("--- Casualties ---")
	var countries: Dictionary = _gs.get("countries")
	_gs.set_country_owner("USA", "player")
	_gs.set_country_owner("CAN", "ai_red")
	countries["USA"]["army_strength"] = 20
	countries["USA"]["manpower"] = 1000000.0
	countries["CAN"]["army_strength"] = 5
	countries["CAN"]["manpower"] = 1000000.0
	countries["CAN"]["home_faction"] = "ai_red"
	var ctx_script: GDScript = load("res://state/rules/rule_data_context.gd")
	var ctx = ctx_script.new(
		_gs.get("countries"),
		_gs.get("faction_stockpiles"),
		_gs.get("faction_incomes"),
		_gr.get("cooldowns"),
		_gr.get("entrenched_countries"),
		[]
	)
	var deps: Array[String] = ["countries", "operations", "cooldowns", "entrenched"]
	ctx.active_dependencies = deps
	var op := {
		"sources": [{"code": "USA", "force": 10, "path": ["USA", "CAN"]}],
		"target_code": "CAN",
		"attacker_faction": "player",
		"total_force": 10,
		"is_reinforcement": false,
		"progress": 0.0,
		"duration": 0.0
	}
	var rule_script: GDScript = load("res://state/rules/operations_rule.gd")
	if rule_script == null:
		_check("operations rule loads", false)
		return
	var rule = rule_script.new()
	var outcome: Dictionary = rule.resolve_operation(op, ctx)
	_check("battle reports attacker losses", int(outcome.get("attacker_losses", 0)) > 0, str(outcome))
	_check("battle reports defender losses", int(outcome.get("defender_losses", 0)) > 0, str(outcome))
	_check("source manpower depleted by attacker losses",
		is_equal_approx(float(countries["USA"]["manpower"]),
			1000000.0 - float(outcome.get("attacker_losses", 0)) * float(_gr.MANPOWER_PER_TROOP)))
	_check("defender manpower depleted by defender losses",
		float(countries["CAN"]["manpower"]) < 1000000.0)


func _test_tick() -> void:
	print("--- Pipeline tick ---")
	_gs.set_country_owner("USA", "player")
	_gs.set_country_owner("CHN", "ai_red")
	_gs.set_country_owner("SAU", "ai_green")
	_gs.set_country_owner("AUS", "ai_yellow")
	_gs.current_phase = "playing"
	var before := float(_gs.faction_stockpiles["player"]["money"])
	for i in 3:
		_gr.call("process_game_tick", 1.0)
	var after := float(_gs.faction_stockpiles["player"]["money"])
	_check("economy pipeline tick runs", _gs.current_phase == "playing")
	_check("treasury moved after ticks", not is_equal_approx(before, after), str(before) + " -> " + str(after))
	_check("faction manpower total is populated", float(_gs.faction_manpower.get("player", 0.0)) > 0.0)
	_gs.current_phase = "menu"


func _test_perf() -> void:
	print("--- Perf ---")
	var t0 := Time.get_ticks_usec()
	for i in 100:
		_gs.call("update_faction_incomes")
	var elapsed_us := Time.get_ticks_usec() - t0
	var per_call_ms := float(elapsed_us) / 100.0 / 1000.0
	print("B1ECON|PERF|update_faction_incomes_ms=", snappedf(per_call_ms, 0.001))
	_check("update_faction_incomes < 2 ms", per_call_ms < 2.0, str(per_call_ms))
